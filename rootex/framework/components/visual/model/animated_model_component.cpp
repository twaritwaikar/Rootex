#include "animated_model_component.h"

#include "core/resource_loader.h"
#include "framework/entity.h"
#include "renderer/render_pass.h"
#include "framework/systems/render_system.h"
#include "scene_loader.h"

DEFINE_COMPONENT(AnimatedModelComponent);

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

	if (isTransitioning() && !m_FromAnimationName.empty())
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

	updatePose();
}

void AnimatedModelComponent::updatePose()
{
	m_AnimatedModelResourceFile->getPose(m_Pose, *findAnimation(m_CurrentAnimationName), m_CurrentTimePosition);

	const SkeletalAnimation* from = isTransitioning() && !m_FromAnimationName.empty() ? findAnimation(m_FromAnimationName) : nullptr;
	if (from)
	{
		m_AnimatedModelResourceFile->getPose(m_FromPose, *from, m_FromTimePosition);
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

	m_AnimatedModelResourceFile->getFinalTransforms(m_FinalTransforms, m_Pose, m_RootExclusion, &m_NodeTransforms);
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
