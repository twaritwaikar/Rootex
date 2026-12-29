// The night sky as a paper collage: torn bands of dark sheets, a great cut-out moon, a ringed world,
// spark shaped stars and the island's ridges and towers cut from black card.
// Drawn from the view direction alone, so it is sharp at any resolution.
#include "../../../rootex/core/renderer/shaders/register_locations_pixel_shader.h"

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
    float3 texCoord : TEXCOORD0;
};

// The horizon is also the colour distant scenery fades into (tools/build_level.py, HORIZON)
static const float3 HORIZON = float3(0.085f, 0.040f, 0.075f);
static const float3 ZENITH = float3(0.012f, 0.008f, 0.018f);
static const float3 BONE = float3(0.80f, 0.73f, 0.60f);
static const float3 AMBER = float3(1.0f, 0.62f, 0.16f);
static const float3 ROSE = float3(0.82f, 0.18f, 0.30f);
static const float3 INK = float3(0.010f, 0.007f, 0.012f);

float hash(float3 p)
{
    p = frac(p * 0.3183099f + float3(0.1f, 0.2f, 0.3f));
    p *= 17.0f;
    return frac(p.x * p.y * p.z * (p.x + p.y + p.z));
}

float noise(float3 p)
{
    float3 i = floor(p);
    float3 f = frac(p);
    f = f * f * (3.0f - 2.0f * f);
    return lerp(lerp(lerp(hash(i), hash(i + float3(1, 0, 0)), f.x), lerp(hash(i + float3(0, 1, 0)), hash(i + float3(1, 1, 0)), f.x), f.y),
        lerp(lerp(hash(i + float3(0, 0, 1)), hash(i + float3(1, 0, 1)), f.x), lerp(hash(i + float3(0, 1, 1)), hash(i + float3(1, 1, 1)), f.x), f.y), f.z);
}

// The ragged wobble of a torn edge
float tear(float3 d, float seed)
{
    return (noise(d * 23.0f + seed) - 0.5f) * 0.6f + (noise(d * 90.0f + seed) - 0.5f) * 0.25f
        + (noise(d * 260.0f + seed) - 0.5f) * 0.12f;
}

float halftone(float2 at, float cell, float size)
{
    float2 turned = float2(at.x * 0.91f + at.y * 0.41f, at.y * 0.91f - at.x * 0.41f) / cell;
    float away = length(frac(turned) - 0.5f);
    float pixel = max(fwidth(turned.x), 1e-4f);
    return saturate((size - away) / pixel + 0.5f);
}

// A cut-out world with a shadow, a torn pale rim and printed shading. p is in radii
float3 disc(float3 color, float2 p, float3 d, float3 face, float3 print, float seed)
{
    float wob = tear(d, seed) * 0.09f;
    float r = length(p) + wob;
    float pixel = max(fwidth(length(p)), 1e-4f);
    float shadow = length(p - float2(0.10f, -0.14f)) + wob;
    color = lerp(color, INK, saturate((1.08f - shadow) / 0.08f) * 0.7f);
    color = lerp(color, BONE, saturate((1.06f - r) / pixel + 0.5f));
    float inside = saturate((0.99f - r + tear(d, seed + 5.0f) * 0.05f) / pixel + 0.5f);
    float dark = saturate(dot(p, float2(0.8f, -0.55f)) * 0.75f + 0.25f);
    float3 surface = lerp(face, print, halftone(p * 100.0f, 9.0f, dark * 0.66f));
    surface = lerp(surface, print, smoothstep(0.62f, 0.64f, noise(float3(p * 3.0f, seed))) * 0.55f);
    surface *= 0.86f + 0.28f * noise(float3(p * 40.0f, seed));
    return lerp(color, surface, inside);
}

bool frameOf(float3 d, float3 centre, float radius, out float2 p)
{
    float3 c = normalize(centre);
    float3 right = normalize(cross(c, float3(0, 1, 0)));
    float3 up = cross(right, c);
    p = float2(dot(d, right), dot(d, up)) / (max(dot(d, c), 1e-3f) * radius);
    return dot(d, c) > 0.5f;
}

// Cut four pointed sparks in the cells of a cube's faces
float sparks(float3 d, float density, float keep, float size)
{
    float3 a = abs(d);
    float face;
    float2 uv;
    if (a.x >= a.y && a.x >= a.z)
    {
        uv = d.yz / a.x;
        face = d.x > 0 ? 1 : 2;
    }
    else if (a.y >= a.z)
    {
        uv = d.xz / a.y;
        face = d.y > 0 ? 3 : 4;
    }
    else
    {
        uv = d.xy / a.z;
        face = d.z > 0 ? 5 : 6;
    }
    float2 g = uv * density;
    float2 cell = floor(g);
    float chance = hash(float3(cell, face));
    if (chance < keep)
    {
        return 0.0f;
    }
    float2 at = float2(hash(float3(cell, face + 11)), hash(float3(cell, face + 23))) * 0.6f + 0.2f;
    float2 q = abs(g - cell - at);
    float twinkle = 0.85f + 0.15f * sin(timeMs * 0.003f + chance * 90.0f);
    float shape = pow(q.x, 0.55f) + pow(q.y, 0.55f);
    float pixel = max(length(fwidth(g)), 1e-4f);
    return saturate((pow(size * twinkle, 0.55f) - shape) / pixel * 0.35f + 0.5f);
}

// One ridge of the island: black card with a torn pale crest
float3 ridge(float3 color, float3 d, float2 around, float height, float spikes, float3 card, float crest, float seed)
{
    float3 at = float3(around * spikes, seed);
    float top = height * (0.35f + 1.3f * noise(at)) + height * 0.5f * abs(noise(at * 2.7f) - 0.5f);
    // Towers and dead spires standing on the ridge
    float column = noise(float3(around * 17.0f, seed + 9.0f));
    float tower = smoothstep(0.73f, 0.735f, column);
    top += tower * height * (1.1f + 1.4f * smoothstep(0.73f, 0.86f, column));
    top += tear(d, seed) * 0.022f;
    float pixel = max(fwidth(d.y), 1e-5f);
    color = lerp(color, BONE * crest, saturate((top + 0.006f - d.y) / pixel + 0.5f));
    float3 face = card * (0.82f + 0.36f * noise(d * 130.0f + seed));
    face = lerp(face, INK, halftone(float2(atan2(d.x, d.z), d.y) * 100.0f, 1.3f, saturate((top - d.y) * 4.0f) * 0.62f));
    return lerp(color, face, saturate((top - d.y) / pixel + 0.5f));
}

float4 main(PixelInputType input) : SV_TARGET
{
    float3 d = normalize(input.texCoord);
    float up = saturate(d.y);
    float azimuth = atan2(d.x, d.z);
    float2 around = float2(d.x, d.z) / max(length(float2(d.x, d.z)), 1e-4f);
    float2 printAt = float2(azimuth * (1.0f - up * 0.5f), d.y) * 100.0f;

    // Sheets of darkening paper laid one over the other, each with a torn lower edge
    float3 sheets[5] = { float3(0.090f, 0.030f, 0.068f), float3(0.060f, 0.022f, 0.060f), float3(0.036f, 0.018f, 0.048f),
        float3(0.022f, 0.013f, 0.032f), ZENITH };
    float3 color = HORIZON;
    float edges[5] = { 0.05f, 0.14f, 0.27f, 0.45f, 0.68f };
    float pixel = max(fwidth(d.y), 1e-5f);
    [unroll] for (int i = 0; i < 5; i++)
    {
        float edge = edges[i] + tear(d, i * 17.0f) * 0.07f + 0.035f * sin(azimuth * (2.0f + i) + i * 2.1f);
        color = lerp(color, INK, saturate((d.y - edge + 0.018f) / 0.018f) * saturate((edge - d.y) / pixel) * 0.6f);
        color = lerp(color, color + BONE * 0.07f, saturate((d.y - edge) / pixel + 0.5f) * saturate((edge + 0.004f - d.y) / pixel));
        color = lerp(color, sheets[i], saturate((d.y - edge - 0.004f) / pixel + 0.5f));
    }
    color *= 0.88f + 0.24f * noise(d * 190.0f);
    color = lerp(color, color * 1.7f + 0.004f, halftone(printAt, 1.5f, 0.34f * smoothstep(0.45f, 0.75f, noise(d * 3.0f + 4.0f))));

    // Sunburst rays behind the moon, as on the cinematic's title sheet
    float2 p;
    if (frameOf(d, float3(0.30f, 0.33f, -0.91f), 0.15f, p))
    {
        float r = length(p);
        float rays = step(0.62f, frac(atan2(p.y, p.x) * 3.5014f + tear(d, 3.0f) * 0.1f + timeMs * 0.000012f));
        color += ROSE * 0.10f * rays * smoothstep(3.6f, 1.2f, r) * step(1.0f, r);
    }

    float stars = sparks(d, 14.0f, 0.90f, 0.16f) + sparks(d, 34.0f, 0.93f, 0.12f) * 0.7f + sparks(d, 80.0f, 0.95f, 0.14f) * 0.45f;
    color = lerp(color, BONE, saturate(stars) * smoothstep(0.02f, 0.14f, d.y));

    if (frameOf(d, float3(0.30f, 0.33f, -0.91f), 0.15f, p))
    {
        color = disc(color, p, d, float3(0.86f, 0.72f, 0.48f), float3(0.42f, 0.14f, 0.20f), 2.0f);
    }
    if (frameOf(d, float3(-0.58f, 0.46f, -0.67f), 0.055f, p))
    {
        color = disc(color, p, d, ROSE, float3(0.18f, 0.04f, 0.14f), 7.0f);
        // Its ring, a strip of amber card passing in front below and behind above
        float2 q = float2(p.x * 0.94f + p.y * 0.342f, (p.y * 0.94f - p.x * 0.342f) / 0.26f);
        float ring = length(q) + tear(d, 11.0f) * 0.1f;
        if (ring > 1.45f && ring < 2.05f && (q.y < 0.0f || length(p) > 1.08f))
        {
            color = abs(ring - 1.75f) < 0.045f ? INK : lerp(AMBER, BONE, step(1.9f, ring));
        }
    }
    if (frameOf(d, float3(-0.70f, 0.30f, 0.65f), 0.085f, p))
    {
        color = disc(color, p, d, float3(0.55f, 0.16f, 0.20f), INK, 13.0f);
    }

    color = ridge(color, d, around, 0.085f, 3.0f, float3(0.055f, 0.022f, 0.050f), 0.22f, 21.0f);
    color = ridge(color, d, around, 0.045f, 5.0f, INK, 0.16f, 47.0f);

    // Haze along the horizon
    color = lerp(color, HORIZON, exp(-max(d.y, 0.0f) * 30.0f) * 0.8f);
    return float4(color, 1.0f);
}
