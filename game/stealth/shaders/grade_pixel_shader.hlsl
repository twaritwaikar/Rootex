// The game's final image. A stylisation pass which makes the 3D world read as the collages of the
// opening cinematic (ink outlines, posterised tones, halftone and hatching in the shadows, pale torn
// rims around characters, paper), then a grade per chapter, vignette, grain and impacts.
// Driven by scripts/post.lua through CameraComponent:setPostProcessing.
#include "../../../rootex/core/renderer/shaders/register_locations_pixel_shader.h"

Texture2D Source : register(t0);
Texture2D<float> Depth : register(t1);
Texture2D<uint2> Stencil : register(t2); // g is 2 where an animated character was drawn

cbuffer Grade : register(b0)
{
    float style; // chapter, 1 to 4
    float combat; // 0 to 1
    float impact; // 0 to 1, decaying after a blow
    float grain;
    float2 projectionScale;
    float nearPlane;
    float farPlane;
    float stylise; // 0 to 1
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

static const float3 INK = float3(0.016f, 0.010f, 0.018f);
static const float3 BONE = float3(0.86f, 0.80f, 0.68f);

float Random(float2 p)
{
    return frac(sin(dot(p, float2(12.9898f, 78.233f))) * 43758.5453f);
}

float Noise(float2 p)
{
    float2 i = floor(p);
    float2 f = frac(p);
    f = f * f * (3.0f - 2.0f * f);
    return lerp(lerp(Random(i), Random(i + float2(1, 0)), f.x), lerp(Random(i + float2(0, 1)), Random(i + float2(1, 1)), f.x), f.y);
}

int2 Clamped(int2 p)
{
    return clamp(p, int2(0, 0), int2(resolution) - 1);
}

// Distance along the view direction
float Distance(int2 p)
{
    float d = Depth.Load(int3(Clamped(p), 0));
    return nearPlane * farPlane / (farPlane - d * (farPlane - nearPlane));
}

bool IsCharacter(int2 p)
{
    return Stencil.Load(int3(Clamped(p), 0)).g >= 2;
}

// The first person arms, which come already drawn
bool IsDrawn(int2 p)
{
    return Stencil.Load(int3(Clamped(p), 0)).g == 3;
}

float3 ViewPosition(int2 p)
{
    float z = Distance(p);
    float2 ndc = (float2(p) + 0.5f) / resolution * float2(2.0f, -2.0f) + float2(-1.0f, 1.0f);
    return float3(ndc / projectionScale * z, -z);
}

float3 ViewNormal(int2 p)
{
    float3 centre = ViewPosition(p);
    float3 right = ViewPosition(p + int2(1, 0)) - centre;
    float3 left = centre - ViewPosition(p - int2(1, 0));
    float3 down = ViewPosition(p + int2(0, 1)) - centre;
    float3 up = centre - ViewPosition(p - int2(0, 1));
    float3 across = abs(right.z) < abs(left.z) ? right : left;
    float3 along = abs(down.z) < abs(up.z) ? down : up;
    return normalize(cross(along, across));
}

// The brush: silhouettes from depth, creases from the normals which the depth implies
float InkLines(int2 p, int width)
{
    // 1 / distance changes linearly across a flat surface, so only its bends and jumps remain
    float w = 1.0f / Distance(p);
    float bend = abs(1.0f / Distance(p + int2(width, 0)) + 1.0f / Distance(p - int2(width, 0)) - 2.0f * w)
        + abs(1.0f / Distance(p + int2(0, width)) + 1.0f / Distance(p - int2(0, width)) - 2.0f * w);
    float silhouette = smoothstep(0.025f, 0.09f, bend / w);

    float crease = 0.0f;
    float z = 1.0f / w;
    if (z < 30.0f)
    {
        float turn = 2.0f - dot(ViewNormal(p - int2(width, 0)), ViewNormal(p + int2(width, 0)))
            - dot(ViewNormal(p - int2(0, width)), ViewNormal(p + int2(0, width)));
        crease = smoothstep(0.35f, 0.8f, turn) * (1.0f - smoothstep(16.0f, 30.0f, z));
    }
    return max(silhouette, crease * 0.75f) * (1.0f - 0.7f * smoothstep(20.0f, 55.0f, z));
}

float3 Collage(float3 color, float2 position, bool character)
{
    int2 p = int2(position);
    float scale = max(resolution.y / 760.0f, 0.75f);
    float luma = dot(color, float3(0.299f, 0.587f, 0.114f));

    // The arms are cut from card like the opening's figures: a torn pale edge, a shadow thrown on what
    // lies behind, and a brush line. Their own shader has drawn the rest
    const int2 around[8] = { int2(1, 0), int2(-1, 0), int2(0, 1), int2(0, -1), int2(1, 1), int2(-1, 1), int2(1, -1), int2(-1, -1) };
    int2 throws = int2(round(float2(8.0f, 11.0f) * scale));
    int border = max(int((3.0f + 3.5f * Noise(position / 7.0f) + 1.5f * Noise(position / 2.5f)) * scale), 1);
    if (IsDrawn(p))
    {
        // where one finger lies over another it shades it, as layers of card do
        int2 from = p - throws / 2;
        if (IsDrawn(from) && Distance(from) < Distance(p) * 0.985f)
        {
            color *= 0.55f;
        }
        int w = max(int(1.6f * scale + 0.5f), 2);
        float outside = 0.0f;
        [unroll] for (int i = 0; i < 4; i++)
        {
            outside = max(outside, IsDrawn(p + around[i] * w) ? 0.0f : 1.0f);
        }
        return lerp(color, INK, max(outside, InkLines(p, max(w / 2, 1))));
    }
    float rim = 0.0f;
    [unroll] for (int i = 0; i < 8; i++)
    {
        rim = max(rim, IsDrawn(p + around[i] * (i < 4 ? border : max(border * 7 / 10, 1))) ? 1.0f : 0.0f);
    }
    if (rim > 0.0f)
    {
        float fibre = Noise(position / (1.6f * scale)) - 0.5f;
        return BONE * (0.86f + fibre * 0.22f);
    }
    float thrown = IsDrawn(p - throws) ? 0.45f : 1.0f;
    color *= thrown;
    luma *= thrown;

    // Posterised tones, like a few sheets of coloured paper. Steps are even to the eye, and soft edged
    float tone = sqrt(saturate(luma)) * 7.0f + (Noise(position / (3.0f * scale)) - 0.5f) * 0.35f;
    float stepped = (floor(tone) + smoothstep(0.38f, 0.62f, frac(tone))) / 7.0f;
    stepped *= stepped;
    float lift = min(stepped / max(luma, 1e-4f), 1.6f);
    color *= lerp(1.0f, lift, (character ? 0.2f : 0.75f) * step(luma, 1.0f));
    luma = dot(color, float3(0.299f, 0.587f, 0.114f));

    float strength = character ? 0.2f : 1.0f;

    // Halftone: the deeper the shadow, the fatter the dots
    float cell = 6.0f * scale;
    float2 turned = float2(position.x * 0.91f + position.y * 0.41f, position.y * 0.91f - position.x * 0.41f);
    float2 dotAt = fmod(turned + 4096.0f, cell) - cell * 0.5f;
    float shade = 1.0f - smoothstep(0.015f, 0.22f, luma);
    float dots = saturate(cell * 0.52f * shade - length(dotAt) + 0.5f);
    color = lerp(color, color * 0.35f, dots * 0.8f * strength);
    // Where it is nearly black, the paper's own print shows instead
    float empty = 1.0f - smoothstep(0.004f, 0.03f, luma);
    color += float3(0.020f, 0.010f, 0.022f) * saturate(cell * 0.24f - length(dotAt) + 0.5f) * empty * strength;

    // Cross strokes through the middle shadows
    float stroke = 7.0f * scale;
    float wobble = Noise(position / 23.0f) * 3.0f;
    float line1 = saturate(1.1f * scale - abs(fmod(position.x + position.y + wobble + 4096.0f, stroke) - stroke * 0.5f));
    float band = smoothstep(0.012f, 0.04f, luma) * (1.0f - smoothstep(0.07f, 0.16f, luma));
    float patch = smoothstep(0.42f, 0.62f, Noise(position / (90.0f * scale)));
    color *= 1.0f - line1 * band * patch * 0.55f * strength;

    // A pale torn edge around whoever stands in the world, as if cut out and laid on it
    if (!character)
    {
        float reach = (2.0f + 2.0f * Noise(position / 5.0f)) * scale;
        int r = max(int(reach + 0.5f), 1);
        float here = Distance(p);
        const int2 around[8] = { int2(1, 0), int2(-1, 0), int2(0, 1), int2(0, -1), int2(1, 1), int2(-1, 1), int2(1, -1), int2(-1, -1) };
        float rim = 0.0f;
        [unroll] for (int i = 0; i < 8; i++)
        {
            int2 q = p + around[i] * r;
            if (IsCharacter(q) && Distance(q) < here + 0.1f)
            {
                rim = 1.0f;
            }
        }
        color = lerp(color, BONE * 0.55f, rim * 0.75f);
    }

    int width = max(int(scale + 0.5f), 1);
    // A hand held brush wanders a little
    int2 shake = int2(round((float2(Noise(position / 11.0f), Noise(position / 11.0f + 37.0f)) - 0.5f) * 2.0f * scale));
    float ink = InkLines(p + (character ? int2(0, 0) : shake), width);
    color = lerp(color, INK, ink * (character ? 0.85f : 0.92f));
    // Characters are inked around the outside too, over the pale edge
    if (character && (!IsCharacter(p + int2(width + 1, 0)) || !IsCharacter(p - int2(width + 1, 0))
        || !IsCharacter(p + int2(0, width + 1)) || !IsCharacter(p - int2(0, width + 1))))
    {
        color = lerp(color, INK, 0.8f);
    }

    // Paper: fibres and soft blotches, still on the screen like the sheet the picture is glued to
    float fibre = Noise(position / (1.6f * scale)) - 0.5f;
    float blotch = Noise(position / (70.0f * scale)) - 0.5f;
    color *= 1.0f + (fibre * 0.22f + blotch * 0.16f) * (character ? 0.35f : 1.0f);
    color += max(fibre, 0.0f) * float3(0.020f, 0.016f, 0.012f);
    return color;
}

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

    // Shadows and highlights of each chapter: plum and lamp amber, wine and amber,
    // ash and rose, the Diamond's violet and ice
    float3 shadows = float3(0.016f, 0.004f, 0.020f);
    float3 highlights = float3(1.10f, 1.00f, 0.88f);
    float saturation = 1.10f;
    if (style > 1.5f && style < 2.5f)
    {
        shadows = float3(0.026f, 0.002f, 0.018f);
        highlights = float3(1.09f, 0.98f, 0.86f);
        saturation = 1.02f;
    }
    else if (style > 2.5f && style < 3.5f)
    {
        shadows = float3(0.030f, 0.006f, 0.010f);
        highlights = float3(1.10f, 0.95f, 0.90f);
        saturation = 0.98f;
    }
    else if (style > 3.5f)
    {
        shadows = float3(0.022f, 0.0f, 0.040f);
        highlights = float3(1.02f, 0.96f, 1.08f);
        saturation = 1.04f;
    }

    // The scene is HDR: stacked additive effects go far past 1 (or to infinity), where the contrast
    // curve below turns negative and leaves black or wrongly coloured holes. Roll them off to white instead
    color = min(max(color, 0.0f), 64.0f);
    float peak = max(color.r, max(color.g, color.b));
    if (peak > 1.0f)
    {
        color = lerp(color / peak, 1.0f, saturate((peak - 1.0f) * 0.25f));
    }

    if (stylise > 0.0f)
    {
        color = lerp(color, max(Collage(color, input.position.xy, IsCharacter(pixel.xy)), 0.0f), stylise);
    }

    float luma = dot(color, float3(0.299f, 0.587f, 0.114f));
    color = max(lerp(luma.xxx, color, saturation + combat * 0.06f), 0.0f);
    color = lerp(color, color * color * (3.0f - 2.0f * color), 0.28f + combat * 0.22f);
    color *= lerp(float3(1.0f, 1.0f, 1.0f), highlights, smoothstep(0.2f, 0.9f, luma));
    color += shadows * (1.0f - smoothstep(0.0f, 0.5f, luma));

    float edge = smoothstep(0.10f, 0.55f, radius);
    color *= 1.0f - edge * (0.52f + combat * 0.22f);
    color += float3(0.30f, 0.02f, 0.05f) * edge * impact;

    float speckle = Random(input.position.xy + frac(timeMs * 0.0137f) * 917.0f) - 0.5f;
    color += speckle * (grain + combat * 0.012f + impact * 0.07f) * (1.0f - 0.6f * luma);

    return float4(saturate(color), 1.0f);
}
