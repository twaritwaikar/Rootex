// A model drawn as an inked cut-out of card: flat tones, printed dots, hatching and paper grain.
// Everything is laid out in the model's own texture space, so nothing swims as it moves. The material's
// inkShadow is the colour the shade is printed in, and its rim colour the light along the outline.
#include "register_locations_pixel_shader.h"
#include "light.hlsli"
#include "basic_material.hlsli"

Texture2D ShaderTexture : register(DIFFUSE_PS_HLSL);
SamplerState SampleType : register(SAMPLER_PS_HLSL);

cbuffer CBuf : register(PER_OBJECT_PS_HLSL)
{
    BasicMaterial material;
};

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

static const float3 INK = float3(0.059f, 0.047f, 0.063f);

float Hash(float2 p)
{
    p = frac(p * float2(0.1031f, 0.1030f));
    p += dot(p, p.yx + 33.33f);
    return frac((p.x + p.y) * p.x);
}

float Noise(float2 p)
{
    float2 i = floor(p);
    float2 f = frac(p);
    f = f * f * (3.0f - 2.0f * f);
    return lerp(lerp(Hash(i), Hash(i + float2(1, 0)), f.x), lerp(Hash(i + float2(0, 1)), Hash(i + float2(1, 1)), f.x), f.y);
}

// Strokes `spacing` apart in the value `along`, `width` of each gap inked
float Strokes(float along, float spacing, float width)
{
    float d = abs(frac(along / spacing) - 0.5f) * 2.0f;
    float pixel = max(fwidth(along / spacing) * 2.0f, 0.001f);
    return saturate((width - d) / pixel + 0.5f);
}

float4 main(PixelInputType input) : SV_TARGET
{
    float2 uv = input.tex;
    float3 paint = ShaderTexture.Sample(SampleType, uv).rgb * material.color.rgb;
    float3 N = normalize(input.normal);
    float3 toEye = normalize(cameraPos - input.worldPosition.xyz);
    float facing = saturate(dot(N, toEye));

    // Lit from above the eye, however the arm is turned in the room
    float3 key = normalize(toEye + float3(0.0f, 0.9f, 0.0f));
    float lit = dot(N, key) * 0.5f + 0.5f + (Noise(uv * 90.0f) - 0.5f) * 0.12f;
    float shade = 1.0f - smoothstep(0.66f, 0.72f, lit);
    float deep = 1.0f - smoothstep(0.42f, 0.48f, lit);

    float3 shadow = lerp(paint * 0.35f, material.inkShadow.rgb, 0.55f);
    float3 color = lerp(paint, lerp(paint, shadow, 0.6f), shade);
    color = lerp(color, shadow, deep);

    // Printed dots, fatter in the shade
    float2 turned = float2(uv.x * 0.91f + uv.y * 0.41f, uv.y * 0.91f - uv.x * 0.41f) / 0.0085f;
    float radius = lerp(0.16f, 0.40f, saturate(1.0f - lit + 0.15f));
    float away = length(frac(turned) - 0.5f);
    float dots = saturate((radius - away) / max(fwidth(turned.x), 0.001f) + 0.5f);
    color = lerp(color, shadow * 0.55f, dots * (0.2f + 0.45f * shade));

    // A pen's hatching round the forms, crossed where the shade is deepest; the strokes break and waver
    float waver = (Noise(uv * 140.0f) - 0.5f) * 0.004f;
    float broken = smoothstep(0.25f, 0.55f, Noise(uv * float2(60.0f, 25.0f)));
    float first = Strokes(uv.y + uv.x * 0.4f + waver, 0.0085f, 0.22f + 0.2f * deep);
    float second = Strokes(uv.x - uv.y * 0.55f + waver, 0.0085f, 0.3f);
    float ink = max(first * max(shade * broken, deep), second * deep * broken);
    // and a heavy edge where the form turns away
    ink = max(ink, 1.0f - smoothstep(0.16f, 0.3f, facing + (Noise(uv * 220.0f) - 0.5f) * 0.12f));
    color = lerp(color, INK, ink * 0.9f);

    // Card: fibres and soft blotches
    float grain = (Noise(uv * 620.0f) - 0.5f) * 0.2f + (Noise(uv * 45.0f) - 0.5f) * 0.2f;
    color *= 1.0f + grain;
    color += material.rimColor.rgb * material.rimColor.a * pow(1.0f - facing, 2.0f) * (1.0f - ink);

    return float4(saturate(color), 1.0f);
}
