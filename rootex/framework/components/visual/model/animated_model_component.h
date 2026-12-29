#pragma once

#include "framework/component.h"
#include "model_component.h"
#include "core/resource_file.h"
#include "core/resource_files/animated_model_resource_file.h"
#include "renderable_component.h"
#include "components/space/transform_component.h"
#include "systems/animation_system.h"

///  Component for skeletal animation models.
class AnimatedModelComponent : public RenderableComponent
{
	COMPONENT(AnimatedModelComponent, Category::Model);

public:
	enum class AnimationMode : int
	{
		None = 0,
		Looping = 1,
		Alternating = 2
	};

protected:
	float m_TimeDirection = 1.0f;
	float m_TransitionTime = 1.0f;
	float m_RemainingTransitionTime = 0.0f;
	bool m_IsPlayingOnce = false;

	/// Pose on screen, and the pose a running cross-fade started from
	Vector<BonePose> m_Pose;
	Vector<BonePose> m_FromPose;
	/// Model space transforms of the skeleton's nodes in the pose on screen
	Vector<Matrix> m_NodeTransforms;
	/// The clip being faded out keeps playing. Empty if the fade is from the still pose in m_FromPose
	String m_FromAnimationName;
	float m_FromTimePosition = 0.0f;
	float m_FromSpeed = 1.0f;
	bool m_IsFromLooping = false;

public:

protected:


	/// Animation name to the file it is loaded from
	HashMap<String, String> m_ExtraAnimations;
	String m_LastMissingName;

	Ref<AnimatedModelResourceFile> m_AnimatedModelResourceFile;
	String m_CurrentAnimationName;
	float m_CurrentTimePosition;
	float m_SpeedMultiplier;
	RootExclusion m_RootExclusion;
	bool m_IsPlaying;
	bool m_IsPlayOnStart;
	AnimationMode m_AnimationMode;
	Vector<Matrix> m_FinalTransforms;

	const SkeletalAnimation* findAnimation(const String& name);
	bool warnIfMissing(const String& name);
	void updatePose();

public:
	AnimatedModelComponent(Entity& owner, const JSON::json& data);
	~AnimatedModelComponent() = default;

	bool preRender(float deltaMilliseconds) override;
	void render(float viewDistance) override;
	void renderDepth(float viewDistance) override;

	String getCurrentAnimationName() const { return m_CurrentAnimationName; }
	float getCurrentTime() const { return m_CurrentTimePosition; }

	bool checkCurrentAnimationExists();
	Vector<String> getAnimationNames();

	void update(float deltaMilliseconds);

	void setPlaying(bool enabled);
	void play();
	void stop();

	void setAnimation(const String& name);
	void swapAnimation(const String& name);
	void transition(const String& name, float transitionTime);
	void swapTransition(const String& name, float transitionTime);
	/// Plays `name` from the start without looping, cross-fading over `transitionTime` seconds
	void playOnce(const String& name, float transitionTime);
	/// transition() which starts the new clip as far through its cycle as the old one was, for gaits
	void transitionSynced(const String& name, float transitionTime);

	/// Model space transform of a skeleton node (without the "mixamorig:" prefix) in the current pose
	bool getBoneTransform(const String& name, Matrix& transform);


	void setSpeedMultiplier(float speedMul) { m_SpeedMultiplier = speedMul; }

	float getStartTime();
	float getEndTime();
	/// In seconds at normal speed. 0 if there is no such animation
	float getAnimationDuration(const String& name);

	bool isPlaying() const { return m_IsPlaying; }
	bool hasEnded();
	bool isTransitioning() const { return m_RemainingTransitionTime > 0.0f; }

	void assignBoundingBox();
	void assignOverrides(Ref<AnimatedModelResourceFile> file, const HashMap<String, String>& materialOverrides);

	void setAnimatedResourceFile(Ref<AnimatedModelResourceFile> file, const HashMap<String, String>& materialOverrides);
	Ref<AnimatedModelResourceFile> getAnimatedResourceFile() const { return m_AnimatedModelResourceFile; }

	bool setupData() override;
	JSON::json getJSON() const override;
	void draw() override;
};

DECLARE_COMPONENT(AnimatedModelComponent);
