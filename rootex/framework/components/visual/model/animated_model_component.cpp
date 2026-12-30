#include "animated_model_component.h"

#include "core/resource_loader.h"
#include "framework/entity.h"
#include "renderer/render_pass.h"
#include "framework/systems/render_system.h"
#include "scene_loader.h"

#include "ozz/animation/runtime/blending_job.h"
#include "ozz/animation/runtime/ik_aim_job.h"
#include "ozz/animation/runtime/ik_two_bone_job.h"
#include "ozz/animation/runtime/local_to_model_job.h"
#include "ozz/base/maths/simd_quaternion.h"

DEFINE_COMPONENT(AnimatedModelComponent);

bool AnimatedModelComponent::s_IsIKEnabled = true;

static float SmoothStep(float x)
{
	x = std::clamp(x, 0.0f, 1.0f);
	return x * x * (3.0f - 2.0f * x);
}

AnimatedModelComponent::AnimatedModelComponent(Entity& owner, const JSON::json& data)
    : RenderableComponent(owner, data)
    , m_RootExclusion(data.value("rootExclusion", RootExclusion::None))
    , m_SpeedMultiplier(data.value("speedMultiplier", 1.0f))
    , m_IsPlaying(data.value("isPlayOnStart", false))
    , m_IsPlayOnStart(data.value("isPlayOnStart", false))
    , m_AnimationMode((AnimationMode)data.value("animationMode", (int)AnimationMode::None))
    , m_CurrentAnimationName(data.value("currentAnimationName", ""))
    , m_CurrentTimePosition(0.0f)
    , m_ExtraAnimations(data.value("extraAnimations", HashMap<String, String>()))
{
	assignOverrides(ResourceLoader::CreateAnimatedModelResourceFile(data.value("resFile", "rootex/assets/animation.dae")), data.value("materialOverrides", HashMap<String, String>()));
	m_FinalTransforms.resize(m_AnimatedModelResourceFile->getBoneCount());
	const ozz::animation::Skeleton* skeleton = m_AnimatedModelResourceFile->getSkeleton();
	m_Context = std::make_shared<ozz::animation::SamplingJob::Context>(skeleton ? skeleton->num_joints() : 0);
}

bool AnimatedModelComponent::setupData()
{
	assignBoundingBox();
	return true;
}

bool AnimatedModelComponent::preRender(float deltaMilliseconds)
{
	ZoneNamedN(componentpreRender, "Animated Model Pre-Render", true);
	RenderableComponent::preRender(deltaMilliseconds);
	return true;
}

void AnimatedModelComponent::render(float viewDistance)
{
	ZoneNamedN(componentRender, "Animated Model Render", true);
	RenderableComponent::render(viewDistance);

	std::sort(m_AnimatedModelResourceFile->getMeshes().begin(), m_AnimatedModelResourceFile->getMeshes().end(), CompareMaterials);

	bool uploadBones = true;
	for (auto& [material, meshes] : m_AnimatedModelResourceFile->getMeshes())
	{
		if (Ref<AnimatedBasicMaterialResourceFile> overridingMaterial = std::dynamic_pointer_cast<AnimatedBasicMaterialResourceFile>(m_MaterialOverrides[material.get()]))
		{
			if (uploadBones)
			{
				overridingMaterial->uploadAnimationBuffer(PerModelAnimationVSCBData(m_FinalTransforms));
				uploadBones = false;
			}
			RenderSystem::GetSingleton()->getRenderer()->bind(overridingMaterial.get(), material.get());

			for (auto& mesh : meshes)
			{
				RenderSystem::GetSingleton()->getRenderer()->draw(mesh.m_VertexBuffer.get(), mesh.getLOD(getLODFactor(viewDistance)).get());
			}
		}
	}
}

void AnimatedModelComponent::renderDepth(float viewDistance)
{
	bool uploadBones = true;
	for (auto& [material, meshes] : m_AnimatedModelResourceFile->getMeshes())
	{
		if (Ref<AnimatedBasicMaterialResourceFile> overridingMaterial = std::dynamic_pointer_cast<AnimatedBasicMaterialResourceFile>(m_MaterialOverrides[material.get()]))
		{
			if (overridingMaterial->isAlpha())
			{
				continue;
			}

			if (uploadBones)
			{
				overridingMaterial->uploadAnimationBuffer(PerModelAnimationVSCBData(m_FinalTransforms));
				uploadBones = false;
			}
			RenderSystem::GetSingleton()->getRenderer()->bindDepthOnly(overridingMaterial.get());

			for (auto& mesh : meshes)
			{
				RenderSystem::GetSingleton()->getRenderer()->draw(mesh.m_VertexBuffer.get(), mesh.getLOD(getLODFactor(viewDistance)).get());
			}
		}
	}
}

const AnimationClip* AnimatedModelComponent::findAnimation(const String& name)
{
	auto extra = m_ExtraAnimations.find(name);
	if (extra != m_ExtraAnimations.end())
	{
		if (const AnimationClip* clip = m_AnimatedModelResourceFile->getClip(extra->second))
		{
			return clip;
		}
	}

	auto& animations = m_AnimatedModelResourceFile->getAnimations();
	auto embedded = animations.find(name);
	return embedded != animations.end() ? embedded->second.get() : nullptr;
}

bool AnimatedModelComponent::warnIfMissing(const String& name)
{
	if (findAnimation(name))
	{
		return false;
	}
	// Scripts may ask every frame, so warn only once per name
	if (name != m_LastMissingName)
	{
		WARN("Animation " + name + " doesn't exist on " + m_AnimatedModelResourceFile->getPath().generic_string());
		m_LastMissingName = name;
	}
	return true;
}

Vector<String> AnimatedModelComponent::getAnimationNames()
{
	Vector<String> names = m_AnimatedModelResourceFile->getAnimationNames();
	for (auto& [name, path] : m_ExtraAnimations)
	{
		if (m_AnimatedModelResourceFile->getAnimations().count(name) == 0 && findAnimation(name))
		{
			names.push_back(name);
		}
	}
	return names;
}

bool AnimatedModelComponent::checkCurrentAnimationExists()
{
	if (!warnIfMissing(m_CurrentAnimationName))
	{
		return true;
	}
	const auto& animations = m_AnimatedModelResourceFile->getAnimations();
	if (animations.empty())
	{
		return false;
	}
	setAnimation(animations.begin()->first);
	return true;
}

void AnimatedModelComponent::update(float deltaMilliseconds)
{
	if (!checkCurrentAnimationExists())
	{
		return;
	}

	float elapsedSeconds = deltaMilliseconds * MS_TO_S;

	switch (m_IsPlayingOnce || !m_Layers.empty() ? AnimationMode::None : m_AnimationMode)
	{
	case AnimationMode::None:
	case AnimationMode::Looping:
		break;
	case AnimationMode::Alternating:
		if (m_CurrentTimePosition < getStartTime() || getEndTime() < m_CurrentTimePosition)
		{
			m_TimeDirection *= -1.0f;
			m_CurrentTimePosition = std::clamp(m_CurrentTimePosition, getStartTime(), getEndTime());
		}
		deltaMilliseconds *= m_TimeDirection;
		break;
	}
	m_CurrentTimePosition += deltaMilliseconds * m_SpeedMultiplier * MS_TO_S;
	if (m_Layers.empty() && !m_IsPlayingOnce && m_AnimationMode == AnimationMode::Looping && getEndTime() > 0.0f)
	{
		m_CurrentTimePosition -= std::floor(m_CurrentTimePosition / getEndTime()) * getEndTime();
	}

	const float ease = 1.0f - std::exp(-10.0f * elapsedSeconds);
	for (Layer& layer : m_Layers)
	{
		layer.m_Weight += (layer.m_TargetWeight - layer.m_Weight) * ease;
	}
	if (!m_Layers.empty())
	{
		m_Phase += m_Cadence * elapsedSeconds;
		m_Phase -= std::floor(m_Phase);
		m_CurrentTimePosition = m_Phase * getEndTime();
	}
	if (!m_IsInertiaPending)
	{
		m_InertiaTime += elapsedSeconds;
	}
	m_ReachTime += elapsedSeconds;

	updatePose(elapsedSeconds);
}

void AnimatedModelComponent::sampleClip(const AnimationClip& clip, float ratio, bool isLooping, ozz::animation::SamplingJob::Context& context, Vector<ozz::math::SoaTransform>& pose) const
{
	const ozz::animation::Skeleton& skeleton = *m_AnimatedModelResourceFile->getSkeleton();
	pose.resize(skeleton.num_soa_joints());

	ozz::animation::SamplingJob sampling;
	sampling.animation = clip.m_Animation.get();
	sampling.context = &context;
	sampling.ratio = std::clamp(ratio, 0.0f, 1.0f);
	sampling.output = ozz::make_span(pose);
	sampling.Run();

	const int hips = m_AnimatedModelResourceFile->getNodeIndex("Hips");
	if (isLooping && hips >= 0)
	{
		// Only the steady travel over a cycle is taken out, so that the sway and bounce stay
		ozz::math::Transform transform = GetJoint(pose, hips);
		const Vector3 travel = clip.m_Travel * sampling.ratio;
		transform.translation = transform.translation - ozz::math::Float3(travel.x, travel.y, travel.z);
		SetJoint(pose, hips, transform);
	}
}

void AnimatedModelComponent::samplePlaying(Vector<ozz::math::SoaTransform>& pose)
{
	const ozz::animation::Skeleton& skeleton = *m_AnimatedModelResourceFile->getSkeleton();
	if (m_Layers.empty())
	{
		const AnimationClip& clip = *findAnimation(m_CurrentAnimationName);
		const bool isLooping = !m_IsPlayingOnce && m_AnimationMode == AnimationMode::Looping;
		sampleClip(clip, m_CurrentTimePosition / clip.m_Duration, isLooping, *m_Context, pose);
		return;
	}

	Vector<ozz::animation::BlendingJob::Layer> layers;
	for (Layer& layer : m_Layers)
	{
		const AnimationClip* clip = findAnimation(layer.m_Name);
		if (!clip || layer.m_Weight < 0.001f)
		{
			continue;
		}
		const float ratio = m_Phase + clip->m_PhaseOffset;
		sampleClip(*clip, ratio - std::floor(ratio), true, *layer.m_Context, layer.m_Pose);
		ozz::animation::BlendingJob::Layer blended;
		blended.weight = layer.m_Weight;
		blended.transform = ozz::make_span(layer.m_Pose);
		layers.push_back(blended);
	}

	pose.resize(skeleton.num_soa_joints());
	ozz::animation::BlendingJob blending;
	blending.layers = ozz::make_span(layers);
	blending.rest_pose = skeleton.joint_rest_poses();
	blending.output = ozz::make_span(pose);
	blending.Run();
}

void AnimatedModelComponent::inertialize(Vector<ozz::math::SoaTransform>& pose)
{
	const int joints = m_AnimatedModelResourceFile->getSkeleton()->num_joints();
	if (m_IsInertiaPending)
	{
		m_IsInertiaPending = false;
		m_InertiaTime = 0.0f;
		m_OffsetRotations.resize(joints);
		m_OffsetTranslations.resize(joints);
		for (int i = 0; i < joints; i++)
		{
			const ozz::math::Transform from = GetJoint(m_Pose, i);
			const ozz::math::Transform to = GetJoint(pose, i);
			const Quaternion fromRotation(from.rotation.x, from.rotation.y, from.rotation.z, from.rotation.w);
			Quaternion toInverse(-to.rotation.x, -to.rotation.y, -to.rotation.z, to.rotation.w);
			m_OffsetRotations[i] = DirectX::XMQuaternionMultiply(toInverse, fromRotation);
			m_OffsetTranslations[i] = Vector3(from.translation.x - to.translation.x, from.translation.y - to.translation.y, from.translation.z - to.translation.z);
		}
	}
	if (m_InertiaTime >= m_InertiaDuration || (int)m_OffsetRotations.size() != joints)
	{
		return;
	}

	// A critically damped spring from the offset to nothing. What it would still have left at the end is taken
	// off along the way: dropping it there shows as a twitch
	const float stiffness = 4.74f;
	const float decay = stiffness * m_InertiaTime / m_InertiaDuration;
	const float residue = (1.0f + stiffness) * std::exp(-stiffness);
	const float left = ((1.0f + decay) * std::exp(-decay) - residue) / (1.0f - residue);
	for (int i = 0; i < joints; i++)
	{
		ozz::math::Transform transform = GetJoint(pose, i);
		const Quaternion rotation(transform.rotation.x, transform.rotation.y, transform.rotation.z, transform.rotation.w);
		const Quaternion offset = Quaternion::Slerp(Quaternion::Identity, m_OffsetRotations[i], left);
		const Quaternion result = DirectX::XMQuaternionMultiply(rotation, offset);
		transform.rotation = ozz::math::Quaternion(result.x, result.y, result.z, result.w);
		const Vector3 translation = m_OffsetTranslations[i] * left;
		transform.translation = transform.translation + ozz::math::Float3(translation.x, translation.y, translation.z);
		SetJoint(pose, i, transform);
	}
}

void AnimatedModelComponent::updatePose(float elapsedSeconds)
{
	if (!m_AnimatedModelResourceFile->getSkeleton())
	{
		return;
	}

	Vector<ozz::math::SoaTransform> pose;
	samplePlaying(pose);
	inertialize(pose);
	m_Pose = pose;

	// Adjusted on a copy, so that a transition which starts from this pose doesn't adjust it twice
	m_ProceduralPose = m_Pose;
	updateContacts();
	m_StrideScale += (m_TargetStrideScale - m_StrideScale) * (1.0f - std::exp(-10.0f * elapsedSeconds));
	applyOrientationWarp(elapsedSeconds);
	applyProcedural(elapsedSeconds);
	applyPose(getTransformComponent()->getAbsoluteTransform());
	m_AnimatedModelResourceFile->copyPoseToDuplicates(m_ProceduralPose);
	updateModels();

	m_AnimatedModelResourceFile->getFinalTransforms(m_FinalTransforms, m_Models, m_RootExclusion, &m_NodeTransforms);
}

bool AnimatedModelComponent::IsIKEnabled()
{
	static const bool isDisabledByEnvironment = std::getenv("RTX_NO_IK") != nullptr;
	return s_IsIKEnabled && !isDisabledByEnvironment;
}

void AnimatedModelComponent::setFootIK(bool enabled, float floorHeight)
{
	m_IsFootIK = enabled;
	m_FloorHeight = floorHeight;
}

void AnimatedModelComponent::setLookTarget(const Vector3& target)
{
	m_HasLookTarget = true;
	m_LookTarget = target;
}

void AnimatedModelComponent::reachFor(const Vector3& target, float stopShort, float lead, float release)
{
	m_ReachTarget = target;
	m_ReachStopShort = stopShort;
	m_ReachLead = std::max(lead, 0.01f);
	m_ReachRelease = std::max(release, 0.01f);
	m_ReachTime = 0.0f;
}

bool AnimatedModelComponent::isProcedural() const
{
	const bool isReaching = m_ReachTime < m_ReachLead + m_ReachRelease;
	const bool isLooking = m_HasLookTarget || std::abs(m_LookYaw) > 0.001f || std::abs(m_LookPitch) > 0.001f;
	const bool isWarping = std::abs(m_Warp - m_TargetWarp) > 0.001f;
	const bool isPosed = !m_PoseTurns.empty() || !m_PoseLimbs.empty() || m_PoseShift.LengthSquared() > 0.0f;
	return isWarping || isPosed || (IsIKEnabled() && (m_IsFootIK || isLooking || isReaching));
}

void AnimatedModelComponent::updateModels(int from)
{
	const ozz::animation::Skeleton& skeleton = *m_AnimatedModelResourceFile->getSkeleton();
	m_Models.resize(skeleton.num_joints());

	ozz::animation::LocalToModelJob job;
	job.skeleton = &skeleton;
	job.input = ozz::make_span(m_ProceduralPose);
	job.output = ozz::make_span(m_Models);
	if (from >= 0)
	{
		job.from = from;
	}
	job.Run();
}

Vector3 AnimatedModelComponent::getJointPosition(int joint) const
{
	float position[4];
	ozz::math::StorePtrU(m_Models[joint].cols[3], position);
	return Vector3(position[0], position[1], position[2]);
}

void AnimatedModelComponent::correctJoint(int joint, const ozz::math::SimdQuaternion& correction)
{
	float values[4];
	ozz::math::StorePtrU(correction.xyzw, values);
	ozz::math::Transform transform = GetJoint(m_ProceduralPose, joint);
	transform.rotation = transform.rotation * ozz::math::Quaternion(values[0], values[1], values[2], values[3]);
	SetJoint(m_ProceduralPose, joint, transform);
}

void AnimatedModelComponent::solveTwoBone(int upper, int middle, int end, const Vector3& target, const Vector3& bendHint, float weight)
{
	const Vector3 root = getJointPosition(upper);
	const Vector3 joint = getJointPosition(middle);
	const Vector3 tip = getJointPosition(end);
	const Vector3 chain = tip - root;
	const float length = Vector3::Distance(root, joint) + Vector3::Distance(joint, tip);
	if (length <= 0.0f || chain.LengthSquared() <= 0.0f)
	{
		return;
	}

	// The pole is where the clip has the knee or elbow, off the line from end to end. The hint only
	// matters when the chain is straight.
	Vector3 pole = joint - (root + chain * ((joint - root).Dot(chain) / chain.LengthSquared()));
	pole += bendHint * (length * 0.02f);
	Vector3 axis = chain.Cross(pole);
	if (axis.LengthSquared() <= 0.0f)
	{
		return;
	}
	const Matrix middleModel = ToMatrix(m_Models[middle]);
	axis = Vector3::TransformNormal(axis, middleModel.Invert());
	axis.Normalize();
	const Matrix endModel = ToMatrix(m_Models[end]);

	ozz::math::SimdQuaternion upperCorrection;
	ozz::math::SimdQuaternion middleCorrection;
	ozz::animation::IKTwoBoneJob job;
	job.start_joint = &m_Models[upper];
	job.mid_joint = &m_Models[middle];
	job.end_joint = &m_Models[end];
	job.target = ToSimd(target);
	job.pole_vector = ToSimd(pole);
	job.mid_axis = ToSimd(axis);
	// Exact up to full stretch, so that a held foot stays held
	job.soften = 1.0f;
	job.weight = weight;
	job.start_joint_correction = &upperCorrection;
	job.mid_joint_correction = &middleCorrection;
	if (!job.Run())
	{
		return;
	}
	correctJoint(upper, upperCorrection);
	correctJoint(middle, middleCorrection);
	updateModels(upper);

	Matrix endLocal = endModel * ToMatrix(m_Models[middle]).Invert();
	Vector3 scaling;
	Vector3 translation;
	Quaternion rotation;
	if (endLocal.Decompose(scaling, rotation, translation))
	{
		ozz::math::Transform transform = GetJoint(m_ProceduralPose, end);
		transform.rotation = ozz::math::Quaternion(rotation.x, rotation.y, rotation.z, rotation.w);
		SetJoint(m_ProceduralPose, end, transform);
		updateModels(end);
	}
}

void AnimatedModelComponent::rotateJoint(int joint, const Matrix& rotation)
{
	const int parent = m_AnimatedModelResourceFile->getParentIndex(joint);
	const Matrix parentModel = parent >= 0 ? ToMatrix(m_Models[parent]) : Matrix::Identity;
	Matrix model = ToMatrix(m_Models[joint]);
	const Vector3 position = model.Translation();
	model.Translation(Vector3::Zero);
	model = model * rotation;
	model.Translation(position);

	Matrix local = model * parentModel.Invert();
	Vector3 scaling;
	Vector3 translation;
	Quaternion turned;
	if (local.Decompose(scaling, turned, translation))
	{
		ozz::math::Transform transform = GetJoint(m_ProceduralPose, joint);
		transform.rotation = ozz::math::Quaternion(turned.x, turned.y, turned.z, turned.w);
		SetJoint(m_ProceduralPose, joint, transform);
		updateModels(joint);
	}
}

void AnimatedModelComponent::applyOrientationWarp(float elapsedSeconds)
{
	m_Warp += (m_TargetWarp - m_Warp) * (1.0f - std::exp(-10.0f * elapsedSeconds));
	const int hips = m_AnimatedModelResourceFile->getNodeIndex("Hips");
	if (std::abs(m_Warp) < 0.001f || hips < 0)
	{
		return;
	}
	updateModels();
	rotateJoint(hips, Matrix::CreateFromAxisAngle(Vector3::UnitY, m_Warp));
	static const char* spine[] = { "Spine", "Spine1", "Spine2" };
	for (const char* name : spine)
	{
		const int node = m_AnimatedModelResourceFile->getNodeIndex(name);
		if (node >= 0)
		{
			rotateJoint(node, Matrix::CreateFromAxisAngle(Vector3::UnitY, -m_Warp / 3.0f));
		}
	}
}

void AnimatedModelComponent::resetFeet()
{
	m_Feet[0] = FootPlant();
	m_Feet[1] = FootPlant();
	m_PelvisDrop = 0.0f;
}

const AnimationClip* AnimatedModelComponent::getLeadingClip(float& ratio)
{
	const AnimationClip* clip = findAnimation(m_CurrentAnimationName);
	if (!clip)
	{
		return nullptr;
	}
	if (m_Layers.empty())
	{
		ratio = std::clamp(m_CurrentTimePosition / clip->m_Duration, 0.0f, 1.0f);
	}
	else
	{
		ratio = m_Phase + clip->m_PhaseOffset;
		ratio -= std::floor(ratio);
	}
	return clip;
}

void AnimatedModelComponent::updateContacts()
{
	float ratio = 0.0f;
	const AnimationClip* clip = m_IsPlayingOnce ? nullptr : getLeadingClip(ratio);
	for (int foot = 0; foot < 2; foot++)
	{
		const bool isDown = clip && clip->isDown(foot, ratio);
		if (isDown && !m_IsDown[foot] && !m_Layers.empty())
		{
			m_StepCount++;
		}
		m_IsDown[foot] = isDown;
	}
}

float AnimatedModelComponent::getStride(const String& name)
{
	const AnimationClip* clip = findAnimation(name);
	if (!clip)
	{
		return 0.0f;
	}
	return Vector3::TransformNormal(clip->m_Stride, getTransformComponent()->getAbsoluteTransform()).Length();
}

void AnimatedModelComponent::applyFootIK(const Matrix& world, float elapsedSeconds)
{
	static const char* legs[2][4] = { { "LeftUpLeg", "LeftLeg", "LeftFoot", "LeftToeBase" }, { "RightUpLeg", "RightLeg", "RightFoot", "RightToeBase" } };
	// Metres. A toe is held where it comes down for as long as the clip keeps that foot down. Standing, a
	// foot left too far behind the clip steps over; moving, it is let go of
	const float plantHeight = 0.08f;
	const float touchHeight = 0.025f;
	const float standingDrift = 0.12f;
	const float movingDrift = 0.4f;
	// Radians the hips may turn over a planted foot before it has to come round with them
	const float maxTwist = 0.5f;
	const float stepTwist = 0.25f;
	const float stepTurn = 0.9f;
	const float gaitStride = 0.6f;
	// Radians a second
	const float turningSpeed = 0.3f;
	const float releaseSeconds = 0.15f;
	const float stepSeconds = 0.25f;
	const float stepHeight = 0.12f;
	const float clearance = 0.05f;
	const float clearanceSeconds = 0.05f;
	const float maxDrop = 0.1f;

	const int hips = m_AnimatedModelResourceFile->getNodeIndex("Hips");
	int nodes[2][4];
	for (int leg = 0; leg < 2; leg++)
	{
		for (int i = 0; i < 4; i++)
		{
			nodes[leg][i] = m_AnimatedModelResourceFile->getNodeIndex(legs[leg][i]);
			if (nodes[leg][i] < 0 || hips < 0)
			{
				return;
			}
		}
	}
	if (m_AnkleHeight < 0.0f)
	{
		const auto restHeight = [&](int node) {
			return std::max(Vector3::Transform(m_AnimatedModelResourceFile->getRestPosition(node), world).y - world.Translation().y, 0.0f);
		};
		m_AnkleHeight = restHeight(nodes[0][2]);
		m_ToeHeight = restHeight(nodes[0][3]);
	}

	const Matrix toModel = world.Invert();
	const Vector3 origin = world.Translation();
	const float travelled = Vector3::Distance(origin, m_LastOrigin);
	if (travelled > 0.5f)
	{
		// Teleported
		resetFeet();
	}
	const bool isStanding = elapsedSeconds <= 0.0f || travelled < 0.1f * elapsedSeconds;
	const Vector3 moved = travelled > 0.5f ? Vector3::Zero : origin - m_LastOrigin;
	m_LastOrigin = origin;

	// The way the clip walks, along which its steps are lengthened
	float ratio = 0.0f;
	const AnimationClip* clip = m_IsPlayingOnce ? nullptr : getLeadingClip(ratio);
	// Metres a cycle. A standing clip which shuffles its feet is not a gait
	const bool isWalking = clip && Vector3::TransformNormal(clip->m_Stride, world).Length() > gaitStride;
	Vector3 way;
	if (clip)
	{
		way = Vector3::TransformNormal(Vector3::TransformNormal(clip->m_Stride, Matrix::CreateFromAxisAngle(Vector3::UnitY, m_Warp)), world);
		way.Normalize();
	}
	const Vector3 pelvis = Vector3::Transform(getJointPosition(hips), world);
	// From the left hip joint to the right one
	Vector3 sideways = Vector3::Transform(getJointPosition(nodes[1][0]), world) - Vector3::Transform(getJointPosition(nodes[0][0]), world);
	sideways.y = 0.0f;
	sideways.Normalize();
	const float hipYaw = std::atan2(sideways.x, sideways.z);
	const float turn = std::remainder(hipYaw - m_HipYaw, DirectX::XM_2PI);
	m_HipYaw = hipYaw;
	const float facing = std::atan2(world.Forward().x, world.Forward().z);
	const bool isTurning = std::abs(std::remainder(facing - m_Facing, DirectX::XM_2PI)) > turningSpeed * elapsedSeconds;
	m_Facing = facing;
	// A looping clip which stands, on a body which stays put, is left to move its own feet: it may shuffle them,
	// and holding them then only adds steps of our own
	const bool isAtRest = !isWalking && !m_IsPlayingOnce && isStanding && !isTurning && !isTransitioning();

	Vector3 targets[2];
	Vector3 ankles[2];
	float drop = std::max(m_StrideScale - 1.0f, 0.0f) * 0.2f;
	for (int leg = 0; leg < 2; leg++)
	{
		FootPlant& foot = m_Feet[leg];
		Vector3 ankle = Vector3::Transform(getJointPosition(nodes[leg][2]), world);
		Vector3 toe = Vector3::Transform(getJointPosition(nodes[leg][3]), world);
		ankles[leg] = ankle;
		const Vector3 stretch = way * (way.Dot(ankle - pelvis) * (m_StrideScale - 1.0f));
		ankle += stretch;
		toe += stretch;

		const float height = toe.y - m_FloorHeight - m_ToeHeight;
		// A toe coming down on the floor, or resting there, is held, though the clip's own contact may not say so
		const bool isLanding = height < touchHeight && height - foot.m_Height < 0.1f * elapsedSeconds;
		// A one-off or standing clip says nothing about its feet, so those on the floor are planted. A held one
		// has to rise further to be let go of, or breathing would lift and catch it again and again
		const bool isDown = isWalking ? height < plantHeight && (m_IsDown[leg] || isLanding)
		                              : !isAtRest && height < (foot.m_IsLocked ? plantHeight : 0.6f * plantHeight);
		foot.m_Height = height;
		foot.m_Turned += turn;
		const float drift = Vector2(foot.m_Lock.x - toe.x, foot.m_Lock.z - toe.z).Length();
		const Vector3 hip = Vector3::Transform(getJointPosition(nodes[leg][0]), world);
		const Vector3 knee = Vector3::Transform(getJointPosition(nodes[leg][1]), world);
		const float length = Vector3::Distance(hip, knee) + Vector3::Distance(knee, ankles[leg]);
		if (foot.m_IsLocked)
		{
			const bool isOtherStepping = m_Feet[1 - leg].m_Step >= 0.0f;
			// Too far behind the clip, or left on the other leg's side by a turn
			const Vector3 held = ankle + Vector3(foot.m_Lock.x - toe.x, 0.0f, foot.m_Lock.z - toe.z);
			const bool isAcross = (held - pelvis).Dot(sideways) * (leg == 0 ? 1.0f : -1.0f) > 0.03f;
			const bool isLeftBehind = drift > (isStanding && !isOtherStepping ? standingDrift : movingDrift) || (isAcross && drift > standingDrift) || std::abs(foot.m_Turned) > maxTwist;
			if (!isDown || isLeftBehind)
			{
				foot.m_IsLocked = false;
				// A held foot which has somewhere to go steps there off the floor rather than dragging
				if (isLeftBehind || isTransitioning() || drift > (isAtRest ? standingDrift : 0.04f))
				{
					foot.m_Step = 0.0f;
				}
				else
				{
					foot.m_Offset = Vector3(foot.m_Lock.x - toe.x, 0.0f, foot.m_Lock.z - toe.z);
					foot.m_Weight = 1.0f;
				}
			}
		}
		if (foot.m_Step >= 0.0f)
		{
			// Once it is off the floor, where it stepped from comes along with the body, or a runner's foot trails
			const float carry = std::clamp((foot.m_Step - 0.1f) / 0.2f, 0.0f, 1.0f);
			foot.m_Lock.x += moved.x * carry;
			foot.m_Lock.z += moved.z * carry;
			// A step taken because the hips are swinging round keeps up with them
			foot.m_Step += std::max(elapsedSeconds / stepSeconds, std::abs(turn) / stepTurn);
			if (foot.m_Step >= 1.0f)
			{
				foot.m_Step = -1.0f;
				foot.m_Weight = 0.0f;
			}
		}
		if (!foot.m_IsLocked && isDown && foot.m_Step < 0.0f)
		{
			foot.m_IsLocked = true;
			// Where it is on screen, so that nothing jumps
			foot.m_Lock = toe + foot.m_Offset * SmoothStep(foot.m_Weight);
			foot.m_Turned = 0.0f;
		}

		Vector3 shown;
		float lift = 0.0f;
		if (foot.m_IsLocked)
		{
			foot.m_Offset = Vector3(foot.m_Lock.x - toe.x, 0.0f, foot.m_Lock.z - toe.z);
			foot.m_Weight = 1.0f;
			shown = foot.m_Offset;
		}
		else if (foot.m_Step >= 0.0f)
		{
			// Lifts, then travels, then comes down
			// Round the hips by as much as they have turned, so that the feet don't pass through each other
			const float left = 1.0f - SmoothStep((foot.m_Step - 0.2f) / 0.6f);
			const Vector3 from(foot.m_Lock.x - pelvis.x, 0.0f, foot.m_Lock.z - pelvis.z);
			const Vector3 to(toe.x - pelvis.x, 0.0f, toe.z - pelvis.z);
			const Vector3 carried = Vector3::Transform(from, Matrix::CreateRotationY(foot.m_Turned));
			// Once in the air it may not lag far behind the hips; on the floor still, it stays where it is
			const float limit = stepTwist + DirectX::XM_PI * (1.0f - SmoothStep((foot.m_Step - 0.15f) / 0.25f));
			shown = Vector3::Transform(Vector3::Lerp(to, carried, left), Matrix::CreateRotationY(-std::clamp(foot.m_Turned * left, -limit, limit))) - to;
			lift = stepHeight * std::sin(DirectX::XM_PI * foot.m_Step);
		}
		else
		{
			foot.m_Weight = std::max(foot.m_Weight - elapsedSeconds / releaseSeconds, 0.0f);
			shown = foot.m_Offset * SmoothStep(foot.m_Weight);
		}

		// A swinging foot clears the floor, so that it can't be seen to skate over it
		const bool isSwinging = !foot.m_IsLocked && foot.m_Step < 0.0f && isWalking;
		foot.m_Clearance = std::clamp(foot.m_Clearance + (isSwinging ? elapsedSeconds : -elapsedSeconds) / clearanceSeconds, 0.0f, 1.0f);
		// Only while it has some: a standing toe may rest a little under the floor, and isn't to be lifted for that
		if (!foot.m_IsLocked && foot.m_Clearance > 0.0f)
		{
			lift = std::max(lift, clearance * foot.m_Clearance - height);
		}

		targets[leg] = ankle + shown;
		// Never through the floor
		targets[leg].y = std::max(ankle.y + lift, m_FloorHeight + 0.6f * m_AnkleHeight);

		const float flat = Vector2(targets[leg].x - hip.x, targets[leg].z - hip.z).Length();
		if (foot.m_IsLocked && flat < length)
		{
			drop = std::max(drop, hip.y - targets[leg].y - std::sqrt(length * length - flat * flat));
		}
	}

	m_PelvisDrop += (std::clamp(drop, 0.0f, maxDrop) - m_PelvisDrop) * (1.0f - std::exp(-10.0f * elapsedSeconds));
	if (m_PelvisDrop > 0.001f)
	{
		const int parent = m_AnimatedModelResourceFile->getParentIndex(hips);
		Vector3 sink = Vector3::TransformNormal(Vector3(0.0f, -m_PelvisDrop, 0.0f), toModel);
		if (parent >= 0)
		{
			sink = Vector3::TransformNormal(sink, ToMatrix(m_Models[parent]).Invert());
		}
		ozz::math::Transform transform = GetJoint(m_ProceduralPose, hips);
		transform.translation = transform.translation + ozz::math::Float3(sink.x, sink.y, sink.z);
		SetJoint(m_ProceduralPose, hips, transform);
		updateModels(hips);
	}

	for (int leg = 0; leg < 2; leg++)
	{
		if (m_PelvisDrop > 0.001f || Vector3::Distance(targets[leg], ankles[leg]) > 0.001f)
		{
			// Knees bend forwards, which is -Z for the characters
			solveTwoBone(nodes[leg][0], nodes[leg][1], nodes[leg][2], Vector3::Transform(targets[leg], toModel), Vector3(0.0f, 0.0f, -1.0f), 1.0f);
		}
	}
}

void AnimatedModelComponent::applyLookAt(const Matrix& world, float elapsedSeconds)
{
	static const Pair<const char*, float> chain[] = { { "Spine", 0.12f }, { "Spine1", 0.16f }, { "Spine2", 0.17f }, { "Neck", 0.25f }, { "Head", 0.3f } };
	const int head = m_AnimatedModelResourceFile->getNodeIndex("Head");
	if (head < 0)
	{
		return;
	}

	// Characters face -Z in model space
	const Vector3 forward(0.0f, 0.0f, -1.0f);
	float yaw = 0.0f;
	float pitch = 0.0f;
	if (m_HasLookTarget)
	{
		const Vector3 direction = Vector3::Transform(m_LookTarget, world.Invert()) - getJointPosition(head);
		const Vector3 flat(direction.x, 0.0f, direction.z);
		const float angle = std::atan2(forward.Cross(flat).y, forward.Dot(flat));
		// What is behind is not looked at
		if (std::abs(angle) < 2.2f)
		{
			yaw = std::clamp(angle, -1.1f, 1.1f);
			pitch = std::clamp(std::atan2(direction.y, flat.Length()), -0.4f, 0.4f);
		}
	}
	const float blend = 1.0f - std::exp(-6.0f * elapsedSeconds);
	m_LookYaw += (yaw - m_LookYaw) * blend;
	m_LookPitch += (pitch - m_LookPitch) * blend;
	if (std::abs(m_LookYaw) < 0.001f && std::abs(m_LookPitch) < 0.001f)
	{
		return;
	}

	// Each joint of the chain aims the character's forward a share of the way there, which keeps what the
	// clip does with the head and back
	const Vector3 side = forward.Cross(Vector3::UnitY);
	for (auto& [name, share] : chain)
	{
		const int node = m_AnimatedModelResourceFile->getNodeIndex(name);
		if (node < 0)
		{
			continue;
		}
		const Matrix inverse = ToMatrix(m_Models[node]).Invert();
		Vector3 localForward = Vector3::TransformNormal(forward, inverse);
		Vector3 localUp = Vector3::TransformNormal(Vector3::UnitY, inverse);
		localForward.Normalize();
		localUp.Normalize();
		const Matrix turn = Matrix::CreateFromAxisAngle(side, m_LookPitch * share) * Matrix::CreateFromAxisAngle(Vector3::UnitY, m_LookYaw * share);
		const Vector3 aim = Vector3::TransformNormal(forward, turn);

		ozz::math::SimdQuaternion correction;
		ozz::animation::IKAimJob job;
		job.joint = &m_Models[node];
		job.forward = ToSimd(localForward);
		job.up = ToSimd(localUp);
		job.pole_vector = ToSimd(Vector3::UnitY);
		job.target = ToSimd(getJointPosition(node) + aim * 1000.0f);
		job.joint_correction = &correction;
		if (job.Run())
		{
			correctJoint(node, correction);
			updateModels(node);
		}
	}
}

void AnimatedModelComponent::applyReach(const Matrix& world)
{
	if (m_ReachTime >= m_ReachLead + m_ReachRelease)
	{
		return;
	}
	const int shoulder = m_AnimatedModelResourceFile->getNodeIndex("RightArm");
	const int elbow = m_AnimatedModelResourceFile->getNodeIndex("RightForeArm");
	const int hand = m_AnimatedModelResourceFile->getNodeIndex("RightHand");
	if (shoulder < 0 || elbow < 0 || hand < 0)
	{
		return;
	}

	const float weight = m_ReachTime < m_ReachLead ? SmoothStep(m_ReachTime / m_ReachLead) : SmoothStep(1.0f - (m_ReachTime - m_ReachLead) / m_ReachRelease);
	Vector3 away = m_ReachTarget - Vector3::Transform(getJointPosition(shoulder), world);
	away.Normalize();
	const Vector3 current = Vector3::Transform(getJointPosition(hand), world);
	Vector3 offset = m_ReachTarget - away * m_ReachStopShort - current;
	// Only a correction: the swing of the clip must stay recognisable
	const float maxOffset = 0.45f;
	if (offset.Length() > maxOffset)
	{
		offset *= maxOffset / offset.Length();
	}
	// Elbows bend back and down
	solveTwoBone(shoulder, elbow, hand, Vector3::Transform(current + offset, world.Invert()), Vector3(0.0f, -0.6f, 0.8f), weight);
}

void AnimatedModelComponent::applyProcedural(float elapsedSeconds)
{
	if (!IsIKEnabled() || !isProcedural() || m_RootExclusion != RootExclusion::None || m_ProceduralPose.empty())
	{
		resetFeet();
		return;
	}
	const Matrix world = getTransformComponent()->getAbsoluteTransform();
	updateModels();
	applyLookAt(world, elapsedSeconds);
	if (m_IsFootIK)
	{
		applyFootIK(world, elapsedSeconds);
	}
	else
	{
		resetFeet();
	}
	applyReach(world);
}

void AnimatedModelComponent::setPoseLimb(const String& end, const Vector3& target, const Vector3& pole, const Vector3& along, const Vector3& thumb, float curl, float weight)
{
	m_PoseLimbs[end] = PoseLimb { target, pole, along, thumb, curl, weight };
}

void AnimatedModelComponent::clearPose()
{
	m_PoseShift = Vector3::Zero;
	m_PoseTurns.clear();
	m_PoseLimbs.clear();
}

void AnimatedModelComponent::orientHand(const String& hand, const Vector3& along, const Vector3& thumb, float curl, float weight)
{
	const int wrist = m_AnimatedModelResourceFile->getNodeIndex(hand);
	const int middle = m_AnimatedModelResourceFile->getNodeIndex(hand + "Middle1");
	const int index = m_AnimatedModelResourceFile->getNodeIndex(hand + "Index1");
	const int ring = m_AnimatedModelResourceFile->getNodeIndex(hand + "Ring1");
	if (wrist < 0 || middle < 0 || index < 0 || ring < 0)
	{
		return;
	}

	// An orthonormal frame of where the fingers and the thumb point
	const auto frame = [](Vector3 forward, Vector3 side) {
		forward.Normalize();
		side -= forward * side.Dot(forward);
		side.Normalize();
		const Vector3 third = forward.Cross(side);
		return Matrix(
		    forward.x, forward.y, forward.z, 0.0f,
		    side.x, side.y, side.z, 0.0f,
		    third.x, third.y, third.z, 0.0f,
		    0.0f, 0.0f, 0.0f, 1.0f);
	};
	if (along.LengthSquared() > 0.0f && thumb.LengthSquared() > 0.0f)
	{
		const Matrix from = frame(getJointPosition(middle) - getJointPosition(wrist), getJointPosition(index) - getJointPosition(ring));
		const Matrix turn = from.Transpose() * frame(along, thumb);
		rotateJoint(wrist, Matrix::CreateFromQuaternion(Quaternion::Slerp(Quaternion::Identity, Quaternion::CreateFromRotationMatrix(turn), weight)));
	}
	if (curl == 0.0f)
	{
		return;
	}
	// Across the knuckles, about which the fingers close
	Vector3 axis = getJointPosition(index) - getJointPosition(ring);
	axis.Normalize();
	// The two hands mirror each other
	const float way = hand == "LeftHand" ? -1.0f : 1.0f;
	for (const char* finger : { "Index", "Middle", "Ring", "Pinky" })
	{
		for (int i = 1; i <= 3; i++)
		{
			const int joint = m_AnimatedModelResourceFile->getNodeIndex(hand + finger + std::to_string(i));
			if (joint >= 0)
			{
				rotateJoint(joint, Matrix::CreateFromAxisAngle(axis, way * curl * weight));
			}
		}
	}
}

void AnimatedModelComponent::applyPose(const Matrix& world)
{
	const int hips = m_AnimatedModelResourceFile->getNodeIndex("Hips");
	if (hips < 0 || m_ProceduralPose.empty() || (m_PoseTurns.empty() && m_PoseLimbs.empty() && m_PoseShift.LengthSquared() == 0.0f))
	{
		return;
	}
	const Matrix toModel = world.Invert();
	updateModels();

	static const char* limbs[4][3] = { { "LeftUpLeg", "LeftLeg", "LeftFoot" }, { "RightUpLeg", "RightLeg", "RightFoot" }, { "LeftArm", "LeftForeArm", "LeftHand" }, { "RightArm", "RightForeArm", "RightHand" } };
	int nodes[4][3];
	for (int limb = 0; limb < 4; limb++)
	{
		for (int i = 0; i < 3; i++)
		{
			nodes[limb][i] = m_AnimatedModelResourceFile->getNodeIndex(limbs[limb][i]);
			if (nodes[limb][i] < 0)
			{
				return;
			}
		}
	}
	// Where the clip has the ankles, which the hips' moving mustn't drag along
	const Vector3 ankles[2] = { getJointPosition(nodes[0][2]), getJointPosition(nodes[1][2]) };

	if (m_PoseShift.LengthSquared() > 0.0f)
	{
		Vector3 shift = Vector3::TransformNormal(m_PoseShift, toModel);
		const int parent = m_AnimatedModelResourceFile->getParentIndex(hips);
		if (parent >= 0)
		{
			shift = Vector3::TransformNormal(shift, ToMatrix(m_Models[parent]).Invert());
		}
		ozz::math::Transform transform = GetJoint(m_ProceduralPose, hips);
		transform.translation = transform.translation + ozz::math::Float3(shift.x, shift.y, shift.z);
		SetJoint(m_ProceduralPose, hips, transform);
		updateModels(hips);
	}
	// Parents before children: the skeleton's order
	Vector<Pair<int, Vector3>> turns;
	for (auto& [name, radians] : m_PoseTurns)
	{
		const int node = m_AnimatedModelResourceFile->getNodeIndex(name);
		if (node >= 0)
		{
			turns.push_back({ node, radians });
		}
	}
	std::sort(turns.begin(), turns.end(), [](const auto& a, const auto& b) { return a.first < b.first; });
	for (auto& [node, radians] : turns)
	{
		rotateJoint(node, Matrix::CreateFromYawPitchRoll(radians.y, radians.x, radians.z));
	}

	for (int limb = 0; limb < 4; limb++)
	{
		const auto found = m_PoseLimbs.find(limbs[limb][2]);
		const bool isPlaced = found != m_PoseLimbs.end() && found->second.m_Weight > 0.0f;
		if (limb < 2)
		{
			// Knees bend forwards, which is -Z for the characters
			const Vector3 target = isPlaced ? Vector3::Lerp(ankles[limb], Vector3::Transform(found->second.m_Target, toModel), found->second.m_Weight) : ankles[limb];
			const Vector3 pole = isPlaced ? Vector3::TransformNormal(found->second.m_Pole, toModel) : Vector3(0.0f, 0.0f, -1.0f);
			solveTwoBone(nodes[limb][0], nodes[limb][1], nodes[limb][2], target, pole, 1.0f);
		}
		else if (isPlaced)
		{
			const PoseLimb& placed = found->second;
			Vector3 pole = Vector3::TransformNormal(placed.m_Pole, toModel);
			pole.Normalize();
			// The elbow is turned to the pole and not only hinted at it: an arm hanging bent in the clip
			// would otherwise stay on that side
			const Vector3 target = Vector3::Transform(placed.m_Target, toModel);
			solveTwoBone(nodes[limb][0], nodes[limb][1], nodes[limb][2], target, pole, placed.m_Weight);
			const Vector3 shoulder = getJointPosition(nodes[limb][0]);
			Vector3 axis = getJointPosition(nodes[limb][2]) - shoulder;
			axis.Normalize();
			Vector3 elbow = getJointPosition(nodes[limb][1]) - shoulder;
			elbow -= axis * elbow.Dot(axis);
			pole -= axis * pole.Dot(axis);
			if (elbow.LengthSquared() > 0.0f && pole.LengthSquared() > 0.0f)
			{
				const float angle = std::atan2(elbow.Cross(pole).Dot(axis), elbow.Dot(pole));
				rotateJoint(nodes[limb][0], Matrix::CreateFromAxisAngle(axis, angle * placed.m_Weight));
			}
			orientHand(limbs[limb][2], Vector3::TransformNormal(placed.m_Along, toModel), Vector3::TransformNormal(placed.m_Thumb, toModel), placed.m_Curl, placed.m_Weight);
		}
	}
}

bool AnimatedModelComponent::getBoneTransform(const String& name, Matrix& transform)
{
	const int index = m_AnimatedModelResourceFile->getNodeIndex(name);
	if (index < 0)
	{
		return false;
	}
	// Nothing has been posed yet if the clip never played
	if (m_NodeTransforms.size() <= (size_t)index && findAnimation(m_CurrentAnimationName))
	{
		updatePose();
	}
	if (m_NodeTransforms.size() <= (size_t)index)
	{
		return false;
	}
	transform = m_NodeTransforms[index];
	return true;
}

void AnimatedModelComponent::setPlaying(bool enabled)
{
	m_IsPlaying = enabled;
}

void AnimatedModelComponent::play()
{
	setPlaying(true);
}

void AnimatedModelComponent::stop()
{
	setPlaying(false);
}

void AnimatedModelComponent::setAnimation(const String& name)
{
	if (warnIfMissing(name))
	{
		return;
	}
	swapAnimation(name);
	m_CurrentTimePosition = 0.0f;
	m_IsInertiaPending = false;
	m_InertiaDuration = 0.0f;
}

void AnimatedModelComponent::swapAnimation(const String& name)
{
	if (warnIfMissing(name))
	{
		return;
	}
	m_CurrentAnimationName = name;
	m_Layers.clear();
	m_IsPlayingOnce = false;
}

void AnimatedModelComponent::beginTransition(float transitionTime)
{
	// Nothing on screen yet: there is nothing to fade from
	if (m_Pose.empty() || transitionTime <= 0.0f)
	{
		return;
	}
	m_IsInertiaPending = true;
	m_InertiaDuration = transitionTime;
}

void AnimatedModelComponent::transition(const String& name, float transitionTime)
{
	// Scripts may call this every frame, which must not hold the animation at its first frame
	if ((m_Layers.empty() && name == m_CurrentAnimationName && !hasEnded()) || warnIfMissing(name))
	{
		return;
	}
	swapTransition(name, transitionTime);
	m_CurrentTimePosition = 0.0f;
}

void AnimatedModelComponent::swapTransition(const String& name, float transitionTime)
{
	if (warnIfMissing(name))
	{
		return;
	}
	beginTransition(transitionTime);
	swapAnimation(name);
}

void AnimatedModelComponent::playOnce(const String& name, float transitionTime)
{
	if (warnIfMissing(name))
	{
		return;
	}
	swapTransition(name, transitionTime);
	m_CurrentTimePosition = 0.0f;
	m_IsPlayingOnce = true;
	m_IsPlaying = true;
}

void AnimatedModelComponent::blend(const Vector<String>& names, const Vector<float>& weights, float transitionTime, float cadence)
{
	if (names.empty() || names.size() != weights.size())
	{
		return;
	}
	for (const String& name : names)
	{
		if (warnIfMissing(name))
		{
			return;
		}
	}

	m_Cadence = cadence;
	const bool isSame = m_Layers.size() == names.size()
	    && std::equal(names.begin(), names.end(), m_Layers.begin(), [](const String& name, const Layer& layer) { return name == layer.m_Name; });
	if (!isSame)
	{
		beginTransition(transitionTime);
		const int joints = m_AnimatedModelResourceFile->getSkeleton()->num_joints();
		m_Layers.clear();
		for (size_t i = 0; i < names.size(); i++)
		{
			Layer layer;
			layer.m_Name = names[i];
			layer.m_Weight = weights[i];
			layer.m_Context = std::make_shared<ozz::animation::SamplingJob::Context>(joints);
			m_Layers.push_back(layer);
		}
		m_IsPlayingOnce = false;
	}

	size_t heaviest = 0;
	for (size_t i = 0; i < names.size(); i++)
	{
		m_Layers[i].m_TargetWeight = weights[i];
		if (weights[i] > weights[heaviest])
		{
			heaviest = i;
		}
	}
	m_CurrentAnimationName = names[heaviest];
}

float AnimatedModelComponent::getStartTime()
{
	const AnimationClip* animation = findAnimation(m_CurrentAnimationName);
	return animation ? animation->getStartTime() : 0.0f;
}

float AnimatedModelComponent::getEndTime()
{
	return getAnimationDuration(m_CurrentAnimationName);
}

float AnimatedModelComponent::getAnimationDuration(const String& name)
{
	const AnimationClip* animation = findAnimation(name);
	return animation ? animation->getEndTime() : 0.0f;
}

bool AnimatedModelComponent::hasEnded()
{
	bool isOneShot = m_IsPlayingOnce || m_AnimationMode == AnimationMode::None;
	return isOneShot && m_Layers.empty() && findAnimation(m_CurrentAnimationName) && m_CurrentTimePosition >= getEndTime();
}

void AnimatedModelComponent::assignBoundingBox()
{
	if (m_AnimatedModelResourceFile)
	{
		BoundingBox bigBox;
		bool first = true;
		for (auto& [material, meshes] : m_AnimatedModelResourceFile->getMeshes())
		{
			for (auto& mesh : meshes)
			{
				if (first)
				{
					bigBox = mesh.m_BoundingBox;
					first = false;
				}
				else
				{
					BoundingBox::CreateMerged(bigBox, bigBox, mesh.m_BoundingBox);
				}
			}
		}
		getTransformComponent()->setBounds(bigBox);
	}
}

void AnimatedModelComponent::assignOverrides(Ref<AnimatedModelResourceFile> file, const HashMap<String, String>& materialOverrides)
{
	m_AnimatedModelResourceFile = file;
	m_AnkleHeight = -1.0f;
	m_Layers.clear();
	m_Pose.clear();
	m_IsInertiaPending = false;
	m_InertiaDuration = 0.0f;
	resetFeet();

	if (!file)
	{
		return;
	}

	m_MaterialOverrides.clear();
	for (auto& [material, meshes] : m_AnimatedModelResourceFile->getMeshes())
	{
		setMaterialOverride(material.get(), material);
	}
	for (auto& [oldMaterial, newMaterial] : materialOverrides)
	{
		setMaterialOverride(
		    ResourceLoader::CreateNewAnimatedBasicMaterialResourceFile(oldMaterial).get(),
		    ResourceLoader::CreateNewAnimatedBasicMaterialResourceFile(newMaterial));
	}
}

void AnimatedModelComponent::setAnimatedResourceFile(Ref<AnimatedModelResourceFile> resFile, const HashMap<String, String>& materialOverrides)
{
	if (!resFile)
	{
		WARN("Tried to set a null animated model resource file.");
		return;
	}
	if (resFile->getAnimationNames().size() == 0)
	{
		WARN("No animations found in animation resource file");
		return;
	}
	assignOverrides(resFile, materialOverrides);
	assignBoundingBox();
	m_Context = std::make_shared<ozz::animation::SamplingJob::Context>(resFile->getSkeleton()->num_joints());
	m_FinalTransforms.resize(m_AnimatedModelResourceFile->getBoneCount());
	m_CurrentAnimationName = m_AnimatedModelResourceFile->getAnimationNames().front();
	m_IsPlayingOnce = false;
	m_NodeTransforms.clear();
}

JSON::json AnimatedModelComponent::getJSON() const
{
	JSON::json j = RenderableComponent::getJSON();

	j["resFile"] = m_AnimatedModelResourceFile->getPath().string();
	j["isPlayOnStart"] = m_IsPlaying;
	j["currentAnimationName"] = m_CurrentAnimationName;
	j["animationMode"] = (int)m_AnimationMode;
	j["transitionTime"] = m_TransitionTime;
	j["speedMultiplier"] = m_SpeedMultiplier;
	j["rootExclusion"] = m_RootExclusion;
	j["extraAnimations"] = m_ExtraAnimations;

	return j;
}

void AnimatedModelComponent::draw()
{
	ImGui::Checkbox("Visible", &m_IsVisible);
	ImGui::Checkbox("Play on Start", &m_IsPlayOnStart);

	String filePath = m_AnimatedModelResourceFile->getPath().generic_string();

	ImGui::BeginGroup();
	ImGui::Text("%s", filePath.c_str());
	ImGui::SameLine();
	if (ImGui::Button("Model"))
	{
		EventManager::GetSingleton()->call(EditorEvents::EditorOpenFile, VariantVector { m_AnimatedModelResourceFile->getPath().generic_string(), (int)m_AnimatedModelResourceFile->getType() });
	}
	ImGui::SameLine();
	if (ImGui::Button(ICON_ROOTEX_FOLDER_OPEN "##Animated Model File"))
	{
		if (Optional<String> result = OS::SelectFile(SupportedFiles.at(ResourceFile::Type::AnimatedModel), "game/assets/"))
		{
			setAnimatedResourceFile(ResourceLoader::CreateAnimatedModelResourceFile(*result), {});
		}
	}
	ImGui::EndGroup();
	if (ImGui::BeginDragDropTarget())
	{
		if (const ImGuiPayload* payload = ImGui::AcceptDragDropPayload("ANIMATED_MODEL_PAYLOAD"))
		{
			const char* path = (const char*)payload->Data;
			setAnimatedResourceFile(ResourceLoader::CreateAnimatedModelResourceFile(path), {});
		}
	}

	if (ImGui::Button("Start"))
	{
		play();
	}
	ImGui::SameLine();
	ImGui::SliderFloat("", &m_CurrentTimePosition, 0.0f, getEndTime());
	ImGui::SameLine();
	if (ImGui::Button("Stop"))
	{
		stop();
	}

	ImGui::DragFloat("Speed Multiplier", &m_SpeedMultiplier, 0.01f, 0.0f, 10.0f);

	if (ImGui::BeginCombo("Animation Name", m_CurrentAnimationName.c_str()))
	{
		for (auto& animationName : getAnimationNames())
		{
			if (ImGui::Selectable(animationName.c_str()))
			{
				setAnimation(animationName);
			}
		}
		ImGui::EndCombo();
	}

	ImGui::Combo("Animation Mode", (int*)&m_AnimationMode, "None\0Looping\0Alternating\0");
	ImGui::Combo("Root Exclusion", (int*)&m_RootExclusion, "None\0Translation\0All\0");

	RenderableComponent::draw();
}
