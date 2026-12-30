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

Texture2D LampShadowTexture : register(LAMP_SHADOW_TEXTURE_PS_HLSL);
Texture2D ReflectionTexture : register(REFLECTION_TEXTURE_PS_HLSL);

cbuffer WorldFx : register(WORLD_FX_PS_HLSL)
{
    matrix lampViewProj[MAX_SHADOWED_LAMPS];
    int4 lampShadowIndex;
    float4 lampShadowStrength;
    float2 inverseScreen;
    float reflectionEnabled;
    float lampTexelSize;
    // Two spots (x, z, radius) whose surroundings stay while worldFade takes the rest of the world away
    float4 fadeKeepFirst;
    float4 fadeKeepSecond;
    float worldFade;
};

// How much of a static lamp reaches this point
float GetLampShadow(int lamp, float3 position, float3 normal)
{
    float result = 1.0f;
    [unroll] for (int slot = 0; slot < MAX_SHADOWED_LAMPS; slot++)
    {
        float4 p = mul(float4(position + normal * 0.04f, 1.0f), lampViewProj[slot]);
        if (lampShadowIndex[slot] != lamp || p.w <= 0.0f)
        {
            continue;
        }
        float3 projected = p.xyz / p.w;
        float2 uv = float2(0.5f * projected.x + 0.5f, -0.5f * projected.y + 0.5f);
        // Each lamp has a quarter of the texture
        float2 tile = float2((uint)slot % 2, (uint)slot / 2);
        if (all(uv >= 0.0f) && all(uv <= 1.0f) && projected.z <= 1.0f)
        {
            float visibility = 0.0f;
            [unroll] for (int x = -1; x <= 1; x++)
            {
                [unroll] for (int y = -1; y <= 1; y++)
                {
                    visibility += LampShadowTexture.SampleCmpLevelZero(ShadowSampler, (tile + clamp(uv + float2(x, y) * lampTexelSize * 1.5f, lampTexelSize, 1.0f - lampTexelSize)) * 0.5f, projected.z);
                }
            }
            float2 edge = min(uv, 1.0f - uv);
            float fade = saturate(min(edge.x, edge.y) / 0.08f);
            result = lerp(1.0f, visibility / 9.0f, lampShadowStrength[slot] * fade);
        }
    }
    return result;
}

float Hash(float2 p)
{
    p = frac(p * float2(0.1031f, 0.1030f));
    p += dot(p, p.yx + 33.33f);
    return frac((p.x + p.y) * p.x);
}

float ValueNoise(float2 p)
{
    float2 i = floor(p);
    float2 f = frac(p);
    f = f * f * (3.0f - 2.0f * f);
    return lerp(lerp(Hash(i), Hash(i + float2(1, 0)), f.x), lerp(Hash(i + float2(0, 1)), Hash(i + float2(1, 1)), f.x), f.y);
}

// Murky water standing in a floor's grooves and cracks. groove is the floor texture's water mask (1 in the
// gap between tiles, falling off onto their faces); broad patches of the world, placed so that no tiling
// shows, decide where those are full. x is 1 under water, y is 1 on the damp stone around it. amount (the
// material's wetness) sets how much of the floor has water
float2 GetPuddle(float2 p, float groove, float amount)
{
    float patch = ValueNoise(p * 0.45f) * 0.7f + ValueNoise(p * 1.3f + 17.3f) * 0.3f;
    float start = lerp(0.6f, 0.3f, saturate(amount));
    float fill = smoothstep(start, start + 0.25f, patch);
    // The fuller, the further the water creeps out of its groove, with an uneven shore
    float level = lerp(1.15f, 0.1f, fill) + (ValueNoise(p * 9.0f) - 0.5f) * 0.35f;
    float soft = max(fwidth(groove), 0.06f);
    float pool = smoothstep(level - soft, level + soft, groove);
    float damp = smoothstep(level - 0.45f, level, groove) * fill;
    return float2(pool, damp * (1.0f - pool));
}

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
    // Surrounding light baked in probes, blended for this object (systems/environment_lighting.h).
    // environment[0].a is how much of the flat ambient light it replaces, 0 without probes
    float4 environment[9];
};

// Light arriving from the surroundings at a surface facing n (irradiance / pi)
float3 GetEnvironmentLight(float3 n)
{
    float3 light = environment[0].rgb
        + environment[1].rgb * n.y + environment[2].rgb * n.z + environment[3].rgb * n.x
        + environment[4].rgb * (n.x * n.y) + environment[5].rgb * (n.y * n.z)
        + environment[6].rgb * (3.0f * n.z * n.z - 1.0f) + environment[7].rgb * (n.x * n.z)
        + environment[8].rgb * (n.x * n.x - n.y * n.y);
    return max(light, 0.0f);
}

float4 main(PixelInputType input) : SV_TARGET
{
    // The level dissolving from around whoever stays (battle/entrance.lua): worldFade is a front which eats
    // inward from far off to under their feet (all gone by 1.1), in torn patches and blocks a few
    // centimetres across. Characters (they alone have a rim) standing on the two spots stay
    float tornEdge = 0.0f;
    if (worldFade > 0.0f)
    {
        float3 at = input.worldPosition.xyz;
        float nearest = min(distance(at.xz, fadeKeepFirst.xy), distance(at.xz, fadeKeepSecond.xy));
        bool kept = material.rimColor.a > 0.0f && nearest < fadeKeepFirst.z;
        if (!kept)
        {
            float3 cell = floor(at * 14.0f + 0.01f);
            float torn = ValueNoise(at.xz * 1.6f + at.y * 2.3f) * 0.6f + Hash(cell.xz + cell.y * 17.31f) * 0.4f;
            float goesAt = lerp(0.9f, 0.12f, saturate(nearest / 11.0f)) + (torn - 0.5f) * 0.36f;
            clip(goesAt - worldFade);
            tornEdge = 1.0f - smoothstep(0.01f, 0.06f, goesAt - worldFade);
        }
    }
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
    // Water stands only in puddles on wet floors. Everywhere else they are dry, matte stone
    bool wetFloor = material.wetness > 0.0f && geometricNormal.y > 0.9f && input.worldPosition.y < 0.05f;
    float2 puddle = GetPuddle(input.worldPosition.xz, specularSample.a, material.wetness);
    puddle *= wetFloor ? 1.0f : 0.0f;
    float wet = puddle.x;
    // Damp stone darkens, and silted water hides what lies under it
    materialColor.rgb *= 1.0f - 0.35f * puddle.y;
    materialColor.rgb = lerp(materialColor.rgb, float3(0.20f, 0.14f, 0.11f), 0.85f * wet);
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
    float specPow = lerp(material.specPow, 48.0f, wet);
    // A dry floor has next to no shine
    float specIntensity = lerp(material.specularIntensity * (wetFloor ? 0.25f : 1.0f), 0.3f, wet);
    // Still water lies flat over the stone's bumps
    input.normal = normalize(lerp(input.normal, geometricNormal, wet * 0.9f));
    for (int i = 0; i < pointLightCount; i++)
    {
        finalColor += saturate(GetColorFromPointLight(pointLightInfos[i], toEye, input.normal, input.worldPosition, materialColor, specularColor, specPow, specIntensity, material.isLit));
    }
    
    // What stands between a floor and the lamps near it, for the printed shadows further down
    float lampCast = 1.0f;
    for (i = 0; i < staticPointLightAffectingCount; i++)
    {
        int lamp = staticPointsLightsAffecting[i];
        float lampVisibility = GetLampShadow(lamp, input.worldPosition.xyz, geometricNormal);
        float away = length(staticPointLightInfos[lamp].lightPos.xz - input.worldPosition.xz) / staticPointLightInfos[lamp].range;
        lampCast *= lerp(1.0f, lampVisibility, saturate(1.5f - away * 1.4f));
        finalColor += saturate(GetColorFromPointLight(staticPointLightInfos[lamp], toEye, input.normal, input.worldPosition, materialColor, specularColor, specPow, specIntensity, material.isLit))
            * lampVisibility;
    }

    float shadow = GetDirectionalShadow(input.worldPosition.xyz, geometricNormal, normalize(directionalLightInfo.direction));
    DirectionalLightInfo keyLight = directionalLightInfo;
    float environmentShare = environment[0].a;
    keyLight.ambientColor.rgb *= 1.0f - environmentShare;
    finalColor.rgb += GetEnvironmentLight(input.normal) * environmentShare * materialColor.rgb * material.isLit;
    finalColor += saturate(GetColorFromDirectionalLight(keyLight, toEye, input.normal, materialColor, specularColor, specPow, specIntensity, material.isLit, shadow));
    
    for (i = 0; i < spotLightCount; i++)
    {
        finalColor += saturate(GetColorFromSpotLight(spotLightInfos[i], toEye, input.normal, input.worldPosition, materialColor, specularColor, specPow, specIntensity, material.isLit));
    }

    // Cast shadows are printed darker than the light alone would make them, or the fill of several
    // lamps washes them out: they are how the figures and props sit on the ground
    if (!isCharacter && geometricNormal.y > 0.9f)
    {
        float sunlit = saturate((shadow - 0.08f) / 0.92f);
        finalColor.rgb *= lerp(0.42f, 1.0f, lampCast) * lerp(0.55f, 1.0f, sunlit);
    }

    if (wet > 0.0f)
    {
        // Still water: the sky by Fresnel, and the images of the lamps above
        float3 mirrored = reflect(-toEye, input.normal);
        float fresnel = 0.08f + 0.92f * pow(1.0f - saturate(dot(input.normal, toEye)), 4.0f);
        finalColor.rgb += SkyTexture.Sample(SampleType, mirrored).rgb * fresnel * wet * 0.7f;
        for (i = 0; i < staticPointLightAffectingCount; i++)
        {
            PointLightInfo lamp = staticPointLightInfos[staticPointsLightsAffecting[i]];
            float3 toLamp = lamp.lightPos - input.worldPosition.xyz;
            float along = dot(toLamp, mirrored);
            float3 miss = toLamp - mirrored * along;
            float glow = along > 0.0f ? 0.6f * exp(-dot(miss, miss) * 4.0f) + 0.2f * exp(-dot(miss, miss) * 1.0f) : 0.0f;
            finalColor.rgb += lamp.diffuseColor.rgb * glow * wet * (0.35f + fresnel);
        }
    }

    // A cold sheen on the water
    finalColor.rgb += wet * float3(0.040f, 0.030f, 0.036f);

    // The water's muddy image of the world above it: from the small mips of the mirrored pass, smeared
    // along the vertical and broken by slow ripples
    if (reflectionEnabled > 0.0f && wet > 0.0f)
    {
        float2 p = input.worldPosition.xz;
        float2 ripple = float2(ValueNoise(p * 7.0f) + ValueNoise(p * 19.0f), ValueNoise(p * 7.0f + 31.7f) + ValueNoise(p * 19.0f + 11.3f)) - 1.0f;
        float2 uv = input.screenPosition.xy * inverseScreen + ripple * float2(0.008f, 0.014f) + input.normal.xz * 0.02f;
        float2 smear = float2(2.5f, 9.0f) * inverseScreen;
        float4 image = ReflectionTexture.SampleLevel(SampleType, saturate(uv), 1.5f) * 2.0f;
        image += ReflectionTexture.SampleLevel(SampleType, saturate(uv + smear), 1.5f);
        image += ReflectionTexture.SampleLevel(SampleType, saturate(uv - smear), 1.5f);
        image += ReflectionTexture.SampleLevel(SampleType, saturate(uv + smear * float2(-1.0f, 2.5f)), 2.0f);
        image /= 5.0f;
        float fresnel = 0.5f + 0.35f * pow(1.0f - saturate(dot(geometricNormal, toEye)), 3.0f);
        // Dulled and browned by the silt
        float3 murk = lerp(dot(image.rgb, float3(0.3f, 0.59f, 0.11f)).xxx, image.rgb, 0.7f) * float3(1.05f, 0.95f, 0.85f);
        finalColor.rgb = lerp(finalColor.rgb, murk * 1.9f + float3(0.050f, 0.036f, 0.034f), saturate(image.a * wet * fresnel));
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
        float3 rimLight = material.rimColor.rgb * material.rimColor.a;
        if (environmentShare > 0.0f)
        {
            // Takes the hue of whatever light there is behind the figure
            float3 behind = GetEnvironmentLight(-toEye);
            float brightness = dot(behind, float3(0.299f, 0.587f, 0.114f));
            rimLight *= lerp(float3(1.0f, 1.0f, 1.0f), min(behind / max(brightness, 0.001f), 1.5f), 0.5f);
        }
        float3 rimmed = finalColor.rgb + rimLight * edge * fromAbove;
        finalColor.rgb = max(finalColor.rgb, min(rimmed, 0.45f));
    }
    finalColor.rgb = (lerp(fogColor, finalColor, input.fogFactor)).rgb;
    // The torn edge of what is about to go: pale paper, violet where it thins
    finalColor.rgb = lerp(finalColor.rgb, float3(0.8f, 0.55f, 0.9f), tornEdge * 0.65f);

    return finalColor;
}
