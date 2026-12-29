#include "animation.h"

/// Finds the two keyframes around `time` and how far between them it lies.
/// Times outside the track are held at the first or last keyframe.
template <class Keyframe>
static float findKeyframes(const Vector<Keyframe>& keys, float time, size_t& from, size_t& to)
{
	to = 0;
	while (to + 1 < keys.size() && keys[to].m_Time < time)
	{
		to++;
	}
	from = to > 0 ? to - 1 : 0;

	float timeBetween = keys[to].m_Time - keys[from].m_Time;
	return timeBetween > 0.0f ? std::clamp((time - keys[from].m_Time) / timeBetween, 0.0f, 1.0f) : 0.0f;
}

Matrix BoneAnimation::interpolate(float time)
{
	size_t from = 0;
	size_t to = 0;

	float lerpFactor = findKeyframes(m_Scaling, time, from, to);
	Vector3 scaling = Vector3::Lerp(m_Scaling[from].m_Scaling, m_Scaling[to].m_Scaling, lerpFactor);

	lerpFactor = findKeyframes(m_Rotation, time, from, to);
	Quaternion rotation = Quaternion::Slerp(m_Rotation[from].m_Rotation, m_Rotation[to].m_Rotation, lerpFactor);
	rotation.Normalize();

	lerpFactor = findKeyframes(m_Translation, time, from, to);
	Vector3 translation = Vector3::Lerp(m_Translation[from].m_Translation, m_Translation[to].m_Translation, lerpFactor);

	return DirectX::XMMatrixAffineTransformation(scaling, Vector4::Zero, rotation, translation);
}

float BoneAnimation::getStartTime() const
{
	return std::min(m_Translation.front().m_Time, std::min(m_Rotation.front().m_Time, m_Scaling.front().m_Time));
}

float BoneAnimation::getEndTime() const
{
	return std::max(m_Translation.back().m_Time, std::max(m_Rotation.back().m_Time, m_Scaling.back().m_Time));
}

Matrix SkeletalAnimation::interpolate(const String& nodeName, float currentTime)
{
	if (m_BoneAnimations.find(nodeName) != m_BoneAnimations.end())
	{
		return m_BoneAnimations[nodeName].interpolate(currentTime);
	}
	else
	{
		return Matrix::Identity;
	}
}

float SkeletalAnimation::getStartTime() const
{
	return 0.0f;
}

float SkeletalAnimation::getEndTime() const
{
	return m_Duration;
}
