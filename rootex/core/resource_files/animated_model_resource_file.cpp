#include "animated_model_resource_file.h"

#include "resource_loader.h"
#include "image_resource_file.h"
#include "renderer/vertex_data.h"
#include "renderer/vertex_buffer.h"
#include "renderer/index_buffer.h"
#include "utility/maths.h"

#include "assimp/Importer.hpp"
#include "assimp/config.h"
#include "assimp/postprocess.h"

#include "ozz/animation/runtime/skeleton_utils.h"

#include "meshoptimizer.h"

#include "ozz/animation/offline/animation_builder.h"
#include "ozz/animation/offline/raw_skeleton.h"
#include "ozz/animation/offline/skeleton_builder.h"
#include "ozz/animation/runtime/local_to_model_job.h"
#include "ozz/animation/runtime/sampling_job.h"

#include "Tracy/Tracy.hpp"

AnimatedModelResourceFile::AnimatedModelResourceFile(const FilePath& path)
    : ResourceFile(Type::AnimatedModel, path)
{
	reimport();
}

Matrix AnimatedModelResourceFile::AiMatrixToMatrix(const aiMatrix4x4& aiMatrix)
{
	return Matrix(
	    aiMatrix.a1, aiMatrix.a2, aiMatrix.a3, aiMatrix.a4,
	    aiMatrix.b1, aiMatrix.b2, aiMatrix.b3, aiMatrix.b4,
	    aiMatrix.c1, aiMatrix.c2, aiMatrix.c3, aiMatrix.c4,
	    aiMatrix.d1, aiMatrix.d2, aiMatrix.d3, aiMatrix.d4)
	    .Transpose();
}

/// Mixamo exports differ in whether node names carry the "mixamorig:" prefix
static String StripRigPrefix(const char* name)
{
	String result(name);
	if (result.rfind("mixamorig", 0) == 0)
	{
		size_t separator = result.find_first_of(":_");
		if (separator != String::npos)
		{
			result = result.substr(separator + 1);
		}
	}
	return result;
}

struct RestNode
{
	Matrix m_Global;
	Matrix m_ParentGlobal;
	bool m_IsUnderHips;
};

static void CollectRestNodes(const SkeletonNode& node, const Matrix& parentGlobal, bool isUnderHips, HashMap<String, RestNode>& nodes)
{
	Matrix global = node.m_LocalBindTransform * parentGlobal;
	isUnderHips = isUnderHips || node.m_Name == "Hips";
	nodes[node.m_Name] = { global, parentGlobal, isUnderHips };

	for (auto& child : node.m_Children)
	{
		CollectRestNodes(*child, global, isUnderHips, nodes);
	}
}

static Quaternion RotationOf(Matrix transform)
{
	Vector3 scaling;
	Vector3 translation;
	Quaternion rotation;
	transform.Decompose(scaling, rotation, translation);
	return rotation;
}

/// Global rotation of every node in the pose the mesh was skinned in. The node hierarchy itself may rest
/// in any pose, so bones take theirs from their offset matrices and other nodes follow their parent.
static void CollectBindRotations(const SkeletonNode& node, const Matrix& parentBind, const HashMap<String, unsigned int>& bones, const Vector<Matrix>& offsets, HashMap<String, Quaternion>& rotations, HashMap<String, Quaternion>& parentRotations)
{
	auto bone = bones.find(node.m_Name);
	const Matrix bind = bone != bones.end() ? offsets[bone->second].Invert() : node.m_LocalBindTransform * parentBind;
	rotations[node.m_Name] = RotationOf(bind);
	parentRotations[node.m_Name] = RotationOf(parentBind);

	for (auto& child : node.m_Children)
	{
		CollectBindRotations(*child, bind, bones, offsets, rotations, parentRotations);
	}
}

Vector<String> AnimatedModelResourceFile::getAnimationNames()
{
	Vector<String> animationNames;
	for (auto& element : m_Animations)
	{
		animationNames.push_back(element.first);
	}
	return animationNames;
}

void AnimatedModelResourceFile::setNodeHierarchy(aiNode* currentAiNode, Ptr<SkeletonNode>& currentNode)
{
	currentNode->m_Name = StripRigPrefix(currentAiNode->mName.C_Str());
	currentNode->m_LocalBindTransform = AiMatrixToMatrix(currentAiNode->mTransformation);
	Matrix bindTransform = currentNode->m_LocalBindTransform;
	bindTransform.Decompose(currentNode->m_BindPose.m_Scaling, currentNode->m_BindPose.m_Rotation, currentNode->m_BindPose.m_Translation);

	currentNode->m_Children.resize(currentAiNode->mNumChildren);
	for (int i = 0; i < currentAiNode->mNumChildren; i++)
	{
		currentNode->m_Children[i] = std::make_unique<SkeletonNode>(SkeletonNode());
		setNodeHierarchy(currentAiNode->mChildren[i], currentNode->m_Children[i]);
	}
}

void AnimatedModelResourceFile::indexNodes(const SkeletonNode& node, int parent)
{
	// Depth first, as the joints of the ozz skeleton
	const int index = (int)m_NodeCount++;
	auto [first, isNew] = m_NodeIndices.emplace(node.m_Name, index);
	if (!isNew)
	{
		m_DuplicateNodes.push_back({ index, (int)first->second });
	}
	m_ParentIndices.push_back(parent);
	for (auto& child : node.m_Children)
	{
		indexNodes(*child, index);
	}
}

void AnimatedModelResourceFile::copyPoseToDuplicates(Vector<ozz::math::SoaTransform>& pose) const
{
	for (auto& [duplicate, first] : m_DuplicateNodes)
	{
		SetJoint(pose, duplicate, GetJoint(pose, first));
	}
}

bool AnimatedModelResourceFile::getBindRotation(const String& name, Quaternion& rotation) const
{
	auto bind = m_BindRotations.find(name);
	if (bind == m_BindRotations.end())
	{
		return false;
	}
	rotation = bind->second;
	return true;
}

int AnimatedModelResourceFile::getNodeIndex(const String& name) const
{
	auto node = m_NodeIndices.find(name);
	return node != m_NodeIndices.end() ? (int)node->second : -1;
}

static void AppendJoint(const SkeletonNode& node, ozz::animation::offline::RawSkeleton::Joint& joint)
{
	const BonePose& pose = node.m_BindPose;
	joint.name = node.m_Name.c_str();
	joint.transform.translation = ozz::math::Float3(pose.m_Translation.x, pose.m_Translation.y, pose.m_Translation.z);
	joint.transform.rotation = ozz::math::Quaternion(pose.m_Rotation.x, pose.m_Rotation.y, pose.m_Rotation.z, pose.m_Rotation.w);
	joint.transform.scale = ozz::math::Float3(pose.m_Scaling.x, pose.m_Scaling.y, pose.m_Scaling.z);

	joint.children.resize(node.m_Children.size());
	for (size_t i = 0; i < node.m_Children.size(); i++)
	{
		AppendJoint(*node.m_Children[i], joint.children[i]);
	}
}

void AnimatedModelResourceFile::buildSkeleton()
{
	ozz::animation::offline::RawSkeleton raw;
	raw.roots.resize(1);
	AppendJoint(*m_RootNode, raw.roots[0]);
	m_Skeleton = ozz::animation::offline::SkeletonBuilder()(raw);
	if (!m_Skeleton)
	{
		ERR("Skeleton could not be built: " + getPath().generic_string());
		return;
	}

	Vector<ozz::math::Float4x4> models(m_Skeleton->num_joints());
	ozz::animation::LocalToModelJob job;
	job.skeleton = m_Skeleton.get();
	job.input = m_Skeleton->joint_rest_poses();
	job.output = ozz::make_span(models);
	job.Run();
	m_RestPositions.clear();
	for (const ozz::math::Float4x4& model : models)
	{
		m_RestPositions.push_back(ToMatrix(model).Translation());
	}

	m_NodeBones.assign(m_Skeleton->num_joints(), -1);
	for (int i = 0; i < m_Skeleton->num_joints(); i++)
	{
		auto bone = m_BoneMapping.find(m_Skeleton->joint_names()[i]);
		if (bone != m_BoneMapping.end())
		{
			m_NodeBones[i] = bone->second;
		}
	}
}

/// ozz wants the keys of a track in order, one per time, within the clip
template <class Keys>
static void AddKey(Keys& keys, float time, float duration, const typename Keys::value_type::Value& value)
{
	time = std::clamp(time, 0.0f, duration);
	if (keys.empty() || time > keys.back().time)
	{
		keys.push_back({ time, value });
	}
}

Ref<AnimationClip> AnimatedModelResourceFile::buildClip(float duration, const ClipKeys& keys) const
{
	if (!m_Skeleton)
	{
		return nullptr;
	}
	duration = duration > 0.0f ? duration : 1.0f / 30.0f;

	const int joints = m_Skeleton->num_joints();
	ozz::animation::offline::RawAnimation raw;
	raw.duration = duration;
	raw.tracks.resize(joints);
	for (int i = 0; i < joints; i++)
	{
		auto found = keys.find(m_Skeleton->joint_names()[i]);
		ozz::animation::offline::RawAnimation::JointTrack& track = raw.tracks[i];
		if (found != keys.end())
		{
			for (auto& key : found->second.translations)
			{
				AddKey(track.translations, key.time, duration, key.value);
			}
			for (auto& key : found->second.rotations)
			{
				AddKey(track.rotations, key.time, duration, key.value);
			}
			for (auto& key : found->second.scales)
			{
				AddKey(track.scales, key.time, duration, key.value);
			}
		}
		else
		{
			const ozz::math::Transform rest = ozz::animation::GetJointLocalRestPose(*m_Skeleton, i);
			track.translations.push_back({ 0.0f, rest.translation });
			track.rotations.push_back({ 0.0f, rest.rotation });
			track.scales.push_back({ 0.0f, rest.scale });
		}
	}

	Ref<AnimationClip> clip = std::make_shared<AnimationClip>();
	clip->m_Animation = ozz::animation::offline::AnimationBuilder()(raw);
	if (!clip->m_Animation)
	{
		WARN("Animation could not be built for: " + getPath().generic_string());
		return nullptr;
	}
	clip->m_Duration = duration;

	// Sample the clip for how far it travels and where in it the left foot is highest
	const int hips = getNodeIndex("Hips");
	const int leftToe = getNodeIndex("LeftToeBase");
	const int rightToe = getNodeIndex("RightToeBase");
	ozz::animation::SamplingJob::Context context(joints);
	Vector<ozz::math::SoaTransform> locals(m_Skeleton->num_soa_joints());
	Vector<ozz::math::Float4x4> models(joints);
	const auto sample = [&](float ratio) {
		ozz::animation::SamplingJob sampling;
		sampling.animation = clip->m_Animation.get();
		sampling.context = &context;
		sampling.ratio = ratio;
		sampling.output = ozz::make_span(locals);
		sampling.Run();
		ozz::animation::LocalToModelJob job;
		job.skeleton = m_Skeleton.get();
		job.input = ozz::make_span(locals);
		job.output = ozz::make_span(models);
		job.Run();
	};

	if (hips >= 0)
	{
		sample(0.0f);
		const ozz::math::Float3 first = GetJoint(locals, hips).translation;
		const int parent = getParentIndex(hips);
		const Matrix parentModel = parent >= 0 ? ToMatrix(models[parent]) : Matrix::Identity;
		sample(1.0f);
		const ozz::math::Float3 last = GetJoint(locals, hips).translation;
		Vector3 travel = Vector3::TransformNormal(Vector3(last.x - first.x, last.y - first.y, last.z - first.z), parentModel);
		travel.y = 0.0f;
		clip->m_Travel = Vector3::TransformNormal(travel, parentModel.Invert());
	}
	const int leftKnee = getNodeIndex("LeftLeg");
	const int leftHip = getNodeIndex("LeftUpLeg");
	const int leftFoot = getNodeIndex("LeftFoot");
	if (leftToe < 0 || rightToe < 0 || leftKnee < 0 || leftHip < 0 || leftFoot < 0)
	{
		return clip;
	}

	const int samples = 64;
	const Vector3 travel = hips >= 0 ? Vector3::TransformNormal(clip->m_Travel, getParentIndex(hips) >= 0 ? ToMatrix(models[getParentIndex(hips)]) : Matrix::Identity) : Vector3::Zero;
	Vector3 toes[2][samples];
	for (int i = 0; i < samples; i++)
	{
		const float ratio = (float)i / samples;
		sample(ratio);
		toes[0][i] = ToMatrix(models[leftToe]).Translation() - travel * ratio;
		toes[1][i] = ToMatrix(models[rightToe]).Translation() - travel * ratio;
	}

	// Gait clips are kept in step by the phase of the first harmonic of the left foot's height over the right's
	float cosine = 0.0f;
	float sine = 0.0f;
	float floor = FLT_MAX;
	for (int i = 0; i < samples; i++)
	{
		const float angle = DirectX::XM_2PI * i / samples;
		cosine += (toes[0][i].y - toes[1][i].y) * std::cos(angle);
		sine += (toes[0][i].y - toes[1][i].y) * std::sin(angle);
		floor = std::min({ floor, toes[0][i].y, toes[1][i].y });
	}
	clip->m_PhaseOffset = std::atan2(sine, cosine) / DirectX::XM_2PI;

	// A foot which is down is carried back under the body at the speed the clip walks at
	const float legLength = Vector3::Distance(m_RestPositions[leftHip], m_RestPositions[leftKnee]) + Vector3::Distance(m_RestPositions[leftKnee], m_RestPositions[leftFoot]);
	const float low = floor + 0.05f * legLength;
	const auto groundMotion = [&](int foot, int i) {
		Vector3 motion = (toes[foot][(i + samples - 1) % samples] - toes[foot][(i + 1) % samples]) * (samples / 2.0f);
		motion.y = 0.0f;
		return motion;
	};
	Vector3 stride;
	int count = 0;
	for (int i = 0; i < samples; i++)
	{
		const int foot = toes[0][i].y < toes[1][i].y ? 0 : 1;
		if (toes[foot][i].y < low)
		{
			stride += groundMotion(foot, i);
			count++;
		}
	}
	clip->m_Stride = count ? stride / (float)count : Vector3::Zero;

	const float tolerance = std::max(0.7f * clip->m_Stride.Length(), 0.2f * legLength);
	for (int foot = 0; foot < 2; foot++)
	{
		uint64_t down = 0;
		for (int i = 0; i < samples; i++)
		{
			if (toes[foot][i].y < low && (groundMotion(foot, i) - clip->m_Stride).Length() < tolerance)
			{
				down |= 1ull << i;
			}
		}
		// Gaps of a sample or two are noise
		const uint64_t before = (down << 1) | (down >> 63);
		const uint64_t after = (down >> 1) | (down << 63);
		const uint64_t twoAfter = (down >> 2) | (down << 62);
		clip->m_Contacts[foot] = down | (before & after) | (before & twoAfter);
	}
	return clip;
}

void AnimatedModelResourceFile::collapseOutside(Vector<Matrix>& transforms, int root, const Vector3& point) const
{
	const Matrix collapsed = Matrix::CreateScale(0.0f) * Matrix::CreateTranslation(point);
	for (auto& [name, bone] : m_BoneMapping)
	{
		int node = getNodeIndex(name);
		while (node >= 0 && node != root)
		{
			node = m_ParentIndices[node];
		}
		if (node != root)
		{
			transforms[bone] = collapsed;
		}
	}
}

void AnimatedModelResourceFile::getFinalTransforms(Vector<Matrix>& transforms, const Vector<ozz::math::Float4x4>& models, RootExclusion rootExclusion, Vector<Matrix>* nodeTransforms) const
{
	ZoneScoped;

	transforms.assign(getBoneCount(), Matrix::Identity);
	Matrix rootInverseTransform = Matrix::Identity;
	bool isRootFound = false;
	for (size_t i = 0; i < models.size(); i++)
	{
		if (m_NodeBones[i] < 0)
		{
			continue;
		}
		const Matrix model = ToMatrix(models[i]);
		if (!isRootFound)
		{
			switch (rootExclusion)
			{
			case RootExclusion::None:
				rootInverseTransform = Matrix::Identity;
				break;
			case RootExclusion::Translation:
				rootInverseTransform = Matrix::CreateTranslation(-model.Translation());
				break;
			case RootExclusion::All:
				rootInverseTransform = model.Invert();
				break;
			default:
				WARN("Unknown root exclusion setting found");
				break;
			}
			isRootFound = true;
		}
		transforms[m_NodeBones[i]] = model;
	}

	if (nodeTransforms)
	{
		nodeTransforms->resize(models.size());
		for (size_t i = 0; i < models.size(); i++)
		{
			(*nodeTransforms)[i] = ToMatrix(models[i]) * rootInverseTransform;
		}
	}

	for (unsigned int i = 0; i < getBoneCount(); i++)
	{
		ZoneNamedN(matrixMultiplications, "Matrix transformation", true);
		transforms[i] = m_BoneOffsets[i] * transforms[i] * rootInverseTransform;
	}
}

const AnimationClip* AnimatedModelResourceFile::getClip(const String& path)
{
	if (!m_RootNode)
	{
		return nullptr;
	}

	auto cached = m_ExternalClips.find(path);
	if (cached != m_ExternalClips.end())
	{
		return cached->second.get();
	}
	Ref<AnimationClip>& clip = m_ExternalClips[path];

	if (!OS::IsExists(path))
	{
		WARN("Animation file not found: " + path);
		return nullptr;
	}

	Assimp::Importer clipLoader;
	clipLoader.SetPropertyBool(AI_CONFIG_IMPORT_FBX_PRESERVE_PIVOTS, false);
	const aiScene* scene = clipLoader.ReadFile(path, aiProcess_ConvertToLeftHanded);
	if (!scene || !scene->mRootNode || scene->mNumAnimations == 0)
	{
		WARN("No animation could be loaded from: " + path + " " + String(clipLoader.GetErrorString()));
		return nullptr;
	}

	const aiAnimation* anim = scene->mAnimations[0];
	for (unsigned int i = 1; i < scene->mNumAnimations; i++)
	{
		if (scene->mAnimations[i]->mNumChannels > anim->mNumChannels)
		{
			anim = scene->mAnimations[i];
		}
	}

	Ptr<SkeletonNode> clipRoot = std::make_unique<SkeletonNode>(SkeletonNode());
	setNodeHierarchy(scene->mRootNode, clipRoot);

	HashMap<String, RestNode> clipNodes;
	HashMap<String, RestNode> modelNodes;
	CollectRestNodes(*clipRoot, Matrix::Identity, false, clipNodes);
	CollectRestNodes(*m_RootNode, Matrix::Identity, false, modelNodes);

	// Ratio of leg bone lengths converts between the units of the two files, whatever pose they rest in, and
	// keeps the feet of differently proportioned characters on the ground
	float clipLength = 0.0f;
	float modelLength = 0.0f;
	for (auto& [name, clipNode] : clipNodes)
	{
		auto modelNode = modelNodes.find(name);
		const bool isLeg = (name.find("Leg") != String::npos && name.find("UpLeg") == String::npos) || name.find("Foot") != String::npos;
		if (isLeg && clipNode.m_IsUnderHips && modelNode != modelNodes.end())
		{
			clipLength += Vector3::Distance(clipNode.m_Global.Translation(), clipNode.m_ParentGlobal.Translation());
			modelLength += Vector3::Distance(modelNode->second.m_Global.Translation(), modelNode->second.m_ParentGlobal.Translation());
		}
	}
	float unitRatio = clipLength > 0.0f && modelLength > 0.0f ? modelLength / clipLength : 1.0f;

	bool hasHips = modelNodes.find("Hips") != modelNodes.end();
	float ticksPerSecond = anim->mTicksPerSecond ? anim->mTicksPerSecond : 25.0f;

	ClipKeys keys;

	Vector<SkeletonNode*> pending = { m_RootNode.get() };
	HashMap<String, BonePose> bindPoses;
	while (!pending.empty())
	{
		SkeletonNode* node = pending.back();
		pending.pop_back();
		bindPoses[node->m_Name] = node->m_BindPose;
		for (auto& child : node->m_Children)
		{
			pending.push_back(child.get());
		}
	}

	HashMap<String, Quaternion> bindRotations;
	HashMap<String, Quaternion> parentBindRotations;
	CollectBindRotations(*m_RootNode, Matrix::Identity, m_BoneMapping, m_BoneOffsets, bindRotations, parentBindRotations);

	unsigned int matchedChannels = 0;
	for (unsigned int j = 0; j < anim->mNumChannels; j++)
	{
		const aiNodeAnim* nodeAnim = anim->mChannels[j];
		String name = StripRigPrefix(nodeAnim->mNodeName.C_Str());

		auto modelNode = modelNodes.find(name);
		auto clipNode = clipNodes.find(name);
		if (modelNode == modelNodes.end() || clipNode == clipNodes.end())
		{
			continue;
		}
		// Channels above the skeleton would override the model's own unit and axis conversion
		if (hasHips ? !modelNode->second.m_IsUnderHips : m_BoneMapping.find(name) == m_BoneMapping.end())
		{
			continue;
		}
		matchedChannels++;

		bool isHips = name == "Hips";
		const BonePose& bindPose = bindPoses[name];
		ozz::animation::offline::RawAnimation::JointTrack& track = keys[name];

		Matrix clipParent = clipNode->second.m_ParentGlobal;
		Matrix modelParentInverse = modelNode->second.m_ParentGlobal.Invert();

		// The two files may give their bones different local axes and rest poses. Keys are moved over as
		// changes from each file's T pose: local = pre * clipLocal * post (row vectors)
		const Matrix pre = Matrix::CreateFromQuaternion(bindRotations[name])
		    * Matrix::CreateFromQuaternion(RotationOf(clipNode->second.m_Global)).Transpose();
		const Matrix post = Matrix::CreateFromQuaternion(RotationOf(clipParent))
		    * Matrix::CreateFromQuaternion(parentBindRotations[name]).Transpose();

		for (unsigned int k = 0; k < nodeAnim->mNumRotationKeys; k++)
		{
			const aiQuaternion& value = nodeAnim->mRotationKeys[k].mValue;
			const Quaternion rotation = Quaternion::CreateFromRotationMatrix(
			    pre * Matrix::CreateFromQuaternion(Quaternion(value.x, value.y, value.z, value.w)) * post);
			track.rotations.push_back({ (float)(nodeAnim->mRotationKeys[k].mTime / ticksPerSecond), ozz::math::Quaternion(rotation.x, rotation.y, rotation.z, rotation.w) });
		}

		// Only the hips move; other bones keep the model's own proportions
		if (isHips)
		{
			for (unsigned int k = 0; k < nodeAnim->mNumPositionKeys; k++)
			{
				const aiVector3D& value = nodeAnim->mPositionKeys[k].mValue;
				Vector3 world = Vector3::Transform(Vector3(value.x, value.y, value.z), clipParent) * unitRatio;
				const Vector3 translation = Vector3::Transform(world, modelParentInverse);
				track.translations.push_back({ (float)(nodeAnim->mPositionKeys[k].mTime / ticksPerSecond), ozz::math::Float3(translation.x, translation.y, translation.z) });
			}
		}
		else
		{
			track.translations.push_back({ 0.0f, ozz::math::Float3(bindPose.m_Translation.x, bindPose.m_Translation.y, bindPose.m_Translation.z) });
		}

		track.scales.push_back({ 0.0f, ozz::math::Float3(bindPose.m_Scaling.x, bindPose.m_Scaling.y, bindPose.m_Scaling.z) });
	}

	if (matchedChannels == 0)
	{
		WARN("Animation file does not match the skeleton of " + getPath().generic_string() + ": " + path);
		return nullptr;
	}

	clip = buildClip(anim->mDuration / ticksPerSecond, keys);
	return clip.get();
}

void AnimatedModelResourceFile::reimport()
{
	ResourceFile::reimport();

	Assimp::Importer animatedModelLoader;
	animatedModelLoader.SetPropertyBool(AI_CONFIG_IMPORT_FBX_PRESERVE_PIVOTS, false);
	const aiScene* scene = animatedModelLoader.ReadFile(
	    getPath().generic_string(),
	    aiProcess_Triangulate | aiProcess_JoinIdenticalVertices | aiProcess_SplitLargeMeshes | aiProcess_GenBoundingBoxes | aiProcess_OptimizeMeshes | aiProcess_CalcTangentSpace | aiProcess_ValidateDataStructure | aiProcess_ConvertToLeftHanded);

	if (!scene)
	{
		ERR("Model could not be loaded: " + getPath().generic_string());
		ERR("Assimp: " + animatedModelLoader.GetErrorString());
		return;
	}
	if (scene->mNumAnimations == 0)
	{
		ERR("No animations found in file: " + getPath().generic_string());
		return;
	}

	unsigned int boneCount = 0;
	m_Meshes.clear();
	m_BoneMapping.clear();
	m_BoneOffsets.clear();
	m_Animations.clear();
	m_ExternalClips.clear();

	for (int i = 0; i < scene->mNumMeshes; i++)
	{
		const aiMesh* mesh = scene->mMeshes[i];

		Vector<AnimatedVertexData> vertices;
		vertices.reserve(mesh->mNumVertices);

		AnimatedVertexData vertex;
		ZeroMemory(&vertex, sizeof(AnimatedVertexData));

		for (int j = 0; j < mesh->mNumVertices; j++)
		{
			vertex.position.x = mesh->mVertices[j].x;
			vertex.position.y = mesh->mVertices[j].y;
			vertex.position.z = mesh->mVertices[j].z;

			if (mesh->mNormals)
			{
				vertex.normal.x = mesh->mNormals[j].x;
				vertex.normal.y = mesh->mNormals[j].y;
				vertex.normal.z = mesh->mNormals[j].z;
			}

			if (mesh->mTextureCoords)
			{
				if (mesh->mTextureCoords[0])
				{
					// Assuming the model has texture coordinates and taking the only the first texture coordinate in case of multiple texture coordinates
					vertex.textureCoord.x = mesh->mTextureCoords[0][j].x;
					vertex.textureCoord.y = mesh->mTextureCoords[0][j].y;
				}
			}

			if (mesh->mTangents)
			{
				vertex.tangent.x = mesh->mTangents[j].x;
				vertex.tangent.y = mesh->mTangents[j].y;
				vertex.tangent.z = mesh->mTangents[j].z;
			}

			vertices.push_back(vertex);
		}

		std::vector<unsigned int> indices;

		aiFace* face = nullptr;
		for (unsigned int f = 0; f < mesh->mNumFaces; f++)
		{
			face = &mesh->mFaces[f];
			// Model already triangulated by aiProcess_Triangulate so no need to check
			indices.push_back(face->mIndices[0]);
			indices.push_back(face->mIndices[1]);
			indices.push_back(face->mIndices[2]);
		}

		meshopt_optimizeVertexCache(indices.data(), indices.data(), indices.size(), vertices.size());

		Vector<Vector<unsigned int>> lods;
		float lodLevels[MAX_LOD_COUNT - 1] = { 0.8f, 0.50f, 0.3f, 0.10f };

		for (int i = 0; i < MAX_LOD_COUNT - 1; i++)
		{
			float threshold = lodLevels[i];
			size_t targetIndexCount = indices.size() * threshold;

			Vector<unsigned int> lod(indices.size());
			float lodError = 0.0f;
			size_t finalLODIndexCount = meshopt_simplifySloppy(
			    &lod[0],
			    indices.data(),
			    indices.size(),
			    &vertices[0].position.x,
			    vertices.size(),
			    sizeof(AnimatedVertexData),
			    targetIndexCount);
			lod.resize(finalLODIndexCount);

			lods.push_back(lod);
		}

		aiMaterial* material = scene->mMaterials[mesh->mMaterialIndex];

		aiColor3D color(0.0f, 0.0f, 0.0f);
		float alpha = 1.0f;
		if (AI_SUCCESS != material->Get(AI_MATKEY_COLOR_DIFFUSE, color))
		{
			WARN("Material does not have color: " + String(material->GetName().C_Str()));
		}
		if (AI_SUCCESS != material->Get(AI_MATKEY_OPACITY, alpha))
		{
			WARN("Material does not have alpha: " + String(material->GetName().C_Str()));
		}

		Ref<AnimatedBasicMaterialResourceFile> extractedMaterial;

		String materialPath(material->GetName().C_Str());

		if (materialPath == "DefaultMaterial" || materialPath == "None" || materialPath.empty())
		{
			materialPath = "rootex/assets/materials/default.anim.rmat";
		}
		else
		{
			String dir = "game/assets/materials/" + getPath().stem().generic_string();
			if (!OS::IsExists(dir))
			{
				OS::CreateDirectoryName(dir);
			}
			materialPath = dir + "/" + String(material->GetName().C_Str()) + ".anim.rmat";
		}

		if (OS::IsExists(materialPath))
		{
			extractedMaterial = ResourceLoader::CreateAnimatedBasicMaterialResourceFile(materialPath);
		}
		else
		{
			extractedMaterial = ResourceLoader::CreateNewAnimatedBasicMaterialResourceFile(materialPath);
			extractedMaterial->setColor({ color.r, color.g, color.b, alpha });

			for (int i = 0; i < material->GetTextureCount(aiTextureType_DIFFUSE); i++)
			{
				aiString diffuseStr;
				material->GetTexture(aiTextureType_DIFFUSE, i, &diffuseStr);

				bool isEmbedded = *diffuseStr.C_Str() == '*';
				if (!isEmbedded)
				{
					// Texture is given as a path
					String texturePath = diffuseStr.C_Str();
					Ref<ImageResourceFile> image = ResourceLoader::CreateImageResourceFile(getPath().parent_path().generic_string() + "/" + texturePath);

					if (image)
					{
						extractedMaterial->setDiffuse(image);
					}
					else
					{
						WARN("Could not set material diffuse texture: " + texturePath);
					}
				}
				else
				{
					WARN("Embedded diffuse texture found in material: " + materialPath + ". Embedded textures are unsupported.");
				}
			}

			for (int i = 0; i < material->GetTextureCount(aiTextureType_NORMALS); i++)
			{
				aiString normalStr;
				material->GetTexture(aiTextureType_NORMALS, i, &normalStr);
				bool isEmbedded = *normalStr.C_Str() == '*';
				if (isEmbedded)
				{
					String texturePath = normalStr.C_Str();
					Ref<ImageResourceFile> image = ResourceLoader::CreateImageResourceFile(getPath().parent_path().generic_string() + "/" + texturePath);

					if (image)
					{
						extractedMaterial->setNormal(image);
					}
					else
					{
						WARN("Could not set material normal texture: " + texturePath);
					}
				}
				else
				{
					WARN("Embedded normal texture found in material: " + materialPath + ". Embedded textures are unsupported.");
				}
			}

			for (int i = 0; i < material->GetTextureCount(aiTextureType_SPECULAR); i++)
			{
				aiString specularStr;
				material->GetTexture(aiTextureType_SPECULAR, i, &specularStr);
				bool isEmbedded = *specularStr.C_Str() == '*';
				if (isEmbedded)
				{
					String texturePath = specularStr.C_Str();
					Ref<ImageResourceFile> image = ResourceLoader::CreateImageResourceFile(getPath().parent_path().generic_string() + "/" + texturePath);

					if (image)
					{
						extractedMaterial->setSpecular(image);
					}
					else
					{
						WARN("Could not set material specular texture: " + texturePath);
					}
				}
				else
				{
					WARN("Embedded specular texture found in material: " + materialPath + ". Embedded textures are unsupported.");
				}
			}
		}

		HashMap<int, Vector<unsigned int>> verticesIndex;
		HashMap<int, Vector<float>> verticesWeights;

		for (int j = 0; j < mesh->mNumBones; j++)
		{
			unsigned int boneIndex = 0;
			const aiBone* bone = mesh->mBones[j];

			String boneName = StripRigPrefix(bone->mName.C_Str());

			if (m_BoneMapping.find(boneName) == m_BoneMapping.end())
			{
				boneIndex = boneCount;
				boneCount++;

				m_BoneMapping[boneName] = boneIndex;

				Matrix offsetMatrix = AiMatrixToMatrix(bone->mOffsetMatrix);
				m_BoneOffsets.push_back(offsetMatrix);
			}
			else
			{
				boneIndex = m_BoneMapping[boneName];
			}

			for (int weightIndex = 0; weightIndex < bone->mNumWeights; weightIndex++)
			{
				verticesIndex[bone->mWeights[weightIndex].mVertexId].push_back(boneIndex);
				verticesWeights[bone->mWeights[weightIndex].mVertexId].push_back(bone->mWeights[weightIndex].mWeight);
			}
		}

		for (auto& [vertexID, boneIndices] : verticesIndex)
		{
			boneIndices.resize(4);
			vertices[vertexID].boneIndices[0] = boneIndices[0];
			vertices[vertexID].boneIndices[1] = boneIndices[1];
			vertices[vertexID].boneIndices[2] = boneIndices[2];
			vertices[vertexID].boneIndices[3] = boneIndices[3];
		}

		for (auto& [vertexID, boneWeights] : verticesWeights)
		{
			boneWeights.resize(4);
			vertices[vertexID].boneWeights.x = boneWeights[0];
			vertices[vertexID].boneWeights.y = boneWeights[1];
			vertices[vertexID].boneWeights.z = boneWeights[2];
			vertices[vertexID].boneWeights.w = boneWeights[3];
		}

		Mesh extractedMesh;
		extractedMesh.m_VertexBuffer.reset(new VertexBuffer((const char*)vertices.data(), vertices.size(), sizeof(AnimatedVertexData), D3D11_USAGE_IMMUTABLE, 0));
		extractedMesh.addLOD(std::make_shared<IndexBuffer>(indices), 1.0f);
		for (int i = 0; i < MAX_LOD_COUNT - 1; i++)
		{
			if (!lods[i].empty())
			{
				extractedMesh.addLOD(std::make_shared<IndexBuffer>(lods[i]), lodLevels[i]);
			}
		}
		Vector3 max = { mesh->mAABB.mMax.x, mesh->mAABB.mMax.y, mesh->mAABB.mMax.z };
		Vector3 min = { mesh->mAABB.mMin.x, mesh->mAABB.mMin.y, mesh->mAABB.mMin.z };

		Matrix rotationFix = Matrix(DirectX::XMMatrixRotationNormal({ 1, 0, 0 }, 1.5708));
		max = DirectX::XMVector3Transform(max, rotationFix);
		min = DirectX::XMVector3Transform(min, rotationFix);

		Vector3 center = (max + min) / 2.0f;
		extractedMesh.m_BoundingBox.Center = center;
		extractedMesh.m_BoundingBox.Extents = (max - min) / 2.0f;
		extractedMesh.m_BoundingBox.Extents.x = abs(extractedMesh.m_BoundingBox.Extents.x);
		extractedMesh.m_BoundingBox.Extents.y = abs(extractedMesh.m_BoundingBox.Extents.y);
		extractedMesh.m_BoundingBox.Extents.z = abs(extractedMesh.m_BoundingBox.Extents.z);

		bool found = false;
		for (auto& materialModels : getMeshes())
		{
			if (materialModels.first == extractedMaterial)
			{
				found = true;
				materialModels.second.push_back(extractedMesh);
				break;
			}
		}

		if (!found && extractedMaterial)
		{
			getMeshes().push_back(Pair<Ref<AnimatedBasicMaterialResourceFile>, Vector<Mesh>>(extractedMaterial, { extractedMesh }));
		}
	}

	m_RootNode = std::make_unique<SkeletonNode>(SkeletonNode());
	setNodeHierarchy(scene->mRootNode, m_RootNode);
	m_NodeIndices.clear();
	m_ParentIndices.clear();
	m_DuplicateNodes.clear();
	m_NodeCount = 0;
	indexNodes(*m_RootNode, -1);
	buildSkeleton();

	// Whatever sits above the hips converts mesh space into model space
	HashMap<String, RestNode> restNodes;
	CollectRestNodes(*m_RootNode, Matrix::Identity, false, restNodes);
	auto hips = restNodes.find("Hips");
	const Quaternion meshToModel = hips != restNodes.end() ? RotationOf(hips->second.m_ParentGlobal) : Quaternion::Identity;
	HashMap<String, Quaternion> meshRotations;
	HashMap<String, Quaternion> parentRotations;
	CollectBindRotations(*m_RootNode, Matrix::Identity, m_BoneMapping, m_BoneOffsets, meshRotations, parentRotations);
	m_BindRotations.clear();
	for (auto& [name, rotation] : meshRotations)
	{
		m_BindRotations[name] = Quaternion::CreateFromRotationMatrix(Matrix::CreateFromQuaternion(rotation) * Matrix::CreateFromQuaternion(meshToModel));
	}

	for (int i = 0; i < scene->mNumAnimations; i++)
	{
		const aiAnimation* anim = scene->mAnimations[i];

		const float ticksPerSecond = anim->mTicksPerSecond ? anim->mTicksPerSecond : 25.0f;

		ClipKeys keys;
		for (int j = 0; j < anim->mNumChannels; j++)
		{
			const aiNodeAnim* nodeAnim = anim->mChannels[j];
			ozz::animation::offline::RawAnimation::JointTrack& track = keys[StripRigPrefix(nodeAnim->mNodeName.C_Str())];

			for (int k = 0; k < nodeAnim->mNumPositionKeys; k++)
			{
				const aiVector3D& value = nodeAnim->mPositionKeys[k].mValue;
				track.translations.push_back({ (float)(nodeAnim->mPositionKeys[k].mTime / ticksPerSecond), ozz::math::Float3(value.x, value.y, value.z) });
			}
			for (int k = 0; k < nodeAnim->mNumRotationKeys; k++)
			{
				const aiQuaternion& value = nodeAnim->mRotationKeys[k].mValue;
				track.rotations.push_back({ (float)(nodeAnim->mRotationKeys[k].mTime / ticksPerSecond), ozz::math::Quaternion(value.x, value.y, value.z, value.w) });
			}
			for (int k = 0; k < nodeAnim->mNumScalingKeys; k++)
			{
				const aiVector3D& value = nodeAnim->mScalingKeys[k].mValue;
				track.scales.push_back({ (float)(nodeAnim->mScalingKeys[k].mTime / ticksPerSecond), ozz::math::Float3(value.x, value.y, value.z) });
			}
		}
		if (Ref<AnimationClip> clip = buildClip(anim->mDuration / ticksPerSecond, keys))
		{
			m_Animations[anim->mName.C_Str()] = clip;
		}
	}
}
