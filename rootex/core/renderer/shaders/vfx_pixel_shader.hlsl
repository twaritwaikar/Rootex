// Procedural painterly looks for VfxSystem primitives. params = style, seed, life fraction, additive.
// Output is premultiplied: additive 1 glows, additive 0 covers what is behind.
cbuffer Frame : register(b0)
{
	matrix viewProjection;
	float time;
};

struct PixelInput
{
	float4 position : SV_POSITION;
	float2 uv : TEXCOORD0;
	float4 color : COLOR;
	float4 params : PARAMS;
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

float fbm(float2 p)
{
	return noise(p) * 0.55f + noise(p * 2.1f + 7.3f) * 0.3f + noise(p * 4.3f + 1.7f) * 0.15f;
}

float segment(float2 p, float2 a, float2 b)
{
	float2 pa = p - a, ba = b - a;
	return length(pa - ba * saturate(dot(pa, ba) / dot(ba, ba)));
}

float4 main(PixelInput input) : SV_TARGET
{
	int style = (int)(input.params.x + 0.5f);
	float seed = input.params.y;
	float life = input.params.z;
	float2 uv = input.uv;
	float2 p = uv * 2.0f - 1.0f;
	float r = length(p);
	float angle = atan2(p.y, p.x);
	float3 color = input.color.rgb;
	float a = 0.0f;
	float hot = 0.0f; // white core

	if (style == 0) // soft glow
	{
		a = pow(saturate(1.0f - r), 2.2f);
	}
	else if (style == 1) // brush stroke: u along the stroke, v across
	{
		float bristle = fbm(float2(uv.x * 3.0f + seed, uv.y * 22.0f + seed * 3.0f));
		float ragged = (fbm(float2(uv.x * 11.0f - seed, seed)) - 0.5f) * 0.35f;
		float body = smoothstep(0.0f, 0.3f, uv.y + ragged) * smoothstep(0.0f, 0.12f, 1.0f - uv.y - ragged * 0.4f);
		float dry = smoothstep(0.18f + life * 0.45f, 0.55f + life * 0.35f, bristle + uv.x * 0.45f + uv.y * 0.25f - 0.15f);
		a = saturate(body * dry * smoothstep(0.0f, 0.25f, uv.x));
		hot = smoothstep(0.55f, 0.95f, uv.y) * smoothstep(0.45f, 1.0f, uv.x);
		color *= 0.65f + 0.7f * bristle;
	}
	else if (style == 2) // spark: hard diamond with a white core
	{
		float d = abs(p.x) + abs(p.y);
		a = smoothstep(1.0f, 0.55f, d);
		hot = smoothstep(0.65f, 0.1f, abs(p.y) * 1.6f + abs(p.x) * 0.5f);
	}
	else if (style == 3) // ink smoke
	{
		float n = fbm(uv * 4.0f + seed + float2(0.0f, time * 0.6f));
		float n2 = fbm(uv * 9.0f - seed);
		float edge = r + (n - 0.5f) * 1.1f + (n2 - 0.5f) * 0.3f;
		a = smoothstep(0.85f, 0.45f, edge) * smoothstep(life * 0.8f - 0.15f, life * 0.8f + 0.15f, n2 + 0.2f);
		color *= 0.55f + 0.9f * n;
	}
	else if (style == 4) // flare: four long points and a core
	{
		float2 q = abs(p);
		float star = max(saturate(1.0f - q.x) * saturate(1.0f - q.y * 14.0f), saturate(1.0f - q.y) * saturate(1.0f - q.x * 14.0f));
		float core = pow(saturate(1.0f - r), 3.0f);
		a = saturate(star * star + core);
		hot = saturate(core * 1.8f + star * star * 0.6f);
	}
	else if (style == 5) // shockwave ring: u around, v across
	{
		float n = fbm(float2(uv.x * 40.0f + seed, uv.y * 2.0f));
		a = smoothstep(0.0f, 0.75f, uv.y) * smoothstep(1.0f, 0.82f, uv.y);
		a *= saturate(0.45f + n * 1.2f - life * 0.5f);
		hot = smoothstep(0.65f, 0.9f, uv.y) * (1.0f - life);
	}
	else if (style == 6) // impact burst: jagged painted spikes
	{
		float k = (angle / 6.2831853f + 0.5f) * 17.0f;
		float cell = floor(k);
		float local = abs(frac(k) - 0.5f) * 2.0f;
		float reach = 0.35f + 0.65f * hash(float2(cell % 17.0f, seed));
		float edge = lerp(reach, 0.2f, pow(local, 0.6f));
		float inner = life * 0.7f;
		a = step(r, edge) * smoothstep(inner - 0.1f, inner + 0.05f, r + fbm(p * 5.0f + seed) * 0.3f);
		hot = smoothstep(0.55f, 0.15f, r);
	}
	else if (style == 7) // the letter Z
	{
		float d = min(segment(p, float2(-0.55f, -0.6f), float2(0.55f, -0.6f)), segment(p, float2(0.55f, -0.6f), float2(-0.55f, 0.6f)));
		d = min(d, segment(p, float2(-0.55f, 0.6f), float2(0.55f, 0.6f)));
		a = smoothstep(0.3f, 0.24f, d);
		hot = smoothstep(0.14f, 0.1f, d);
	}
	else if (style == 8) // ward: hexagonal lattice with a bright rim
	{
		float2 q = p * 4.5f + float2(0.0f, time * 0.8f);
		float2 g = float2(1.0f, 1.732f);
		float2 h1 = fmod(abs(q), g) - g * 0.5f;
		float2 h2 = fmod(abs(q - g * 0.5f), g) - g * 0.5f;
		float2 h = dot(h1, h1) < dot(h2, h2) ? h1 : h2;
		h = abs(h);
		float hex = max(dot(h, normalize(g)), h.x);
		float lines = smoothstep(0.38f, 0.48f, hex);
		a = saturate(lines * smoothstep(0.2f, 0.9f, r) + smoothstep(0.75f, 0.97f, r)) * step(r, 0.99f);
		hot = smoothstep(0.88f, 0.96f, r);
	}
	else if (style == 9) // light trail: u along, v across
	{
		float across = 1.0f - abs(uv.y * 2.0f - 1.0f);
		a = pow(saturate(across), 1.6f) * smoothstep(0.0f, 0.5f, uv.x + 0.1f);
		hot = smoothstep(0.65f, 0.95f, across) * smoothstep(0.3f, 0.9f, uv.x);
	}
	else if (style == 10) // glass shard: flat facet with a bright edge
	{
		a = 1.0f;
		hot = smoothstep(0.25f, 0.0f, min(uv.y, 1.0f - uv.y) + (1.0f - uv.x) * 0.1f);
		color *= 0.6f + 0.8f * noise(uv * 3.0f + seed + time * 3.0f);
	}
	else if (style == 11) // solid dark disc with a ragged edge
	{
		float edge = r + (fbm(float2(angle * 3.0f, time * 1.5f + seed)) - 0.5f) * 0.12f;
		a = smoothstep(0.92f, 0.86f, edge);
	}
	else if (style == 12) // corona: thin bright rim around a disc, with licking flames
	{
		float flame = fbm(float2(angle * 5.0f + seed, r * 3.0f - time * 2.0f));
		a = smoothstep(0.42f, 0.5f, r) * saturate((1.0f - r) * 1.8f * (0.3f + flame * 1.5f) - 0.05f);
		hot = smoothstep(0.62f, 0.5f, r) * smoothstep(0.44f, 0.5f, r);
	}

	a = saturate(a * input.color.a);
	clip(a - 0.004f);
	color = lerp(color, max(color, float3(1.0f, 1.0f, 1.0f)) , saturate(hot) * 0.85f);
	return float4(color * a, a * (1.0f - input.params.w));
}
