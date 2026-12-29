#pragma once

#include "system.h"
#include "renderer/constant_buffer.h"

class CameraComponent;

/// Everything needed to draw and sample the directional light's shadow map for one frame
struct DirectionalShadow
{
	Matrix view;
	Matrix projection;
	float strength;
	float normalBias;
};

/// Interface for setting up point, directional and spot lights.
class LightSystem : public System
{
	LightSystem();

public:
	static LightSystem* GetSingleton();

	StaticPointLightsInfo getStaticPointLights();
	LightsInfo getDynamicLights();
	/// Fits the light's view to what the camera sees. Empty if no shadows should be drawn
	Optional<DirectionalShadow> getDirectionalShadow(CameraComponent* camera, unsigned int shadowMapResolution);
};
