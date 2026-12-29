#pragma once

#include "common/common.h"

struct DirectionalLight
{
	/// Diffuse intensity of light
	float diffuseIntensity;
	/// Diffuse color of light
	Color diffuseColor;
	/// Ambient color of light
	Color ambientColor;
	bool castShadows = true;
	/// 0 leaves shadowed surfaces fully lit, 1 removes all directional light from them
	float shadowStrength = 0.8f;
	/// Shadows are drawn up to this distance from the camera
	float shadowDistance = 40.0f;
	/// World space offset along the surface normal, against shadow acne
	float shadowNormalBias = 0.05f;
};
