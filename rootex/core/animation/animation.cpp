#include "animation.h"

ozz::math::Transform GetJoint(const Vector<ozz::math::SoaTransform>& pose, int joint)
{
	const ozz::math::SoaTransform& soa = pose[joint / 4];
	const int lane = joint % 4;
	float values[10][4];
	const ozz::math::SimdFloat4* channels[10] = {
		&soa.translation.x, &soa.translation.y, &soa.translation.z,
		&soa.rotation.x, &soa.rotation.y, &soa.rotation.z, &soa.rotation.w,
		&soa.scale.x, &soa.scale.y, &soa.scale.z
	};
	for (int i = 0; i < 10; i++)
	{
		ozz::math::StorePtrU(*channels[i], values[i]);
	}
	ozz::math::Transform transform;
	transform.translation = ozz::math::Float3(values[0][lane], values[1][lane], values[2][lane]);
	transform.rotation = ozz::math::Quaternion(values[3][lane], values[4][lane], values[5][lane], values[6][lane]);
	transform.scale = ozz::math::Float3(values[7][lane], values[8][lane], values[9][lane]);
	return transform;
}

void SetJoint(Vector<ozz::math::SoaTransform>& pose, int joint, const ozz::math::Transform& transform)
{
	ozz::math::SoaTransform& soa = pose[joint / 4];
	const int lane = joint % 4;
	ozz::math::SimdFloat4* channels[10] = {
		&soa.translation.x, &soa.translation.y, &soa.translation.z,
		&soa.rotation.x, &soa.rotation.y, &soa.rotation.z, &soa.rotation.w,
		&soa.scale.x, &soa.scale.y, &soa.scale.z
	};
	const float values[10] = {
		transform.translation.x, transform.translation.y, transform.translation.z,
		transform.rotation.x, transform.rotation.y, transform.rotation.z, transform.rotation.w,
		transform.scale.x, transform.scale.y, transform.scale.z
	};
	for (int i = 0; i < 10; i++)
	{
		float lanes[4];
		ozz::math::StorePtrU(*channels[i], lanes);
		lanes[lane] = values[i];
		*channels[i] = ozz::math::simd_float4::LoadPtrU(lanes);
	}
}

Matrix ToMatrix(const ozz::math::Float4x4& matrix)
{
	Matrix result;
	for (int i = 0; i < 4; i++)
	{
		ozz::math::StorePtrU(matrix.cols[i], result.m[i]);
	}
	return result;
}

ozz::math::SimdFloat4 ToSimd(const Vector3& vector)
{
	return ozz::math::simd_float4::Load(vector.x, vector.y, vector.z, 0.0f);
}
