// The raid's final image: a grade per chapter, vignette, film grain, and on impacts a split of the colours.
// Driven by scripts/post.lua through CameraComponent:setPostProcessing.
#include "../../../rootex/core/renderer/shaders/register_locations_pixel_shader.h"

Texture2D Source : register(t0);

cbuffer Grade : register(b0)
{
    float style; // chapter, 1 to 4
    float combat; // 0 to 1
    float impact; // 0 to 1, decaying after a blow
    float grain;
};

cbuffer PerFrame : register(CUSTOM_PER_FRAME_PS_HLSL)
{
    float timeMs;
    float deltaTimeMs;
    float2 resolution;
    float2 mouse;
};

struct PixelInputType
{
    float4 position : SV_POSITION;
    float2 tex : TEXCOORD;
};

float4 main(PixelInputType input) : SV_TARGET
{
    int3 pixel = int3(input.position.xy, 0);
    float2 fromCentre = input.tex - 0.5f;
    float radius = dot(fromCentre, fromCentre);
    float3 color = Source.Load(pixel).rgb;

    // Grows towards the edges, so that whoever stands in the middle stays sharp
    float split = radius * (combat * 6.0f + impact * 34.0f);
    if (split > 0.4f)
    {
        int3 shift = int3(round(fromCentre / max(length(fromCentre), 1e-4f) * split), 0);
        color.r = Source.Load(pixel + shift).r;
        color.b = Source.Load(pixel - shift).b;
    }

    // Shadows and highlights of each chapter: moonlit teal and lamp gold, amber and plum,
    // ash and ember, the Diamond's violet and ice
    float3 shadows = float3(0.0f, 0.012f, 0.040f);
    float3 highlights = float3(1.08f, 1.01f, 0.92f);
    float saturation = 1.08f;
    if (style > 1.5f && style < 2.5f)
    {
        shadows = float3(0.026f, 0.004f, 0.034f);
        highlights = float3(1.07f, 0.99f, 0.88f);
        saturation = 0.98f;
    }
    else if (style > 2.5f && style < 3.5f)
    {
        shadows = float3(0.032f, 0.012f, 0.014f);
        highlights = float3(1.06f, 0.98f, 0.93f);
        saturation = 0.88f;
    }
    else if (style > 3.5f)
    {
        shadows = float3(0.022f, 0.0f, 0.055f);
        highlights = float3(0.97f, 0.99f, 1.12f);
        saturation = 1.0f;
    }

    // The scene is HDR: stacked additive effects go far past 1 (or to infinity), where the contrast
    // curve below turns negative and leaves black or wrongly coloured holes. Roll them off to white instead
    color = min(max(color, 0.0f), 64.0f);
    float peak = max(color.r, max(color.g, color.b));
    if (peak > 1.0f)
    {
        color = lerp(color / peak, 1.0f, saturate((peak - 1.0f) * 0.25f));
    }

    float luma = dot(color, float3(0.299f, 0.587f, 0.114f));
    color = max(lerp(luma.xxx, color, saturation + combat * 0.06f), 0.0f);
    color = lerp(color, color * color * (3.0f - 2.0f * color), 0.32f + combat * 0.22f);
    color *= lerp(float3(1.0f, 1.0f, 1.0f), highlights, smoothstep(0.2f, 0.9f, luma));
    color += shadows * (1.0f - smoothstep(0.0f, 0.5f, luma));

    float edge = smoothstep(0.10f, 0.55f, radius);
    color *= 1.0f - edge * (0.52f + combat * 0.22f);
    color += float3(0.30f, 0.02f, 0.05f) * edge * impact;

    float speckle = frac(sin(dot(input.position.xy + frac(timeMs * 0.0137f) * 917.0f, float2(12.9898f, 78.233f))) * 43758.5453f) - 0.5f;
    color += speckle * (grain + combat * 0.012f + impact * 0.07f) * (1.0f - 0.6f * luma);

    return float4(saturate(color), 1.0f);
}
