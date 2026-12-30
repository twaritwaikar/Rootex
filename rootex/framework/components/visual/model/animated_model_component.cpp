#include "animated_model_component.h"

#include "core/resource_loader.h"
#include "framework/entity.h"
#include "renderer/render_pass.h"
#include "framework/systems/render_system.h"
#include "scene_loader.h"

DEFINE_COMPONENT(AnimatedModelComponent);

bool AnimatedModelComponent::s_IsIKEnabled = true;

static float SmoothStep(float x)
{
	x = std::clamp(x, 0.0f, 1.0f);
	return x * x * (3.0f - 2.0f * x);
}

/// Rotation which takes the direction of `from` to that of `to`
static Matrix RotationBetween(Vector3 from, Vector3 to)
{
	from.Normalize();
	to.Normalize();
	Vector3 axis = from.Cross(to);
	const float sine = axis.Length();
	if (sine < 1e-5f)
	{
		return Matrix::Identity;
	}
	axis /= sine;
	return Matrix::CreateFromAxisAngle(axis, std::atan2(sine, from.Dot(to)));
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

const SkeletalAnimation* AnimatedModelComponent::findAnimation(const String& name)
{
	auto extra = m_ExtraAnimations.find(name);
	if (extra != m_ExtraAnimations.end())
	{
		if (const SkeletalAnimation* clip = m_AnimatedModelResourceFile->getClip(extra->second))
		{
			return clip;
		}
	}

	HashMap<String, SkeletalAnimation>& animations = m_AnimatedModelResourceFile->getAnimations();
	auto embedded = animations.find(name);
	return embedded != animations.end() ? &embedded->second : nullptr;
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
	const HashMap<String, SkeletalAnimation>& animations = m_AnimatedModelResourceFile->getAnimations();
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

	switch (m_IsPlayingOnce ? AnimationMode::None : m_AnimationMode)
	{
	case AnimationMode::None:
		break;
	case AnimationMode::Looping:
		if (m_CurrentTimePosition > getEndTime())
		{
			m_CurrentTimePosition = 0.0f;
		}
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
	m_RemainingTransitionTime = std::max(m_RemainingTransitionTime - elapsedSeconds, 0.0f);
	m_ReachTime += elapsedSeconds;

	if (isTransitioning() && !m_FromAnimationName.empty() && m_IsFromSynced && getEndTime() > 0.0f)
	{
		const float phase = m_CurrentTimePosition / getEndTime();
		m_FromTimePosition = (phase - std::floor(phase)) * getAnimationDuration(m_FromAnimationName);
	}
	else if (isTransitioning() && !m_FromAnimationName.empty())
	{
		m_FromTimePosition += deltaMilliseconds * m_FromSpeed * MS_TO_S;
		const float fromEnd = getAnimationDuration(m_FromAnimationName);
		if (m_IsFromLooping && fromEnd > 0.0f)
		{
			m_FromTimePosition = std::fmod(m_FromTimePosition, fromEnd);
			if (m_FromTimePosition < 0.0f)
			{
				m_FromTimePosition += fromEnd;
			}
		}
		else
		{
			m_FromTimePosition = std::clamp(m_FromTimePosition, 0.0f, fromEnd);
		}
	}

	updatePose(elapsedSeconds);
}

void AnimatedModelComponent::removeRootMotion(Vector<BonePose>& pose, const SkeletalAnimation& clip, float time) const
{
	const int hips = m_AnimatedModelResourceFile->getNodeIndex("Hips");
	const float duration = clip.getEndTime();
	if (hips < 0 || hips >= (int)pose.size() || duration <= 0.0f)
	{
		return;
	}
	BonePose first = pose[hips];
	BonePose last = pose[hips];
	clip.sample("Hips", 0.0f, first);
	clip.sample("Hips", duration, last);

	// Model space transform of the hips' parent, to tell which way is up
	Matrix parent = Matrix::Identity;
	for (int node = m_AnimatedModelResourceFile->getParentIndex(hips); node >= 0; node = m_AnimatedModelResourceFile->getParentIndex(node))
	{
		parent = parent * Matrix(DirectX::XMMatrixAffineTransformation(pose[node].m_Scaling, Vector4::Zero, pose[node].m_Rotation, pose[node].m_Translation));
	}
	// Only the steady travel over a cycle is taken out, so that the sway and bounce stay
	Vector3 travel = Vector3::TransformNormal(last.m_Translation - first.m_Translation, parent);
	travel.y = 0.0f;
	pose[hips].m_Translation -= Vector3::TransformNormal(travel, parent.Invert()) * std::clamp(time / duration, 0.0f, 1.0f);
}

void AnimatedModelComponent::updatePose(float elapsedSeconds)
{
	const SkeletalAnimation& current = *findAnimation(m_CurrentAnimationName);
	m_AnimatedModelResourceFile->getPose(m_Pose, current, m_CurrentTimePosition);
	if (m_AnimationMode == AnimationMode::Looping && !m_IsPlayingOnce)
	{
		removeRootMotion(m_Pose, current, m_CurrentTimePosition);
	}

	const SkeletalAnimation* from = isTransitioning() && !m_FromAnimationName.empty() ? findAnimation(m_FromAnimationName) : nullptr;
	if (from)
	{
		m_AnimatedModelResourceFile->getPose(m_FromPose, *from, m_FromTimePosition);
		if (m_IsFromLooping)
		{
			removeRootMotion(m_FromPose, *from, m_FromTimePosition);
		}
	}

	if (isTransitioning() && m_FromPose.size() == m_Pose.size())
	{
		float weight = 1.0f - m_RemainingTransitionTime / m_TransitionTime;
		weight = weight * weight * (3.0f - 2.0f * weight);
		for (size_t i = 0; i < m_Pose.size(); i++)
		{
			m_Pose[i].m_Scaling = Vector3::Lerp(m_FromPose[i].m_Scaling, m_Pose[i].m_Scaling, weight);
			m_Pose[i].m_Rotation = Quaternion::Slerp(m_FromPose[i].m_Rotation, m_Pose[i].m_Rotation, weight);
			m_Pose[i].m_Translation = Vector3::Lerp(m_FromPose[i].m_Translation, m_Pose[i].m_Translation, weight);
		}
	}

	// Adjusted on a copy, so that a fade which starts from this pose doesn't adjust it twice
	m_ProceduralPose = m_Pose;
	applyProcedural(elapsedSeconds);
	m_AnimatedModelResourceFile->copyPoseToDuplicates(m_ProceduralPose);

	m_AnimatedModelResourceFile->getFinalTransforms(m_FinalTransforms, m_ProceduralPose, m_RootExclusion, &m_NodeTransforms);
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
	return IsIKEnabled() && (m_IsFootIK || isLooking || isReaching);
}

Matrix AnimatedModelComponent::getNodeWorld(int node, const Matrix& world) const
{
	Matrix transform = Matrix::Identity;
	for (; node >= 0; node = m_AnimatedModelResourceFile->getParentIndex(node))
	{
		const BonePose& pose = m_ProceduralPose[node];
		transform = transform * Matrix(DirectX::XMMatrixAffineTransformation(pose.m_Scaling, Vector4::Zero, pose.m_Rotation, pose.m_Translation));
	}
	return transform * world;
}

/// The rotation and possible mirroring of a transform, without its scale and translation
static Matrix OrientationOf(const Matrix& transform)
{
	Vector3 x(transform._11, transform._12, transform._13);
	Vector3 y(transform._21, transform._22, transform._23);
	Vector3 z(transform._31, transform._32, transform._33);
	x.Normalize();
	y.Normalize();
	z.Normalize();
	return Matrix(x, y, z);
}

void AnimatedModelComponent::rotateNode(int node, const Matrix& rotation, const Matrix& world)
{
	const int parent = m_AnimatedModelResourceFile->getParentIndex(node);
	const Matrix parentOrientation = OrientationOf(parent >= 0 ? getNodeWorld(parent, world) : world);
	const Matrix local = Matrix::CreateFromQuaternion(m_ProceduralPose[node].m_Rotation)
	    * parentOrientation * rotation * parentOrientation.Transpose();
	m_ProceduralPose[node].m_Rotation = Quaternion::CreateFromRotationMatrix(local);
}

void AnimatedModelComponent::solveTwoBone(int upper, int middle, int end, const Vector3& target, const Matrix& world)
{
	const Vector3 root = getNodeWorld(upper, world).Translation();
	const Vector3 joint = getNodeWorld(middle, world).Translation();
	const Vector3 tip = getNodeWorld(end, world).Translation();
	Vector3 first = joint - root;
	Vector3 second = tip - joint;
	const float a = first.Length();
	const float b = second.Length();
	if (a < 1e-4f || b < 1e-4f)
	{
		return;
	}
	// A straight chain has no bend plane, so it is left alone
	Vector3 axis = first.Cross(second);
	if (axis.Length() < 1e-5f * a * b)
	{
		return;
	}
	axis.Normalize();

	const float distance = std::clamp(Vector3::Distance(root, target), std::abs(a - b) + 0.001f, (a + b) * 0.999f);
	const float bend = std::acos(std::clamp(first.Dot(second) / (a * b), -1.0f, 1.0f));
	const float newBend = std::acos(std::clamp((distance * distance - a * a - b * b) / (2.0f * a * b), -1.0f, 1.0f));
	const Matrix bendRotation = Matrix::CreateFromAxisAngle(axis, newBend - bend);
	rotateNode(middle, bendRotation, world);

	const Matrix swing = RotationBetween(getNodeWorld(end, world).Translation() - root, target - root);
	rotateNode(upper, swing, world);

	rotateNode(end, (bendRotation * swing).Transpose(), world);
}

void AnimatedModelComponent::applyFootIK(const Matrix& world, float elapsedSeconds)
{
	static const char* legs[2][3] = { { "LeftUpLeg", "LeftLeg", "LeftFoot" }, { "RightUpLeg", "RightLeg", "RightFoot" } };
	/// Metres: how far above its standing height an ankle plants and lets go, and how far a plant may be held
	const float plantHeight = 0.06f;
	const float liftHeight = 0.1f;
	const float maxDrift = 0.3f;
	const float maxDrop = 0.2f;

	const int hips = m_AnimatedModelResourceFile->getNodeIndex("Hips");
	int nodes[2][3];
	for (int leg = 0; leg < 2; leg++)
	{
		for (int i = 0; i < 3; i++)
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
		Vector<BonePose> posed = m_ProceduralPose;
		m_AnimatedModelResourceFile->getPose(m_ProceduralPose, SkeletalAnimation(), 0.0f);
		m_AnkleHeight = std::max(getNodeWorld(nodes[0][2], world).Translation().y - world.Translation().y, 0.0f);
		m_ProceduralPose = posed;
	}

	Vector3 targets[2];
	float drop = 0.0f;
	for (int leg = 0; leg < 2; leg++)
	{
		const Vector3 ankle = getNodeWorld(nodes[leg][2], world).Translation();
		const float height = ankle.y - m_FloorHeight - m_AnkleHeight;
		FootPlant& foot = m_Feet[leg];

		const float drift = Vector2(ankle.x - foot.m_Lock.x, ankle.z - foot.m_Lock.z).Length();
		if (foot.m_Weight > 0.0f && drift > 1.0f)
		{
			// Teleported
			foot = FootPlant();
		}
		if (foot.m_IsLocked && (height > liftHeight || drift > maxDrift))
		{
			foot.m_IsLocked = false;
		}
		else if (!foot.m_IsLocked && foot.m_Weight <= 0.0f && height < plantHeight)
		{
			foot.m_IsLocked = true;
			foot.m_Lock = ankle;
		}
		foot.m_Weight = std::clamp(foot.m_Weight + (foot.m_IsLocked ? elapsedSeconds / 0.06f : -elapsedSeconds / 0.14f), 0.0f, 1.0f);

		Vector3 held(foot.m_Lock.x - ankle.x, 0.0f, foot.m_Lock.z - ankle.z);
		if (held.Length() > maxDrift)
		{
			held *= maxDrift / held.Length();
		}
		targets[leg] = ankle + held * SmoothStep(foot.m_Weight);
		// Never through the floor
		targets[leg].y = std::max(ankle.y, m_FloorHeight + m_AnkleHeight);

		const Vector3 hip = getNodeWorld(nodes[leg][0], world).Translation();
		const Vector3 knee = getNodeWorld(nodes[leg][1], world).Translation();
		const float length = (Vector3::Distance(hip, knee) + Vector3::Distance(knee, ankle)) * 0.999f;
		const float flat = Vector2(targets[leg].x - hip.x, targets[leg].z - hip.z).Length();
		if (foot.m_Weight > 0.0f && flat < length)
		{
			drop = std::max(drop, hip.y - targets[leg].y - std::sqrt(length * length - flat * flat));
		}
	}

	m_PelvisDrop += (std::clamp(drop, 0.0f, maxDrop) - m_PelvisDrop) * (1.0f - std::exp(-15.0f * elapsedSeconds));
	const int parent = m_AnimatedModelResourceFile->getParentIndex(hips);
	const Matrix parentWorld = parent >= 0 ? getNodeWorld(parent, world) : world;
	m_ProceduralPose[hips].m_Translation += Vector3::TransformNormal(Vector3(0.0f, -m_PelvisDrop, 0.0f), parentWorld.Invert());

	for (int leg = 0; leg < 2; leg++)
	{
		solveTwoBone(nodes[leg][0], nodes[leg][1], nodes[leg][2], targets[leg], world);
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

	// Characters face -Z
	Vector3 forward = Vector3::TransformNormal(Vector3(0.0f, 0.0f, -1.0f), world);
	forward.y = 0.0f;
	forward.Normalize();

	float yaw = 0.0f;
	float pitch = 0.0f;
	if (m_HasLookTarget)
	{
		const Vector3 direction = m_LookTarget - getNodeWorld(head, world).Translation();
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

	Vector3 side = forward.Cross(Vector3::UnitY);
	side.Normalize();
	for (auto& [name, share] : chain)
	{
		const int node = m_AnimatedModelResourceFile->getNodeIndex(name);
		if (node >= 0)
		{
			rotateNode(node, Matrix::CreateFromAxisAngle(side, m_LookPitch * share) * Matrix::CreateFromAxisAngle(Vector3::UnitY, m_LookYaw * share), world);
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
	Vector3 away = m_ReachTarget - getNodeWorld(shoulder, world).Translation();
	away.Normalize();
	const Vector3 current = getNodeWorld(hand, world).Translation();
	Vector3 offset = m_ReachTarget - away * m_ReachStopShort - current;
	// Only a correction: the swing of the clip must stay recognisable
	const float maxOffset = 0.45f;
	if (offset.Length() > maxOffset)
	{
		offset *= maxOffset / offset.Length();
	}
	solveTwoBone(shoulder, elbow, hand, current + offset * weight, world);
}

void AnimatedModelComponent::applyProcedural(float elapsedSeconds)
{
	if (!isProcedural() || m_RootExclusion != RootExclusion::None || m_ProceduralPose.empty())
	{
		m_Feet[0] = FootPlant();
		m_Feet[1] = FootPlant();
		m_PelvisDrop = 0.0f;
		return;
	}
	const Matrix world = getTransformComponent()->getAbsoluteTransform();
	applyLookAt(world, elapsedSeconds);
	if (m_IsFootIK)
	{
		applyFootIK(world, elapsedSeconds);
	}
	else
	{
		m_Feet[0] = FootPlant();
		m_Feet[1] = FootPlant();
		m_PelvisDrop = 0.0f;
	}
	applyReach(world);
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
	m_RemainingTransitionTime = 0.0f;
	m_FromAnimationName.clear();
	m_IsFromSynced = false;
}

void AnimatedModelComponent::swapAnimation(const String& name)
{
	if (warnIfMissing(name))
	{
		return;
	}
	m_CurrentAnimationName = name;
	m_IsPlayingOnce = false;
}

void AnimatedModelComponent::transition(const String& name, float transitionTime)
{
	// Scripts may call this every frame, which must not hold the animation at its first frame
	if ((name == m_CurrentAnimationName && !hasEnded()) || warnIfMissing(name))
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
	// A finished fade leaves one clip on screen, which can keep playing while it fades out.
	// Interrupting a fade starts from the still pose instead, so that nothing pops.
	if (!isTransitioning() && findAnimation(m_CurrentAnimationName))
	{
		m_FromAnimationName = m_CurrentAnimationName;
		m_FromTimePosition = m_CurrentTimePosition;
		m_FromSpeed = m_IsPlaying ? m_SpeedMultiplier : 0.0f;
		m_IsFromLooping = !m_IsPlayingOnce && m_AnimationMode == AnimationMode::Looping;
	}
	else
	{
		m_FromAnimationName.clear();
	}
	swapAnimation(name);
	m_IsFromSynced = false;
	m_FromPose = m_Pose;
	m_TransitionTime = transitionTime;
	m_RemainingTransitionTime = std::max(transitionTime, 0.0f);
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

void AnimatedModelComponent::transitionSynced(const String& name, float transitionTime)
{
	if (name == m_CurrentAnimationName || warnIfMissing(name))
	{
		return;
	}
	const float end = getEndTime();
	const float phase = end > 0.0f ? std::clamp(m_CurrentTimePosition / end, 0.0f, 1.0f) : 0.0f;
	swapTransition(name, transitionTime);
	m_CurrentTimePosition = phase * getEndTime();
	m_IsFromSynced = !m_FromAnimationName.empty() && m_IsFromLooping;
}

float AnimatedModelComponent::getStartTime()
{
	const SkeletalAnimation* animation = findAnimation(m_CurrentAnimationName);
	return animation ? animation->getStartTime() : 0.0f;
}

float AnimatedModelComponent::getEndTime()
{
	return getAnimationDuration(m_CurrentAnimationName);
}

float AnimatedModelComponent::getAnimationDuration(const String& name)
{
	const SkeletalAnimation* animation = findAnimation(name);
	return animation ? animation->getEndTime() : 0.0f;
}

bool AnimatedModelComponent::hasEnded()
{
	bool isOneShot = m_IsPlayingOnce || m_AnimationMode == AnimationMode::None;
	return isOneShot && findAnimation(m_CurrentAnimationName) && m_CurrentTimePosition >= getEndTime();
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
	m_FinalTransforms.resize(m_AnimatedModelResourceFile->getBoneCount());
	m_CurrentAnimationName = m_AnimatedModelResourceFile->getAnimationNames().front();
	m_IsPlayingOnce = false;
	m_RemainingTransitionTime = 0.0f;
	m_FromAnimationName.clear();
	m_Pose.clear();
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
