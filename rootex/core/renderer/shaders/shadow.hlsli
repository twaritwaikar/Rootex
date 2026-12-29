#ifndef SHADOW_HLSLI
#define SHADOW_HLSLI

#include "register_locations_pixel_shader.h"

cbuffer Shadow : register(SHADOW_PS_HLSL)
{
    matrix lightViewProj;
    int shadowsEnabled;
    float shadowTexelSize;
    float shadowStrength;
    float shadowNormalBias;
}

Texture2D ShadowTexture : register(SHADOW_TEXTURE_PS_HLSL);
SamplerComparisonState ShadowSampler : register(SHADOW_SAMPLER_PS_HLSL);

/// Returns the factor to multiply the directional light's diffuse and specular with
float GetDirectionalShadow(float3 worldPosition, float3 geometricNormal, float3 lightDirection)
{
    if (!shadowsEnabled)
    {
        return 1.0f;
    }

    // Faces turned away from the light are in their own shadow, even if a normal map says otherwise
    if (dot(geometricNormal, -lightDirection) <= 0.0f)
    {
        return 1.0f - shadowStrength;
    }

    float4 lightPosition = mul(float4(worldPosition + geometricNormal * shadowNormalBias, 1.0f), lightViewProj);
    float3 projected = lightPosition.xyz / lightPosition.w;
    float2 uv = float2(0.5f * projected.x + 0.5f, -0.5f * projected.y + 0.5f);
    if (any(uv < 0.0f) || any(uv > 1.0f) || projected.z > 1.0f)
    {
        return 1.0f;
    }

    float visibility = 0.0f;
    [unroll] for (int x = -1; x <= 1; x++)
    {
        [unroll] for (int y = -1; y <= 1; y++)
        {
            visibility += ShadowTexture.SampleCmpLevelZero(ShadowSampler, uv + float2(x, y) * shadowTexelSize, projected.z);
        }
    }
    visibility /= 9.0f;

    // Fade out over the outer 10% of the map to avoid a hard edge
    float2 edgeDistance = min(uv, 1.0f - uv);
    float fade = saturate(min(edgeDistance.x, edgeDistance.y) / 0.1f);
    return lerp(1.0f, visibility, shadowStrength * fade);
}

#endif
