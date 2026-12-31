#include "shadow_map.h"

#include "dxgi_debug_interface.h"
#include "shaders/register_locations_pixel_shader.h"

ShadowMap::ShadowMap(unsigned int resolution)
    : m_Resolution(resolution)
{
	ID3D11Device* device = RenderingDevice::GetSingleton()->getDevice();

	D3D11_TEXTURE2D_DESC textureDesc = {};
	textureDesc.Width = resolution;
	textureDesc.Height = resolution;
	textureDesc.MipLevels = 1;
	textureDesc.ArraySize = 1;
	textureDesc.Format = DXGI_FORMAT_R32_TYPELESS;
	textureDesc.SampleDesc.Count = 1;
	textureDesc.Usage = D3D11_USAGE_DEFAULT;
	textureDesc.BindFlags = D3D11_BIND_DEPTH_STENCIL | D3D11_BIND_SHADER_RESOURCE;

	Microsoft::WRL::ComPtr<ID3D11Texture2D> texture;
	GFX_ERR_CHECK(device->CreateTexture2D(&textureDesc, nullptr, &texture));

	D3D11_DEPTH_STENCIL_VIEW_DESC dsvDesc = {};
	dsvDesc.Format = DXGI_FORMAT_D32_FLOAT;
	dsvDesc.ViewDimension = D3D11_DSV_DIMENSION_TEXTURE2D;
	GFX_ERR_CHECK(device->CreateDepthStencilView(texture.Get(), &dsvDesc, &m_DSV));

	D3D11_SHADER_RESOURCE_VIEW_DESC srvDesc = {};
	srvDesc.Format = DXGI_FORMAT_R32_FLOAT;
	srvDesc.ViewDimension = D3D11_SRV_DIMENSION_TEXTURE2D;
	srvDesc.Texture2D.MipLevels = 1;
	GFX_ERR_CHECK(device->CreateShaderResourceView(texture.Get(), &srvDesc, &m_SRV));

	D3D11_SAMPLER_DESC samplerDesc = {};
	samplerDesc.Filter = D3D11_FILTER_COMPARISON_MIN_MAG_LINEAR_MIP_POINT;
	samplerDesc.AddressU = D3D11_TEXTURE_ADDRESS_BORDER;
	samplerDesc.AddressV = D3D11_TEXTURE_ADDRESS_BORDER;
	samplerDesc.AddressW = D3D11_TEXTURE_ADDRESS_BORDER;
	samplerDesc.MaxAnisotropy = 1;
	samplerDesc.ComparisonFunc = D3D11_COMPARISON_LESS_EQUAL;
	samplerDesc.BorderColor[0] = 1.0f;
	samplerDesc.BorderColor[1] = 1.0f;
	samplerDesc.BorderColor[2] = 1.0f;
	samplerDesc.BorderColor[3] = 1.0f;
	samplerDesc.MaxLOD = D3D11_FLOAT32_MAX;
	GFX_ERR_CHECK(device->CreateSamplerState(&samplerDesc, &m_Sampler));

	// Same winding as the default rasterizer state. No depth clip, so casters before the near plane still count
	D3D11_RASTERIZER_DESC rsDesc = {};
	rsDesc.FillMode = D3D11_FILL_SOLID;
	rsDesc.CullMode = D3D11_CULL_FRONT;
	rsDesc.FrontCounterClockwise = FALSE;
	rsDesc.DepthBias = 1000;
	rsDesc.SlopeScaledDepthBias = 2.0f;
	rsDesc.DepthClipEnable = FALSE;
	GFX_ERR_CHECK(device->CreateRasterizerState(&rsDesc, &m_RasterizerState));

	D3D11_DEPTH_STENCIL_DESC dssDesc = {};
	dssDesc.DepthEnable = TRUE;
	dssDesc.DepthWriteMask = D3D11_DEPTH_WRITE_MASK_ALL;
	dssDesc.DepthFunc = D3D11_COMPARISON_LESS;
	dssDesc.StencilEnable = FALSE;
	GFX_ERR_CHECK(device->CreateDepthStencilState(&dssDesc, &m_DepthStencilState));

	m_Viewport = { 0.0f, 0.0f, (float)resolution, (float)resolution, 0.0f, 1.0f };
	m_PreviousViewport = m_Viewport;
}

void ShadowMap::begin()
{
	ID3D11DeviceContext* context = RenderingDevice::GetSingleton()->getContext();

	// D3D silently refuses to bind a depth target which is still bound for reading
	unbindFromPS();

	UINT viewportCount = 1;
	context->RSGetViewports(&viewportCount, &m_PreviousViewport);

	context->OMSetRenderTargets(0, nullptr, m_DSV.Get());
	context->ClearDepthStencilView(m_DSV.Get(), D3D11_CLEAR_DEPTH, 1.0f, 0);
	context->RSSetViewports(1, &m_Viewport);
	context->RSSetState(m_RasterizerState.Get());
	context->OMSetDepthStencilState(m_DepthStencilState.Get(), 0);
	RenderingDevice::GetSingleton()->setPrimitiveTopology(D3D11_PRIMITIVE_TOPOLOGY_TRIANGLELIST);
}

void ShadowMap::end()
{
	RenderingDevice::GetSingleton()->setOffScreenRTVDSV();
	RenderingDevice::GetSingleton()->setViewport(&m_PreviousViewport);
	RenderingDevice::GetSingleton()->setCurrentRS();
	RenderingDevice::GetSingleton()->setDSS();
}

void ShadowMap::bindToPS(bool enabled)
{
	ID3D11ShaderResourceView* srv = enabled ? m_SRV.Get() : nullptr;
	RenderingDevice::GetSingleton()->setPSSRV(SHADOW_TEXTURE_PS_CPP, 1, &srv);
	RenderingDevice::GetSingleton()->setPSSS(SHADOW_SAMPLER_PS_CPP, 1, m_Sampler.GetAddressOf());
}

void ShadowMap::unbindFromPS()
{
	ID3D11ShaderResourceView* nullSRV = nullptr;
	RenderingDevice::GetSingleton()->setPSSRV(SHADOW_TEXTURE_PS_CPP, 1, &nullSRV);
}

LampShadowMaps::LampShadowMaps(unsigned int resolution)
    : m_Resolution(resolution)
{
	ID3D11Device* device = RenderingDevice::GetSingleton()->getDevice();

	D3D11_TEXTURE2D_DESC textureDesc = {};
	textureDesc.Width = resolution * 2;
	textureDesc.Height = resolution * 2;
	textureDesc.MipLevels = 1;
	textureDesc.ArraySize = 1;
	textureDesc.Format = DXGI_FORMAT_R32_TYPELESS;
	textureDesc.SampleDesc.Count = 1;
	textureDesc.Usage = D3D11_USAGE_DEFAULT;
	textureDesc.BindFlags = D3D11_BIND_DEPTH_STENCIL | D3D11_BIND_SHADER_RESOURCE;

	Microsoft::WRL::ComPtr<ID3D11Texture2D> texture;
	GFX_ERR_CHECK(device->CreateTexture2D(&textureDesc, nullptr, &texture));

	D3D11_DEPTH_STENCIL_VIEW_DESC dsvDesc = {};
	dsvDesc.Format = DXGI_FORMAT_D32_FLOAT;
	dsvDesc.ViewDimension = D3D11_DSV_DIMENSION_TEXTURE2D;
	GFX_ERR_CHECK(device->CreateDepthStencilView(texture.Get(), &dsvDesc, &m_DSV));

	D3D11_SHADER_RESOURCE_VIEW_DESC srvDesc = {};
	srvDesc.Format = DXGI_FORMAT_R32_FLOAT;
	srvDesc.ViewDimension = D3D11_SRV_DIMENSION_TEXTURE2D;
	srvDesc.Texture2D.MipLevels = 1;
	GFX_ERR_CHECK(device->CreateShaderResourceView(texture.Get(), &srvDesc, &m_SRV));

	D3D11_RASTERIZER_DESC rsDesc = {};
	rsDesc.FillMode = D3D11_FILL_SOLID;
	rsDesc.CullMode = D3D11_CULL_FRONT;
	rsDesc.DepthBias = 1000;
	rsDesc.SlopeScaledDepthBias = 2.0f;
	rsDesc.DepthClipEnable = TRUE;
	GFX_ERR_CHECK(device->CreateRasterizerState(&rsDesc, &m_RasterizerState));

	D3D11_DEPTH_STENCIL_DESC dssDesc = {};
	dssDesc.DepthEnable = TRUE;
	dssDesc.DepthWriteMask = D3D11_DEPTH_WRITE_MASK_ALL;
	dssDesc.DepthFunc = D3D11_COMPARISON_LESS;
	GFX_ERR_CHECK(device->CreateDepthStencilState(&dssDesc, &m_DepthStencilState));
}

void LampShadowMaps::begin(unsigned int slot)
{
	ID3D11DeviceContext* context = RenderingDevice::GetSingleton()->getContext();
	context->OMSetRenderTargets(0, nullptr, m_DSV.Get());
	if (slot == 0)
	{
		context->ClearDepthStencilView(m_DSV.Get(), D3D11_CLEAR_DEPTH, 1.0f, 0);
	}
	const D3D11_VIEWPORT tile = { (float)((slot % 2) * m_Resolution), (float)((slot / 2) * m_Resolution), (float)m_Resolution, (float)m_Resolution, 0.0f, 1.0f };
	context->RSSetViewports(1, &tile);
	context->RSSetState(m_RasterizerState.Get());
	context->OMSetDepthStencilState(m_DepthStencilState.Get(), 0);
	RenderingDevice::GetSingleton()->setPrimitiveTopology(D3D11_PRIMITIVE_TOPOLOGY_TRIANGLELIST);
}

PlanarReflection::PlanarReflection()
{
	// The default state culls front faces; mirroring the scene flips which those are
	D3D11_RASTERIZER_DESC rsDesc = {};
	rsDesc.FillMode = D3D11_FILL_SOLID;
	rsDesc.CullMode = D3D11_CULL_BACK;
	rsDesc.DepthClipEnable = TRUE;
	GFX_ERR_CHECK(RenderingDevice::GetSingleton()->getDevice()->CreateRasterizerState(&rsDesc, &m_RasterizerState));
}

void PlanarReflection::begin(int windowWidth, int windowHeight)
{
	ID3D11Device* device = RenderingDevice::GetSingleton()->getDevice();
	ID3D11DeviceContext* context = RenderingDevice::GetSingleton()->getContext();
	// Puddles only show a blurred image, so a quarter of the window is plenty
	const int width = std::max(1, windowWidth / 4);
	const int height = std::max(1, windowHeight / 4);
	if (width != m_Width || height != m_Height)
	{
		m_Width = width;
		m_Height = height;
		m_RTV.Reset();
		m_SRV.Reset();
		m_DSV.Reset();

		D3D11_TEXTURE2D_DESC textureDesc = {};
		textureDesc.Width = width;
		textureDesc.Height = height;
		// The water samples the blurrier mips. The caller generates them
		textureDesc.MipLevels = 4;
		textureDesc.ArraySize = 1;
		textureDesc.Format = DXGI_FORMAT_R16G16B16A16_FLOAT;
		textureDesc.SampleDesc.Count = 1;
		textureDesc.Usage = D3D11_USAGE_DEFAULT;
		textureDesc.BindFlags = D3D11_BIND_RENDER_TARGET | D3D11_BIND_SHADER_RESOURCE;
		textureDesc.MiscFlags = D3D11_RESOURCE_MISC_GENERATE_MIPS;
		Microsoft::WRL::ComPtr<ID3D11Texture2D> color;
		GFX_ERR_CHECK(device->CreateTexture2D(&textureDesc, nullptr, &color));
		GFX_ERR_CHECK(device->CreateRenderTargetView(color.Get(), nullptr, &m_RTV));
		GFX_ERR_CHECK(device->CreateShaderResourceView(color.Get(), nullptr, &m_SRV));

		textureDesc.MipLevels = 1;
		textureDesc.MiscFlags = 0;
		textureDesc.Format = DXGI_FORMAT_D24_UNORM_S8_UINT;
		textureDesc.BindFlags = D3D11_BIND_DEPTH_STENCIL;
		Microsoft::WRL::ComPtr<ID3D11Texture2D> depth;
		GFX_ERR_CHECK(device->CreateTexture2D(&textureDesc, nullptr, &depth));
		GFX_ERR_CHECK(device->CreateDepthStencilView(depth.Get(), nullptr, &m_DSV));
		m_Viewport = { 0.0f, 0.0f, (float)width, (float)height, 0.0f, 1.0f };
	}

	const float nothing[4] = {};
	context->OMSetRenderTargets(1, m_RTV.GetAddressOf(), m_DSV.Get());
	context->ClearRenderTargetView(m_RTV.Get(), nothing);
	context->ClearDepthStencilView(m_DSV.Get(), D3D11_CLEAR_DEPTH | D3D11_CLEAR_STENCIL, 1.0f, 0);
	context->RSSetViewports(1, &m_Viewport);
	context->RSSetState(m_RasterizerState.Get());
}
