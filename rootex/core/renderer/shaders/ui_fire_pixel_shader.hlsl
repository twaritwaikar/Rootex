// Fire in the UI (CustomRenderInterface). Three uses, told apart by `flames` and the colour's alpha:
//  - text coloured with alpha 254 burns from the bottom up: red is how much of it, green turns the fire purple,
//    blue is a white-hot burst
//  - text coloured with alpha 253 is laid in purple mosaic tiles which travel across it
//  - an image of rtx_fire.png is flames rising from its bottom edge: red is their height, green and blue as above
#include "register_locations_pixel_shader.h"

Texture2D ShaderTexture : register(DIFFUSE_PS_HLSL);
SamplerState SampleType : register(SAMPLER_PS_HLSL);

cbuffer Fire : register(CUSTOM_PER_OBJECT_PS_HLSL)
{
    float time;
    float flames;
    float top;
    float bottom;
};

struct UIPixelInput
{
    float4 screenPosition : SV_POSITION;
    float4 color : COLOR;
    float2 tex : TEXCOORD0;
    float2 local : TEXCOORD1;
};

float hash(float2 p)
{
    return frac(sin(dot(p, float2(127.1f, 311.7f))) * 43758.5453f);
}

float noise(float2 p)
{
    float2 i = floor(p);
    float2 f = frac(p);
    f = f * f * (3.0f - 2.0f * f);
    return lerp(lerp(hash(i), hash(i + float2(1, 0)), f.x), lerp(hash(i + float2(0, 1)), hash(i + float2(1, 1)), f.x), f.y);
}

float turbulence(float2 p)
{
    return 0.65f * noise(p) + 0.35f * noise(p * 2.3f + 7.0f);
}

// 0 at the hot root to 1 at the tip
float3 ramp(float t, float purple)
{
    float3 hot = lerp(float3(1.0f, 0.96f, 0.55f), float3(0.97f, 0.9f, 1.0f), purple);
    float3 mid = lerp(float3(1.0f, 0.55f, 0.08f), float3(0.74f, 0.45f, 1.0f), purple);
    float3 tip = lerp(float3(0.9f, 0.13f, 0.08f), float3(0.45f, 0.16f, 0.9f), purple);
    t = saturate(t);
    return t < 0.5f ? lerp(hot, mid, t * 2.0f) : lerp(mid, tip, t * 2.0f - 1.0f);
}

// Square tiles of purples with dark joints, sliding across the screen so that they run on from letter to letter,
// and a band of pale ones sweeping over them
float3 mosaic(float2 screen, float size)
{
    float2 at = float2(screen.x - time * size * 4.0f, screen.y) / size;
    float2 cell = floor(at);
    float2 in_ = frac(at);
    float pick = hash(cell);
    float3 color = pick < 0.33f ? float3(0.55f, 0.27f, 0.94f) : (pick < 0.66f ? float3(0.68f, 0.45f, 1.0f) : float3(0.82f, 0.68f, 1.0f));
    float band = frac((cell.x + cell.y * 0.6f) / 17.0f - time * 0.35f);
    color = lerp(color, float3(0.98f, 0.95f, 1.0f), smoothstep(0.22f, 0.0f, band));
    // a lit corner and a shaded one give each tile its thickness
    color *= 1.12f - 0.24f * (in_.x + in_.y) * 0.5f;
    float joint = step(0.12f, in_.x) * step(0.12f, in_.y);
    return lerp(float3(0.16f, 0.05f, 0.32f), color, joint);
}

float4 main(UIPixelInput input) : SV_TARGET
{
    float amount = input.color.r;
    float purple = input.color.g;
    float burst = input.color.b;

    if (flames > 0.5f)
    {
        float up = 1.0f - input.tex.y;
        float height = max(amount, 0.001f);
        float n = turbulence(float2(input.tex.x * 16.0f + 0.6f * sin(time + up * 4.0f), up * 4.5f - time * 3.2f));
        // separate tongues: the noise breaks them apart, and the root is faint so the badge shows through
        float body = (n - 0.5f) * 2.2f + 0.7f - 1.1f * up / height;
        float edge = smoothstep(0.0f, 0.12f, input.tex.x) * smoothstep(0.0f, 0.12f, 1.0f - input.tex.x);
        float alpha = smoothstep(0.0f, 0.3f, body) * edge * smoothstep(0.0f, 0.4f, up) * step(0.01f, amount);
        clip(alpha - 0.001f);
        return float4(lerp(ramp(up / height, purple), 1.0f, burst * 0.4f), alpha * 0.9f);
    }

    float cover = ShaderTexture.Sample(SampleType, input.tex).a;
    clip(cover - 0.001f);
    if (input.color.a < 253.5f / 255.0f)
    {
        // five or so tiles up a capital, whatever the size on screen
        float tall = max(bottom - top, 1.0f);
        float size = tall / 6.0f * length(ddx(input.screenPosition.xy)) / max(length(ddx(input.local)), 0.001f);
        return float4(mosaic(input.screenPosition.xy, max(size, 3.0f)), cover);
    }
    float up = saturate((bottom - input.local.y) / max(bottom - top, 1.0f));
    float2 at = float2(input.local.x * 0.08f, input.local.y * 0.07f + time * 2.8f);
    float n = turbulence(at);
    // the line the fire has climbed to, ragged and restless
    float level = amount * 1.15f + (n - 0.5f) * 0.45f;
    float burning = smoothstep(up - 0.04f, up + 0.04f, level) * step(0.005f, amount);
    float3 fire = ramp(up / max(amount, 0.3f) + (turbulence(at * 1.7f + 3.0f) - 0.55f) * 0.9f, purple);
    float3 color = lerp(float3(0.93f, 0.91f, 0.87f), fire, burning);
    color = lerp(color, 1.0f, burst);
    return float4(color, cover);
}
