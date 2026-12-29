struct PixelInput
{
    float4 position : SV_POSITION;
    float2 corner : TEXCOORD0; // -1..1
    float4 color : COLOR;
    float4 params : PARAMS; // shape, seed, age, additive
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

float4 main(PixelInput input) : SV_TARGET
{
    int shape = (int)(input.params.x + 0.5f);
    float2 p = input.corner;
    float a = 0.0f;
    float hot = 0.0f;
    float3 color = input.color.rgb;

    if (shape == 0) // ember: soft dot with a solid heart
    {
        float r = length(p);
        a = saturate(pow(saturate(1.0f - r), 2.0f) + smoothstep(0.4f, 0.25f, r));
        hot = smoothstep(0.3f, 0.0f, r) * 0.6f;
    }
    else if (shape == 1) // spark: diamond, brightest towards the leading end
    {
        float d = abs(p.x) + abs(p.y);
        a = smoothstep(1.0f, 0.6f, d) * smoothstep(-1.0f, 0.2f, p.x);
        hot = smoothstep(0.5f, 0.0f, abs(p.y)) * smoothstep(0.0f, 0.8f, p.x);
    }
    else if (shape == 2) // shard: an irregular triangle with a lit edge
    {
        float skew = frac(input.params.y * 0.137f) * 0.6f - 0.3f;
        float e1 = p.y + 0.55f;
        float e2 = 0.95f - p.y - abs(p.x - skew * (p.y + 0.55f)) * 2.0f;
        float d = min(e1, e2);
        a = smoothstep(0.0f, 0.06f, d);
        hot = smoothstep(0.22f, 0.02f, d) * step(skew, p.x);
        color *= 0.55f + 0.75f * noise(p * 2.0f + input.params.y);
    }
    else // dust: a ragged painted puff which dissolves
    {
        float n = noise(p * 2.5f + input.params.y) * 0.65f + noise(p * 6.0f - input.params.y) * 0.35f;
        float r = length(p) + (n - 0.5f) * 1.1f;
        a = smoothstep(0.9f, 0.4f, r) * smoothstep(input.params.z * 0.9f - 0.3f, input.params.z * 0.9f + 0.1f, n);
        color *= 0.6f + 0.8f * n;
    }

    a = saturate(a * input.color.a);
    clip(a - 0.004f);
    color = lerp(color, max(color, float3(1.0f, 0.95f, 0.85f)), hot);
    return float4(color * a, a * (1.0f - input.params.w));
}
