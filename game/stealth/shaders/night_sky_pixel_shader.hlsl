// The night sky of the raid: gradient, stars, a band of nebula, a ringed giant and two small worlds.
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
static const float3 HORIZON = float3(0.135f, 0.118f, 0.255f);
static const float3 ZENITH = float3(0.022f, 0.026f, 0.080f);
static const float3 SUN = float3(-0.80f, 0.36f, 0.48f);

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

float fbm(float3 p)
{
    float total = 0.0f, weight = 0.5f;
    [unroll] for (int i = 0; i < 5; i++)
    {
        total += noise(p) * weight;
        p = p * 2.03f + 7.1f;
        weight *= 0.5f;
    }
    return total;
}

// One layer of stars in the cells of a cube's faces, which keeps their density even
float3 stars(float3 d, float density, float keep, float size)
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
    float distancePixels = length(g - cell - at) / max(length(fwidth(g)) * 0.7f, 1e-5f);
    float core = saturate(size - distancePixels + 0.5f);
    float halo = exp(-distancePixels * distancePixels / (size * size * 5.0f)) * 0.3f;
    float kind = hash(float3(cell, face + 37));
    float3 tint = kind < 0.25f ? float3(1.0f, 0.82f, 0.66f) : (kind < 0.6f ? float3(0.72f, 0.82f, 1.0f) : float3(1.0f, 0.98f, 0.95f));
    float twinkle = 0.82f + 0.18f * sin(timeMs * 0.002f * (1.0f + kind * 2.0f) + kind * 40.0f);
    float brightness = 0.35f + 0.65f * (chance - keep) / (1.0f - keep);
    return tint * (core + halo) * brightness * twinkle;
}

// Draws a world of angular radius `radius` over `color`
float3 planet(float3 color, float3 d, float3 centre, float radius, float3 dayside, float3 bandside, float banding, float3 air, float rings)
{
    float3 c = normalize(centre);
    float3 right = normalize(cross(c, float3(0, 1, 0)));
    float3 up = cross(right, c);
    if (dot(d, c) <= 0.0f)
    {
        return color;
    }
    float2 p = float2(dot(d, right), dot(d, up)) / (dot(d, c) * radius);
    float r = length(p);
    float pixel = max(length(fwidth(p)), 1e-5f);

    float3 light = float3(dot(SUN, right), dot(SUN, up), -dot(SUN, c));
    light = normalize(light + float3(0.0f, 0.0f, 0.35f));

    // Atmosphere spilling past the limb
    float lit = saturate(dot(float3(p / max(r, 1e-4f), 0.0f), light) * 0.6f + 0.55f);
    color += air * exp(-max(r - 1.0f, 0.0f) * 9.0f) * 0.55f * lit * step(1.0f, r);

    if (r < 1.0f + pixel)
    {
        float3 n = float3(p, sqrt(saturate(1.0f - r * r)));
        // The axis leans with the rings
        float2 leaning = float2(n.x * 0.94f + n.y * 0.342f, n.y * 0.94f - n.x * 0.342f);
        float swirl = fbm(float3(leaning.x * 2.5f, leaning.y * 7.0f, n.z * 2.5f));
        float bands = 0.5f + 0.5f * sin(leaning.y * 17.0f + swirl * 5.0f);
        float3 surface = lerp(dayside, bandside, bands * banding);
        surface *= 0.68f + 0.65f * fbm(n * 6.0f + centre * 9.0f);
        float craters = smoothstep(0.6f, 0.68f, noise(n * 7.0f + centre * 3.0f));
        surface *= 1.0f - craters * (1.0f - banding) * 0.3f;
        float diffuse = smoothstep(-0.15f, 0.75f, dot(n, light));
        float3 body = surface * (0.035f + diffuse) + air * pow(1.0f - n.z, 3.0f) * (0.25f + diffuse);
        // The dark side still hides the stars but takes on the sky around it
        body += color * 0.18f * (1.0f - diffuse);
        color = lerp(color, body, saturate((1.0f - r) / pixel + 0.5f));
    }

    if (rings > 0.0f)
    {
        float2 q = float2(p.x * 0.94f + p.y * 0.342f, (p.y * 0.94f - p.x * 0.342f) / 0.27f);
        float ring = length(q);
        float band = smoothstep(1.3f, 1.42f, ring) * smoothstep(2.35f, 2.2f, ring);
        if (band > 0.0f && (q.y < 0.0f || r > 1.0f))
        {
            float grooves = 0.55f + 0.45f * noise(float3(ring * 16.0f, 0.5f, 0.5f));
            grooves *= 1.0f - 0.8f * smoothstep(0.05f, 0.0f, abs(ring - 1.86f));
            float shadow = (q.y > 0.0f && p.x > 0.0f) ? 0.35f + 0.65f * smoothstep(0.9f, 1.3f, r) : 1.0f;
            float3 dust = lerp(float3(0.72f, 0.56f, 0.46f), float3(0.45f, 0.48f, 0.72f), saturate(ring - 1.4f));
            color = lerp(color, dust * grooves * shadow, band * grooves * 0.85f);
        }
    }
    return color;
}

float4 main(PixelInputType input) : SV_TARGET
{
    float3 d = normalize(input.texCoord);
    float up = saturate(d.y);

    float3 color = lerp(HORIZON, ZENITH, pow(up, 0.45f));

    // The galaxy: a band around a tilted great circle, with clouds and dark lanes
    float3 pole = normalize(float3(0.55f, 0.62f, 0.56f));
    float across = dot(d, pole);
    float band = exp(-across * across * 11.0f);
    float cloud = fbm(d * 4.0f);
    float fine = fbm(d * 11.0f + 3.0f);
    float lanes = smoothstep(0.42f, 0.68f, fbm(d * 7.0f + 19.0f)) * exp(-across * across * 40.0f);
    float mist = band * smoothstep(0.3f, 0.75f, cloud * 0.7f + fine * 0.5f) * (1.0f - 0.7f * lanes);
    color += lerp(float3(0.10f, 0.07f, 0.24f), float3(0.30f, 0.20f, 0.36f), fine) * mist * 0.85f;

    // Two coloured nebulae, used sparingly
    float teal = pow(saturate(dot(d, normalize(float3(-0.62f, 0.42f, -0.66f)))), 9.0f);
    float rose = pow(saturate(dot(d, normalize(float3(0.75f, 0.30f, -0.58f)))), 14.0f);
    color += float3(0.02f, 0.20f, 0.22f) * teal * smoothstep(0.35f, 0.8f, fbm(d * 6.0f + 41.0f)) * 1.4f;
    color += float3(0.28f, 0.06f, 0.14f) * rose * smoothstep(0.35f, 0.8f, fbm(d * 7.0f + 57.0f)) * 1.2f;

    float3 starlight = stars(d, 26.0f, 0.90f, 1.7f) + stars(d, 70.0f, 0.93f, 1.0f) * 0.75f
        + stars(d, 160.0f, 0.96f - band * 0.09f, 0.75f) * 0.5f;
    color += starlight * smoothstep(-0.02f, 0.12f, d.y) * (1.0f - 0.6f * lanes);

    color = planet(color, d, float3(0.30f, 0.30f, -0.91f), 0.135f,
        float3(0.80f, 0.55f, 0.46f), float3(0.42f, 0.27f, 0.50f), 1.0f, float3(0.45f, 0.36f, 0.75f), 1.0f);
    color = planet(color, d, float3(-0.46f, 0.43f, -0.78f), 0.046f,
        float3(0.60f, 0.80f, 0.86f), float3(0.40f, 0.55f, 0.70f), 0.0f, float3(0.16f, 0.55f, 0.62f), 0.0f);
    color = planet(color, d, float3(-0.70f, 0.22f, 0.68f), 0.075f,
        float3(0.72f, 0.36f, 0.30f), float3(0.45f, 0.18f, 0.22f), 0.6f, float3(0.55f, 0.20f, 0.22f), 0.0f);

    // Haze along the horizon
    color = lerp(color, HORIZON, exp(-max(d.y, 0.0f) * 14.0f) * 0.85f);
    return float4(color, 1.0f);
}
