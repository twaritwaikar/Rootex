#pragma once

#include "common/common.h"

// Bullet and ozz both give __m128 operators. Bullet's stay and ozz's are switched off, with the two which
// only ozz has put back. Include this header before any other ozz header.
#include "LinearMath/btScalar.h"
#define OZZ_DISABLE_SSE_NATIVE_OPERATORS
inline __m128 operator-(const __m128 value)
{
	return _mm_sub_ps(_mm_setzero_ps(), value);
}
inline __m128 operator/(const __m128 a, const __m128 b)
{
	return _mm_div_ps(a, b);
}

#include "ozz/animation/runtime/animation.h"
#include "ozz/base/maths/simd_math.h"
#include "ozz/base/maths/simd_quaternion.h"
#include "ozz/base/maths/soa_transform.h"
#include "ozz/base/maths/transform.h"
#include "ozz/base/memory/unique_ptr.h"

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

/// A clip built for a model's skeleton
struct AnimationClip
{
	ozz::unique_ptr<ozz::animation::Animation> m_Animation;
	/// In seconds
	float m_Duration = 0.0f;
	/// Steady horizontal travel of the hips over the clip, in the space of the hips' parent
	Vector3 m_Travel;
	/// Share of the cycle at which the left foot is highest, to keep gaits in step with each other
	float m_PhaseOffset = 0.0f;
	/// Ground covered in one cycle, in model space: the way the body goes over a foot which is down
	Vector3 m_Stride;
	/// For the left and right foot, a bit for each 64th of the clip in which it is on the ground
	uint64_t m_Contacts[2] = { 0, 0 };

	bool isDown(int foot, float ratio) const { return (m_Contacts[foot] >> (std::clamp((int)(ratio * 64.0f), 0, 63))) & 1; }

	float getStartTime() const { return 0.0f; }
	float getEndTime() const { return m_Duration; }
};

/// One joint of a pose in ozz's structure of arrays form
ozz::math::Transform GetJoint(const Vector<ozz::math::SoaTransform>& pose, int joint);
void SetJoint(Vector<ozz::math::SoaTransform>& pose, int joint, const ozz::math::Transform& transform);

/// ozz's matrices are column major with column vectors, which lays out in memory like Matrix
Matrix ToMatrix(const ozz::math::Float4x4& matrix);
ozz::math::SimdFloat4 ToSimd(const Vector3& vector);
