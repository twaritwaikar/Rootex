#include "register_locations_pixel_shader.h"
#include "light.hlsli"
#include "shadow.hlsli"
#include "basic_material.hlsli"
#include "sky.hlsli"

TextureCube SkyTexture : register(SKY_PS_HLSL);

Texture2D ShaderTexture : register(DIFFUSE_PS_HLSL);
Texture2D NormalTexture : register(NORMAL_PS_HLSL);
Texture2D SpecularTexture : register(SPECULAR_PS_HLSL);
Texture2D LightmapTexture : register(LIGHTMAP_PS_HLSL);
SamplerState SampleType : register(SAMPLER_PS_HLSL);

struct PixelInputType
{
    float4 screenPosition : SV_POSITION;
    float3 normal : NORMAL;
    float4 worldPosition : POSITION;
    float2 tex : TEXCOORD0;
    float fogFactor : FOG;
    float3 tangent : TANGENT;
    float4 color : COLOR;
};

cbuffer CBuf : register(PER_OBJECT_PS_HLSL)
{
    BasicMaterial material;
};

cbuffer CBuf : register(PER_MODEL_PS_HLSL)
{
	int staticPointLightAffectingCount = 0;
    int staticPointsLightsAffecting[MAX_STATIC_POINT_LIGHTS_AFFECTING_1_OBJECT];
};

float4 main(PixelInputType input) : SV_TARGET
{
    float3 N = normalize(input.normal);
    float3 geometricNormal = N;
    float3 T = input.tangent;
    float3 B = float3(0.0f, 0.0f, 0.0f);
    float2 uv = input.tex;
    bool worldMapped = material.worldTiling > 0.0f;
    if (worldMapped)
    {
        // Planar mapping along the dominant axis of the face
        float3 facing = abs(N);
        float3 p = input.worldPosition.xyz;
        if (facing.y > facing.x && facing.y > facing.z)
        {
            uv = p.xz;
            T = float3(1.0f, 0.0f, 0.0f);
            B = float3(0.0f, 0.0f, 1.0f);
        }
        else if (facing.x > facing.z)
        {
            uv = float2(p.z, -p.y);
            T = float3(0.0f, 0.0f, 1.0f);
            B = float3(0.0f, -1.0f, 0.0f);
        }
        else
        {
            uv = float2(p.x, -p.y);
            T = float3(1.0f, 0.0f, 0.0f);
            B = float3(0.0f, -1.0f, 0.0f);
        }
        uv *= material.worldTiling;
    }

    float4 albedo = ShaderTexture.Sample(SampleType, uv);
    bool isCharacter = material.rimColor.a > 0.0f;
    if (isCharacter)
    {
        // Lifts dark character textures without flattening their highlights
        albedo.rgb = pow(abs(albedo.rgb), 0.84f);
    }
    float4 materialColor = albedo * material.color * input.color;
    float4 specularSample = SpecularTexture.Sample(SampleType, uv);
    float wet = material.wetness * specularSample.a;
    materialColor.rgb *= 1.0f - 0.4f * wet;
    float4 finalColor = materialColor;
    
    clip(finalColor.a - 0.0001f);
    
    float3 toEye = normalize(cameraPos - (float3) input.worldPosition);
    
    finalColor.rgb = lerp(finalColor.rgb, float3(0.0f, 0.0f, 0.0f), material.isLit);
    input.normal = N;

    if (material.hasNormalMap)
    {
        float3 normalMapSample = NormalTexture.Sample(SampleType, uv).rgb;
        float3 uncompressedNormal = 2.0f * normalMapSample - 1.0f;
        if (!worldMapped)
        {
            T = normalize(T - dot(T, N) * N);
            B = cross(N, T);
        }

        float3x3 TBN = float3x3(T, B, N);

        input.normal = normalize(mul(uncompressedNormal, TBN));
    }

    float3 specularColor = specularSample.rgb;
    float specPow = lerp(material.specPow, 160.0f, wet);
    float specIntensity = lerp(material.specularIntensity, 0.8f, wet);
    for (int i = 0; i < pointLightCount; i++)
    {
        finalColor += saturate(GetColorFromPointLight(pointLightInfos[i], toEye, input.normal, input.worldPosition, materialColor, specularColor, specPow, specIntensity, material.isLit));
    }
    
    for (i = 0; i < staticPointLightAffectingCount; i++)
    {
        finalColor += saturate(GetColorFromPointLight(staticPointLightInfos[staticPointsLightsAffecting[i]], toEye, input.normal, input.worldPosition, materialColor, specularColor, specPow, specIntensity, material.isLit));
    }

    float shadow = GetDirectionalShadow(input.worldPosition.xyz, geometricNormal, normalize(directionalLightInfo.direction));
    finalColor += saturate(GetColorFromDirectionalLight(directionalLightInfo, toEye, input.normal, materialColor, specularColor, specPow, specIntensity, material.isLit, shadow));
    
    for (i = 0; i < spotLightCount; i++)
    {
        finalColor += saturate(GetColorFromSpotLight(spotLightInfos[i], toEye, input.normal, input.worldPosition, materialColor, specularColor, specPow, specIntensity, material.isLit));
    }

    if (wet > 0.0f)
    {
        // Still water: the sky by Fresnel, and the images of the lamps above
        float3 mirrored = reflect(-toEye, input.normal);
        float fresnel = 0.08f + 0.92f * pow(1.0f - saturate(dot(input.normal, toEye)), 4.0f);
        finalColor.rgb += SkyTexture.Sample(SampleType, mirrored).rgb * fresnel * wet * 1.6f;
        for (i = 0; i < staticPointLightAffectingCount; i++)
        {
            PointLightInfo lamp = staticPointLightInfos[staticPointsLightsAffecting[i]];
            float3 toLamp = lamp.lightPos - input.worldPosition.xyz;
            float along = dot(toLamp, mirrored);
            float3 miss = toLamp - mirrored * along;
            float glow = along > 0.0f ? exp(-dot(miss, miss) * 14.0f) + 0.25f * exp(-dot(miss, miss) * 1.5f) : 0.0f;
            finalColor.rgb += lamp.diffuseColor.rgb * glow * wet * (0.35f + fresnel);
        }
    }

    finalColor.rgb = GetReflectionFromSky(finalColor, toEye, input.normal, SkyTexture, SampleType, material.reflectivity, material.affectedBySky, material.fresnelPower, material.fresnelBrightness);
	finalColor.rgb = GetRefractionFromSky(finalColor, input.normal, input.worldPosition.xyz, cameraPos, SkyTexture, SampleType, material.refractionConstant, material.refractivity, material.affectedBySky);

    finalColor = finalColor * LightmapTexture.Sample(SampleType, input.tex);

    if (isCharacter)
    {
        float edge = pow(1.0f - saturate(dot(input.normal, toEye)), 3.0f);
        // Mostly from above and the sides, as if the moon caught the outline
        float fromAbove = saturate(0.75f + 0.5f * input.normal.y);
        finalColor.rgb += materialColor.rgb * 0.05f;
        // The rim separates dark outlines from the night. It stops short of the bloom threshold, or every
        // figure it touches glows like a lantern
        float3 rimmed = finalColor.rgb + material.rimColor.rgb * material.rimColor.a * edge * fromAbove;
        finalColor.rgb = max(finalColor.rgb, min(rimmed, 0.45f));
    }
    finalColor.rgb = (lerp(fogColor, finalColor, input.fogFactor)).rgb;

    return finalColor;
}
