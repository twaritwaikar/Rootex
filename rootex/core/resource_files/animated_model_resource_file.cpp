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

#include "meshoptimizer.h"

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

float AnimatedModelResourceFile::getAnimationStartTime(const String& animationName) const
{
	return m_Animations.at(animationName).getStartTime();
}

float AnimatedModelResourceFile::getAnimationEndTime(const String& animationName) const
{
	return m_Animations.at(animationName).getEndTime();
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

void AnimatedModelResourceFile::getPose(Vector<BonePose>& pose, const SkeletalAnimation& clip, float time) const
{
	ZoneScoped;

	pose.clear();
	if (m_RootNode)
	{
		appendPose(pose, *m_RootNode, clip, time);
	}
}

void AnimatedModelResourceFile::appendPose(Vector<BonePose>& pose, const SkeletonNode& node, const SkeletalAnimation& clip, float time) const
{
	BonePose bonePose = node.m_BindPose;
	clip.sample(node.m_Name, time, bonePose);
	pose.push_back(bonePose);

	for (auto& child : node.m_Children)
	{
		appendPose(pose, *child, clip, time);
	}
}

void AnimatedModelResourceFile::indexNodes(const SkeletonNode& node, int parent)
{
	// Same order as appendPose()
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

void AnimatedModelResourceFile::copyPoseToDuplicates(Vector<BonePose>& pose) const
{
	for (auto& [duplicate, first] : m_DuplicateNodes)
	{
		if (duplicate < (int)pose.size())
		{
			pose[duplicate] = pose[first];
		}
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

void AnimatedModelResourceFile::getFinalTransforms(Vector<Matrix>& transforms, const Vector<BonePose>& pose, RootExclusion rootExclusion, Vector<Matrix>* nodeTransforms) const
{
	ZoneScoped;

	transforms.assign(getBoneCount(), Matrix::Identity);
	Matrix rootInverseTransform = Matrix::Identity;
	if (m_RootNode && !pose.empty())
	{
		size_t nodeIndex = 0;
		if (nodeTransforms)
		{
			nodeTransforms->resize(pose.size());
		}
		computeModelTransforms(transforms, *m_RootNode, pose, nodeIndex, Matrix::Identity, rootExclusion, false, rootInverseTransform, nodeTransforms);
		if (nodeTransforms)
		{
			for (Matrix& nodeTransform : *nodeTransforms)
			{
				nodeTransform = nodeTransform * rootInverseTransform;
			}
		}
	}

	for (unsigned int i = 0; i < getBoneCount(); i++)
	{
		ZoneNamedN(matrixMultiplications, "Matrix transformation", true);
		transforms[i] = m_BoneOffsets[i] * transforms[i] * rootInverseTransform;
	}
}

void AnimatedModelResourceFile::computeModelTransforms(Vector<Matrix>& transforms, const SkeletonNode& node, const Vector<BonePose>& pose, size_t& nodeIndex, const Matrix& parentModelTransform, RootExclusion rootExclusion, bool isRootFound, Matrix& rootInverseTransform, Vector<Matrix>* nodeTransforms) const
{
	const size_t index = nodeIndex++;
	const BonePose& bonePose = pose[index];
	Matrix boneSpaceTransform = DirectX::XMMatrixAffineTransformation(bonePose.m_Scaling, Vector4::Zero, bonePose.m_Rotation, bonePose.m_Translation);
	Matrix currentModelTransform = boneSpaceTransform * parentModelTransform;

	if (nodeTransforms)
	{
		(*nodeTransforms)[index] = currentModelTransform;
	}

	auto bone = m_BoneMapping.find(node.m_Name);
	if (bone != m_BoneMapping.end())
	{
		if (!isRootFound)
		{
			switch (rootExclusion)
			{
			case RootExclusion::None:
				rootInverseTransform = Matrix::Identity;
				break;
			case RootExclusion::Translation:
				rootInverseTransform = Matrix::CreateTranslation(-currentModelTransform.Translation());
				break;
			case RootExclusion::All:
				rootInverseTransform = currentModelTransform.Invert();
				break;
			default:
				WARN("Unknown root exclusion setting found");
				break;
			}

			isRootFound = true;
		}

		transforms[bone->second] = currentModelTransform;
	}

	for (auto& child : node.m_Children)
	{
		computeModelTransforms(transforms, *child, pose, nodeIndex, currentModelTransform, rootExclusion, isRootFound, rootInverseTransform, nodeTransforms);
	}
}

const SkeletalAnimation* AnimatedModelResourceFile::getClip(const String& path)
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
	Ref<SkeletalAnimation>& clip = m_ExternalClips[path];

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

	SkeletalAnimation animation;
	animation.setDuration(anim->mDuration / ticksPerSecond);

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
		BoneAnimation boneAnims;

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
			RotationKeyframe keyframe;
			keyframe.m_Time = nodeAnim->mRotationKeys[k].mTime / ticksPerSecond;
			keyframe.m_Rotation = Quaternion::CreateFromRotationMatrix(
			    pre * Matrix::CreateFromQuaternion(Quaternion(value.x, value.y, value.z, value.w)) * post);
			boneAnims.addRotationKeyframe(keyframe);
		}

		// Only the hips move; other bones keep the model's own proportions
		if (isHips)
		{
			for (unsigned int k = 0; k < nodeAnim->mNumPositionKeys; k++)
			{
				const aiVector3D& value = nodeAnim->mPositionKeys[k].mValue;
				TranslationKeyframe keyframe;
				keyframe.m_Time = nodeAnim->mPositionKeys[k].mTime / ticksPerSecond;
				Vector3 world = Vector3::Transform(Vector3(value.x, value.y, value.z), clipParent) * unitRatio;
				keyframe.m_Translation = Vector3::Transform(world, modelParentInverse);
				boneAnims.addTranslationKeyframe(keyframe);
			}
		}
		else
		{
			TranslationKeyframe keyframe { 0.0f, bindPose.m_Translation };
			boneAnims.addTranslationKeyframe(keyframe);
		}

		ScalingKeyframe scalingKeyframe { 0.0f, bindPose.m_Scaling };
		boneAnims.addScalingKeyframe(scalingKeyframe);

		animation.addBoneAnimation(name, boneAnims);
	}

	if (matchedChannels == 0)
	{
		WARN("Animation file does not match the skeleton of " + getPath().generic_string() + ": " + path);
		return nullptr;
	}

	clip = std::make_shared<SkeletalAnimation>(animation);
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

		SkeletalAnimation animation;

		float durationInTicks = anim->mDuration;
		float ticksPerSecond = anim->mTicksPerSecond ? anim->mTicksPerSecond : 25.0f;
		float durationInSeconds = durationInTicks / ticksPerSecond;

		animation.setDuration(durationInSeconds);

		for (int j = 0; j < anim->mNumChannels; j++)
		{
			const aiNodeAnim* nodeAnim = anim->mChannels[j];

			BoneAnimation boneAnims;
			for (int k = 0; k < nodeAnim->mNumPositionKeys; k++)
			{
				TranslationKeyframe keyframe;

				keyframe.m_Time = nodeAnim->mPositionKeys[k].mTime / ticksPerSecond;

				keyframe.m_Translation.x = nodeAnim->mPositionKeys[k].mValue.x;
				keyframe.m_Translation.y = nodeAnim->mPositionKeys[k].mValue.y;
				keyframe.m_Translation.z = nodeAnim->mPositionKeys[k].mValue.z;

				boneAnims.addTranslationKeyframe(keyframe);
			}

			for (int k = 0; k < nodeAnim->mNumRotationKeys; k++)
			{
				RotationKeyframe keyframe;

				keyframe.m_Time = nodeAnim->mRotationKeys[k].mTime / ticksPerSecond;

				keyframe.m_Rotation.x = nodeAnim->mRotationKeys[k].mValue.x;
				keyframe.m_Rotation.y = nodeAnim->mRotationKeys[k].mValue.y;
				keyframe.m_Rotation.z = nodeAnim->mRotationKeys[k].mValue.z;
				keyframe.m_Rotation.w = nodeAnim->mRotationKeys[k].mValue.w;

				boneAnims.addRotationKeyframe(keyframe);
			}

			for (int k = 0; k < nodeAnim->mNumScalingKeys; k++)
			{
				ScalingKeyframe keyframe;

				keyframe.m_Time = nodeAnim->mScalingKeys[k].mTime / ticksPerSecond;

				keyframe.m_Scaling.x = nodeAnim->mScalingKeys[k].mValue.x;
				keyframe.m_Scaling.y = nodeAnim->mScalingKeys[k].mValue.y;
				keyframe.m_Scaling.z = nodeAnim->mScalingKeys[k].mValue.z;

				boneAnims.addScalingKeyframe(keyframe);
			}
			animation.addBoneAnimation(StripRigPrefix(nodeAnim->mNodeName.C_Str()), boneAnims);
		}
		m_Animations[anim->mName.C_Str()] = animation;
	}
}
