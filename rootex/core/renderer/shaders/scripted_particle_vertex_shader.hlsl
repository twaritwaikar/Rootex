#include "register_locations_vertex_shader.h"

cbuffer CBuf : register(PER_FRAME_VS_HLSL)
{
    matrix V;
    float fogStart;
    float fogEnd;
};

cbuffer CBuf : register(PER_CAMERA_CHANGE_VS_HLSL)
{
    matrix P;
};

struct VertexInput
{
    float4 position : POSITION;
    float2 tex : TEXCOORD0;
    float4 normal : NORMAL;
    float3 tangent : TANGENT;
    float4 rowX : INSTANCE_ROWX;
    float4 rowY : INSTANCE_ROWY;
    float4 rowZ : INSTANCE_ROWZ;
    float4 rowW : INSTANCE_ROWW;
    float4 params : INSTANCE_PARAMS;
    float4 unusedY : INSTANCE_UNUSEDY;
    float4 unusedZ : INSTANCE_UNUSEDZ;
    float4 unusedW : INSTANCE_UNUSEDW;
    float4 color : INSTANCE_COLOR;
};

struct PixelInput
{
    float4 position : SV_POSITION;
    float2 corner : TEXCOORD0;
    float4 color : COLOR;
    float4 params : PARAMS;
};

PixelInput main(VertexInput input)
{
    PixelInput output;
    float4x4 model = float4x4(input.rowX, input.rowY, input.rowZ, input.rowW);
    output.position = mul(input.position, mul(model, mul(V, P)));
    output.corner = input.position.xy * 2.0f;
    output.color = input.color;
    output.params = input.params;
    return output;
}
