// The parts of the image bright enough to bloom. DirectXTK's BloomExtract thresholds each channel on its own,
// which turns the glow of an orange lamp red; this judges a pixel by its brightest channel and keeps its hue.
Texture2D Source : register(t0);
SamplerState Sampler : register(s0);

cbuffer Extract : register(b0)
{
    float threshold;
    float3 padding;
};

float4 main(float4 color : COLOR0, float2 tex : TEXCOORD0) : SV_Target0
{
    // Capped, so that stacked additive effects (HDR, sometimes infinite) don't flood the screen
    float3 source = min(max(Source.Sample(Sampler, tex).rgb, 0.0f), 4.0f);
    float peak = max(source.r, max(source.g, source.b));
    float strength = saturate((peak - threshold) / max(1.0f - threshold, 0.01f));
    return float4(source / max(peak, 1.0f) * strength, 1.0f);
}
