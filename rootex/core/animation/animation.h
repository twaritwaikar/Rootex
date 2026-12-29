#pragma once

#include "common/common.h"

struct TranslationKeyframe
{
	float m_Time;
	Vector3 m_Translation;
};

struct RotationKeyframe
{
	float m_Time;
	Quaternion m_Rotation;
};

struct ScalingKeyframe
{
	float m_Time;
	Vector3 m_Scaling;
};

/// Local transform of a node, kept decomposed so that poses can be blended.
struct BonePose
{
	Vector3 m_Scaling = { 1.0f, 1.0f, 1.0f };
	Quaternion m_Rotation;
	Vector3 m_Translation;
};

/// Represents a node in the skeleton heirarchy(a tree like structure) of an animated model.
struct SkeletonNode
{
	Vector<Ptr<SkeletonNode>> m_Children;
	String m_Name;
	Matrix m_LocalBindTransform;
	BonePose m_BindPose;
};

/// Stores the animation keyframes for a bone.
class BoneAnimation
{
	Vector<TranslationKeyframe> m_Translation;
	Vector<RotationKeyframe> m_Rotation;
	Vector<ScalingKeyframe> m_Scaling;

	float getEndTime() const;
	float getStartTime() const;

public:
	BoneAnimation() = default;
	BoneAnimation(const BoneAnimation&) = default;
	~BoneAnimation() = default;

	void addTranslationKeyframe(TranslationKeyframe& keyframe) { m_Translation.push_back(keyframe); }
	void addRotationKeyframe(RotationKeyframe& keyframe) { m_Rotation.push_back(keyframe); }
	void addScalingKeyframe(ScalingKeyframe& keyframe) { m_Scaling.push_back(keyframe); }

	/// Lineary interpolates the two nearest keyframes to the current time.
	BonePose sample(float time) const;
};

/// Represents a single animation of a model with its bone animation data.
class SkeletalAnimation
{
	float m_Duration;
	HashMap<String, BoneAnimation> m_BoneAnimations;

public:
	SkeletalAnimation() = default;
	SkeletalAnimation(const SkeletalAnimation&) = default;
	~SkeletalAnimation() = default;

	/// Samples the node's BoneAnimation into `pose`. Leaves it untouched if the node is not animated.
	void sample(const String& nodeName, float currentTime, BonePose& pose) const;

	float getStartTime() const;
	float getEndTime() const;

	void setDuration(float time) { m_Duration = time; }
	void addBoneAnimation(String boneName, BoneAnimation& boneAnimation) { m_BoneAnimations[boneName] = boneAnimation; }
};
