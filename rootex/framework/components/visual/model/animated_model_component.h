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

	/// Set while a synced cross-fade keeps both clips at the same point of their cycle
	bool m_IsFromSynced = false;

	/// Procedural adjustments made on top of the clips, see applyProcedural()
	struct FootPlant
	{
		Vector3 m_Lock;
		float m_Weight = 0.0f;
		bool m_IsLocked = false;
	};
	static bool s_IsIKEnabled;
	Vector<BonePose> m_ProceduralPose;
	bool m_IsFootIK = false;
	float m_FloorHeight = 0.0f;
	/// Height of the ankles above the model's origin in the bind pose, in world units
	float m_AnkleHeight = -1.0f;
	FootPlant m_Feet[2];
	float m_PelvisDrop = 0.0f;
	bool m_HasLookTarget = false;
	Vector3 m_LookTarget;
	float m_LookYaw = 0.0f;
	float m_LookPitch = 0.0f;
	Vector3 m_ReachTarget;
	float m_ReachStopShort = 0.0f;
	float m_ReachTime = 0.0f;
	float m_ReachLead = 0.0f;
	float m_ReachRelease = 0.0f;

	const SkeletalAnimation* findAnimation(const String& name);
	bool warnIfMissing(const String& name);
	void updatePose(float elapsedSeconds = 0.0f);
	/// Keeps a looping clip which travels over the model's origin: its owner does the moving
	void removeRootMotion(Vector<BonePose>& pose, const SkeletalAnimation& clip, float time) const;

	Matrix getNodeWorld(int node, const Matrix& world) const;
	/// Turns a node of the procedural pose by a world space rotation about its joint
	void rotateNode(int node, const Matrix& rotation, const Matrix& world);
	/// Bends and swings the chain so that `end` reaches `target`. `end` keeps its orientation.
	void solveTwoBone(int upper, int middle, int end, const Vector3& target, const Matrix& world);
	void applyFootIK(const Matrix& world, float elapsedSeconds);
	void applyLookAt(const Matrix& world, float elapsedSeconds);
	void applyReach(const Matrix& world);
	void applyProcedural(float elapsedSeconds);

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

	/// Switches foot planting, look-at and reaching for all models. RTX_NO_IK turns them off as well.
	static void SetIKEnabled(bool enabled) { s_IsIKEnabled = enabled; }
	static bool IsIKEnabled();

	/// Keeps planted feet still on a flat floor at `floorHeight`, lowering the hips if a leg can't reach
	void setFootIK(bool enabled, float floorHeight);
	/// Turns the spine and head towards a world space point, within what a neck can do
	void setLookTarget(const Vector3& target);
	void clearLookTarget() { m_HasLookTarget = false; }
	/// Pulls the right hand towards `target`, stopping `stopShort` metres before it to leave room for a weapon.
	/// The pull peaks after `lead` seconds and is gone `release` seconds later.
	void reachFor(const Vector3& target, float stopShort, float lead, float release);
	/// Whether the pose changes even when the clip has stopped advancing
	bool isProcedural() const;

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
