#pragma once

#include "framework/component.h"
#include "model_component.h"
#include "core/resource_file.h"
#include "core/resource_files/animated_model_resource_file.h"
#include "renderable_component.h"
#include "components/space/transform_component.h"
#include "systems/animation_system.h"

#include "ozz/animation/runtime/sampling_job.h"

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
	/// A looping clip in a blend, see blend()
	struct Layer
	{
		String m_Name;
		float m_Weight = 0.0f;
		float m_TargetWeight = 0.0f;
		Ref<ozz::animation::SamplingJob::Context> m_Context;
		Vector<ozz::math::SoaTransform> m_Pose;
	};

	/// Procedural adjustments made on top of the clips, see applyProcedural()
	struct FootPlant
	{
		/// Where the toe is held
		Vector3 m_Lock;
		/// From the animated foot to where it is shown, on the floor's plane
		Vector3 m_Offset;
		/// Share of the offset left after letting go
		float m_Weight = 0.0f;
		/// Share of a step on the spot which is done, or negative
		float m_Step = -1.0f;
		/// How far the toe of a swinging foot is kept off the floor, from 0 to 1
		float m_Clearance = 0.0f;
		/// Of the toe in the pose, last frame
		float m_Height = 0.0f;
		/// Turn of the hips since the foot was held, radians
		float m_Turned = 0.0f;
		bool m_IsLocked = false;
	};

	float m_TimeDirection = 1.0f;
	float m_TransitionTime = 1.0f;
	bool m_IsPlayingOnce = false;

	/// Clips playing together in step. Empty while a single clip plays
	Vector<Layer> m_Layers;
	/// Share of the cycle the blend is at, and cycles per second
	float m_Phase = 0.0f;
	float m_Cadence = 0.0f;
	Ref<ozz::animation::SamplingJob::Context> m_Context;

	/// Local transforms on screen, before the procedural adjustments
	Vector<ozz::math::SoaTransform> m_Pose;
	/// What a transition left between the pose on screen and the new clip, dying out (inertialization)
	Vector<Quaternion> m_OffsetRotations;
	Vector<Vector3> m_OffsetTranslations;
	float m_InertiaTime = 0.0f;
	float m_InertiaDuration = 0.0f;
	bool m_IsInertiaPending = false;

	/// Model space transforms of the skeleton's nodes in the pose on screen
	Vector<Matrix> m_NodeTransforms;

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

	static bool s_IsIKEnabled;
	Vector<ozz::math::SoaTransform> m_ProceduralPose;
	Vector<ozz::math::Float4x4> m_Models;
	/// Turn of the legs under the torso, and where it is heading, see setOrientationWarp()
	float m_Warp = 0.0f;
	float m_TargetWarp = 0.0f;
	/// Lengthens the steps of the legs, see setStrideScale()
	float m_StrideScale = 1.0f;
	float m_TargetStrideScale = 1.0f;
	/// Whether the clips say each foot is down, and how often a foot has come down
	bool m_IsDown[2] = { false, false };
	int m_StepCount = 0;
	bool m_IsFootIK = false;
	float m_FloorHeight = 0.0f;
	/// Heights of the ankles and toes above the model's origin in the rest pose, in world units
	float m_AnkleHeight = -1.0f;
	float m_ToeHeight = 0.0f;
	FootPlant m_Feet[2];
	Vector3 m_LastOrigin;
	/// Which way the hips faced last frame
	float m_HipYaw = 0.0f;
	/// Which way the model faced last frame
	float m_Facing = 0.0f;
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

	/// A hand or foot placed by a script, see setPoseLimb()
	struct PoseLimb
	{
		Vector3 m_Target;
		/// The way the elbow or knee bends
		Vector3 m_Pole;
		/// Where the fingers point and where the thumb points; zero keeps the hand as the clip has it
		Vector3 m_Along;
		Vector3 m_Thumb;
		/// Radians the fingers are bent
		float m_Curl = 0.0f;
		float m_Weight = 0.0f;
	};

	/// Choreography laid over the clips by a script
	Vector3 m_PoseShift;
	HashMap<String, Vector3> m_PoseTurns;
	HashMap<String, PoseLimb> m_PoseLimbs;

	void applyPose(const Matrix& world);
	void orientHand(const String& hand, const Vector3& along, const Vector3& thumb, float curl, float weight);

	const AnimationClip* findAnimation(const String& name);
	bool warnIfMissing(const String& name);
	/// Cross-fades from the pose on screen into whatever plays next
	void beginTransition(float transitionTime);
	/// Local transforms of `clip` at `ratio` of its length. Looping clips which travel stay over the model's origin: their owner does the moving
	void sampleClip(const AnimationClip& clip, float ratio, bool isLooping, ozz::animation::SamplingJob::Context& context, Vector<ozz::math::SoaTransform>& pose) const;
	void samplePlaying(Vector<ozz::math::SoaTransform>& pose);
	void inertialize(Vector<ozz::math::SoaTransform>& pose);
	void updatePose(float elapsedSeconds = 0.0f);

	/// Brings the model space transforms of `from` and its descendants up to date with the procedural pose
	void updateModels(int from = -1);
	Vector3 getJointPosition(int joint) const;
	/// Turns a joint of the procedural pose by a correction from one of ozz's IK jobs
	void correctJoint(int joint, const ozz::math::SimdQuaternion& correction);
	/// Bends and swings the chain so that `end` reaches `target`, in model space. `end` keeps its orientation.
	/// The joint bends towards where the clip has it, or towards `bendHint` if the chain is straight.
	void solveTwoBone(int upper, int middle, int end, const Vector3& target, const Vector3& bendHint, float weight);
	/// Turns a joint of the procedural pose about itself by a model space rotation
	void rotateJoint(int joint, const Matrix& rotation);
	void applyOrientationWarp(float elapsedSeconds);
	/// The clip whose feet lead: the one playing, or the heaviest of a blend, and how far into it
	const AnimationClip* getLeadingClip(float& ratio);
	/// Notes which feet the clips have on the ground
	void updateContacts();
	void applyFootIK(const Matrix& world, float elapsedSeconds);
	void applyLookAt(const Matrix& world, float elapsedSeconds);
	void applyReach(const Matrix& world);
	void applyProcedural(float elapsedSeconds);
	void resetFeet();

public:
	AnimatedModelComponent(Entity& owner, const JSON::json& data);
	~AnimatedModelComponent() = default;

	bool preRender(float deltaMilliseconds) override;
	void render(float viewDistance) override;
	void renderDepth(float viewDistance) override;

	/// The clip playing, or the one with the most weight in a blend
	String getCurrentAnimationName() const { return m_CurrentAnimationName; }
	float getCurrentTime() const { return m_CurrentTimePosition; }
	/// Seeks the clip playing, in seconds from its start
	void setCurrentTime(float seconds) { m_CurrentTimePosition = seconds; }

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
	/// Plays looping clips together by weight, all at the same point of their step, `cadence` cycles a second.
	/// Call every frame: the same clips ease towards new weights, other clips cross-fade in over `transitionTime`
	/// without losing the step.
	void blend(const Vector<String>& names, const Vector<float>& weights, float transitionTime, float cadence);

	/// Scales the steps along the way they go, keeping the cadence: the ground covered in a cycle is
	/// getStride() times this
	void setStrideScale(float scale) { m_TargetStrideScale = scale; }
	/// Metres the clip walks in one cycle, measured from its feet. 0 for a standing clip
	float getStride(const String& name);
	/// How often a foot has come down in a walking clip, to time footsteps by
	int getStepCount() const { return m_StepCount; }

	/// Turns the hips and legs `angle` radians anticlockwise and the spine back, so that the legs step
	/// along the travel while the torso keeps facing ahead. Eases there over a few frames.
	void setOrientationWarp(float angle) { m_TargetWarp = angle; }

	/// Switches foot planting, look-at and reaching for all models. RTX_NO_IK turns them off as well.
	static void SetIKEnabled(bool enabled) { s_IsIKEnabled = enabled; }
	static bool IsIKEnabled();

	/// Keeps planted feet still on a flat floor at `floorHeight`
	void setFootIK(bool enabled, float floorHeight);
	/// Turns the spine and head towards a world space point, within what a neck can do
	void setLookTarget(const Vector3& target);
	void clearLookTarget() { m_HasLookTarget = false; }
	/// Pulls the right hand towards `target`, stopping `stopShort` metres before it to leave room for a weapon.
	/// The pull peaks after `lead` seconds and is gone `release` seconds later.
	void reachFor(const Vector3& target, float stopShort, float lead, float release);
	/// Whether the pose changes even when the clip has stopped advancing
	bool isProcedural() const;

	/// Moves the hips by a world space offset; the feet stay where the clip has them
	void setPoseShift(const Vector3& shift) { m_PoseShift = shift; }
	/// Turns a joint on top of the clip: radians about the character's right, up and back axes
	void setPoseTurn(const String& bone, const Vector3& radians) { m_PoseTurns[bone] = radians; }
	/// Holds "LeftHand", "RightHand", "LeftFoot" or "RightFoot" at a world space point, the elbow or knee
	/// towards `pole`. A hand also turns its fingers along `along` and its thumb towards `thumb` (world
	/// directions, zero to leave them) and bends the fingers by `curl` radians a joint.
	void setPoseLimb(const String& end, const Vector3& target, const Vector3& pole, const Vector3& along, const Vector3& thumb, float curl, float weight);
	/// Drops all of the above
	void clearPose();

	/// Model space transform of a skeleton node (without the "mixamorig:" prefix) in the current pose
	bool getBoneTransform(const String& name, Matrix& transform);

	void setSpeedMultiplier(float speedMul) { m_SpeedMultiplier = speedMul; }

	float getStartTime();
	float getEndTime();
	/// In seconds at normal speed. 0 if there is no such animation
	float getAnimationDuration(const String& name);

	bool isPlaying() const { return m_IsPlaying; }
	bool hasEnded();
	bool isTransitioning() const { return m_IsInertiaPending || m_InertiaTime < m_InertiaDuration; }

	void assignBoundingBox();
	void assignOverrides(Ref<AnimatedModelResourceFile> file, const HashMap<String, String>& materialOverrides);

	void setAnimatedResourceFile(Ref<AnimatedModelResourceFile> file, const HashMap<String, String>& materialOverrides);
	Ref<AnimatedModelResourceFile> getAnimatedResourceFile() const { return m_AnimatedModelResourceFile; }

	bool setupData() override;
	JSON::json getJSON() const override;
	void draw() override;
};

DECLARE_COMPONENT(AnimatedModelComponent);
