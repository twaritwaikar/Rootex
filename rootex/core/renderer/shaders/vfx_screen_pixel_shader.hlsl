cbuffer Screen : register(b0)
{
	float4 flash;
	float4 tint;
	float4 effects; // desaturate, chromatic, blur, vignette
	float4 extra;   // center, speed lines, time
};

Texture2D Source : register(t0);
SamplerState Sampler : register(s0);

float hash(float2 p)
{
	return frac(sin(dot(p, float2(127.1f, 311.7f))) * 43758.5453f);
}

float4 main(float4 position : SV_POSITION, float2 uv : TEXCOORD) : SV_TARGET
{
	float2 from = uv - extra.xy;
	float distanceSquared = dot(from, from);
	float2 split = from * effects.y * 0.045f * (0.35f + distanceSquared * 2.5f);

	float3 color = 0.0f;
	// This covers every pixel of the screen for as long as there is a vignette, so the 24 samples of
	// the blur and the colour split are only taken while either is on
	[branch]
	if (effects.y > 0.0f || effects.z > 0.0f)
	{
		const int samples = 8;
		for (int i = 0; i < samples; i++)
		{
			float s = 1.0f - effects.z * 0.12f * (float)i / (samples - 1) * saturate(distanceSquared * 6.0f);
			float2 at = extra.xy + from * s;
			color.r += Source.SampleLevel(Sampler, at + split, 0).r;
			color.g += Source.SampleLevel(Sampler, at, 0).g;
			color.b += Source.SampleLevel(Sampler, at - split, 0).b;
		}
		color /= samples;
	}
	else
	{
		color = Source.SampleLevel(Sampler, uv, 0).rgb;
	}

	float grey = dot(color, float3(0.299f, 0.587f, 0.114f));
	// Draining colour also pushes contrast, for an inked look
	float inked = saturate((grey - 0.22f) * 1.5f + 0.22f);
	color = lerp(color, float3(inked, inked, inked), effects.x);
	color = lerp(color, color * tint.rgb, tint.a);

	float edge = saturate(distanceSquared * 2.4f);
	color *= 1.0f - effects.w * edge;

	if (extra.z > 0.001f)
	{
		float angle = atan2(from.y, from.x * 1.777f) * 0.15915494f + 0.5f;
		float cell = floor(angle * 110.0f);
		float frame = floor(extra.w * 20.0f);
		float pick = hash(float2(cell, frame));
		float width = 1.0f - abs(frac(angle * 110.0f) - 0.5f) * 2.0f;
		float start = 0.3f + hash(float2(cell + 5.0f, frame)) * 0.25f;
		float reach = saturate((length(from * float2(1.777f, 1.0f)) - start) * 2.5f);
		float ink = step(0.62f, pick) * step(1.0f - reach, width) * extra.z;
		color = lerp(color, pick > 0.82f ? float3(1.0f, 1.0f, 1.0f) : float3(0.02f, 0.0f, 0.03f), saturate(ink));
	}

	color = lerp(color, flash.rgb, flash.a);
	return float4(color, 1.0f);
}
