cbuffer Frame : register(b0)
{
	matrix viewProjection;
	float time;
};

struct VertexInput
{
	float3 position : POSITION;
	float2 uv : TEXCOORD0;
	float4 color : COLOR;
	float4 params : PARAMS;
};

struct PixelInput
{
	float4 position : SV_POSITION;
	float2 uv : TEXCOORD0;
	float4 color : COLOR;
	float4 params : PARAMS;
};

PixelInput main(VertexInput input)
{
	PixelInput output;
	output.position = mul(float4(input.position, 1.0f), viewProjection);
	output.uv = input.uv;
	output.color = input.color;
	output.params = input.params;
	return output;
}
