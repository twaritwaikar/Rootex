#pragma once

#include <cstddef>

#include "common/common.h"
#include "core/renderer/shaders/register_locations_pixel_shader.h"
#include "core/renderer/shaders/register_locations_vertex_shader.h"

/// Used to bind a point light to the Pixel shader
struct PointLightInfo
{
	Color ambientColor = { 0.0f, 0.0f, 0.0f, 0.0f };
	Color diffuseColor = { 0.0f, 0.0f, 0.0f, 0.0f };
	float diffuseIntensity = 0.0f;
	/// attenuation = 1/(attConst + attLin * r + attQuad * r * r)
	float attConst = 1.0f;
	/// attenuation = 1/(attConst + attLin * r + attQuad * r * r)
	float attLin = 0.045f;
	/// attenuation = 1/(attConst + attLin * r + attQuad * r * r)
	float attQuad = 0.0075f;
	/// Is filled with the TransformComponent while rendering
	Vector3 lightPos = { 0.0f, 0.0f, 0.0f };
	/// Lighting effect clipped for distance > range
	float range = 0.0f;
};

/// Used to bind a directional light to the Pixel shader
struct DirectionalLightInfo
{
	Vector3 direction = { 1.0f, 0.0f, 0.0f };
	float diffuseIntensity = 0.0f;
	Color ambientColor = { 0.05f, 0.05f, 0.05f, 1.0f };
	Color diffuseColor = { 1.0f, 1.0f, 1.0f, 1.0f };
};

/// Used to bind a spot light to the Pixel shader
struct SpotLightInfo
{
	Color ambientColor = { 0.05f, 0.05f, 0.05f, 1.0f };
	Color diffuseColor = { 1.0f, 1.0f, 1.0f, 1.0f };
	float diffuseIntensity = 0.0f;
	float attConst = 1.0f;
	float attLin = 0.045f;
	float attQuad = 0.0075f;
	Vector3 lightPos = { 0.0f, 0.0f, 0.0f };
	float range = 0.0f;
	/// Direction of axis of light cone
	Vector3 direction;
	/// Increasing spot increases the angular attenuation wrt axis
	float spot;
	/// Lighting effect clipped for angle > angleRange
	float angleRange;
	float pad[3];
};

struct StaticLightID
{
	int id;
	Vector3 pad;
};

struct PerModelPSCB
{
	int staticPointsLightsAffectingCount = 0;
	float pad[3];
	StaticLightID staticPointsLightsAffecting[MAX_STATIC_POINT_LIGHTS_AFFECTING_1_OBJECT];
	/// Spherical harmonics of the surrounding light. The w of the first is how much of the flat
	/// ambient light they replace, 0 for none
	Vector4 environment[9] = {};
};

struct PerDecalPSCB
{
	Vector3 decalRight;
	float pad1;
	Vector3 decalForward;
	float pad2;
	Vector3 decalUp;
	float pad3;
	Vector3 decalHalfScale;
	float pad4;
	Vector3 decalViewspacePosition;
	float pad5;
};

struct StaticPointLightsInfo
{
	PointLightInfo pointLightInfos[MAX_STATIC_POINT_LIGHTS];
};

struct LightsInfo
{
	Vector3 cameraPos;
	int pointLightCount = 0;
	PointLightInfo pointLightInfos[MAX_DYNAMIC_POINT_LIGHTS];
	int directionalLightPresent = 0;
	float pad2[3];
	DirectionalLightInfo directionalLightInfo;
	int spotLightCount = 0;
	float pad3[3];
	SpotLightInfo spotLightInfos[MAX_DYNAMIC_SPOT_LIGHTS];
};

struct PerCameraChangePSCB
{
	Vector2 DepthUnpackConsts;
	Vector2 Viewport2xPixelSize;
	Vector2 CameraTanHalfFOV;
	Vector2 pad;
};

/// Constant buffer uploaded once per frame in the PS
struct PerFramePSCB
{
	LightsInfo lights;
	Color fogColor;
};

/// Directional shadow parameters in the PS
struct ShadowPSCB
{
	Matrix lightViewProj;
	int enabled = 0;
	float texelSize = 0.0f;
	float strength = 0.0f;
	float normalBias = 0.0f;
};

/// Constant buffer uploaded once per frame in the VS
struct PerFrameVSCB
{
	Matrix view;
	float fogStart;
	float fogEnd;
	float pad[2];
};

// These must match the HLSL cbuffer packing in light.hlsli and the basic vertex shaders
static_assert(offsetof(PointLightInfo, ambientColor) == 0);
static_assert(offsetof(PointLightInfo, diffuseColor) == 16);
static_assert(offsetof(PointLightInfo, diffuseIntensity) == 32);
static_assert(offsetof(PointLightInfo, attConst) == 36);
static_assert(offsetof(PointLightInfo, attLin) == 40);
static_assert(offsetof(PointLightInfo, attQuad) == 44);
static_assert(offsetof(PointLightInfo, lightPos) == 48);
static_assert(offsetof(PointLightInfo, range) == 60);
static_assert(sizeof(PointLightInfo) == 64);

static_assert(offsetof(DirectionalLightInfo, direction) == 0);
static_assert(offsetof(DirectionalLightInfo, diffuseIntensity) == 12);
static_assert(offsetof(DirectionalLightInfo, ambientColor) == 16);
static_assert(offsetof(DirectionalLightInfo, diffuseColor) == 32);
static_assert(sizeof(DirectionalLightInfo) == 48);

static_assert(offsetof(SpotLightInfo, ambientColor) == 0);
static_assert(offsetof(SpotLightInfo, diffuseColor) == 16);
static_assert(offsetof(SpotLightInfo, diffuseIntensity) == 32);
static_assert(offsetof(SpotLightInfo, attConst) == 36);
static_assert(offsetof(SpotLightInfo, attLin) == 40);
static_assert(offsetof(SpotLightInfo, attQuad) == 44);
static_assert(offsetof(SpotLightInfo, lightPos) == 48);
static_assert(offsetof(SpotLightInfo, range) == 60);
static_assert(offsetof(SpotLightInfo, direction) == 64);
static_assert(offsetof(SpotLightInfo, spot) == 76);
static_assert(offsetof(SpotLightInfo, angleRange) == 80);
static_assert(sizeof(SpotLightInfo) == 96);

static_assert(offsetof(LightsInfo, cameraPos) == 0);
static_assert(offsetof(LightsInfo, pointLightCount) == 12);
static_assert(offsetof(LightsInfo, pointLightInfos) == 16);
static_assert(offsetof(LightsInfo, directionalLightPresent) == 272);
static_assert(offsetof(LightsInfo, directionalLightInfo) == 288);
static_assert(offsetof(LightsInfo, spotLightCount) == 336);
static_assert(offsetof(LightsInfo, spotLightInfos) == 352);
static_assert(sizeof(LightsInfo) == 1120);

static_assert(offsetof(PerFramePSCB, lights) == 0);
static_assert(offsetof(PerFramePSCB, fogColor) == 1120);
static_assert(sizeof(PerFramePSCB) == 1136);

static_assert(offsetof(PerFrameVSCB, view) == 0);
static_assert(offsetof(PerFrameVSCB, fogStart) == 64);
static_assert(offsetof(PerFrameVSCB, fogEnd) == 68);
static_assert(sizeof(PerFrameVSCB) == 80);

static_assert(offsetof(ShadowPSCB, lightViewProj) == 0);
static_assert(offsetof(ShadowPSCB, enabled) == 64);
static_assert(offsetof(ShadowPSCB, texelSize) == 68);
static_assert(offsetof(ShadowPSCB, strength) == 72);
static_assert(offsetof(ShadowPSCB, normalBias) == 76);
static_assert(sizeof(ShadowPSCB) == 80);

static_assert(offsetof(PerModelPSCB, environment) == 272);
static_assert(sizeof(PerModelPSCB) == 416);

/// Constant buffer uploaded at least once per scene load in the PS
struct PerScenePSCB
{
	StaticPointLightsInfo staticLights;
};

/// PS constant buffer used during the FXAA post process.
struct PSFXAACB
{
	/// { 1.0f / screenWidth, 1.0f / screenHeight, 0.0f, 0.0f }
	Vector4 rcpFrame;
};

struct PSGodRaysCB
{
	Vector3 sunScreenSpacePos;
	int numSamples = 0;
	float density;
	float weight;
	float decay;
	float exposure;
};
