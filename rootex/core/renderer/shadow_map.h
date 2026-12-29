#pragma once

#include "common/common.h"
#include "rendering_device.h"

/// Depth texture rendered from the point of view of a light, along with the states needed to fill and sample it
class ShadowMap
{
	Microsoft::WRL::ComPtr<ID3D11DepthStencilView> m_DSV;
	Microsoft::WRL::ComPtr<ID3D11ShaderResourceView> m_SRV;
	Microsoft::WRL::ComPtr<ID3D11SamplerState> m_Sampler;
	Microsoft::WRL::ComPtr<ID3D11RasterizerState> m_RasterizerState;
	Microsoft::WRL::ComPtr<ID3D11DepthStencilState> m_DepthStencilState;

	D3D11_VIEWPORT m_Viewport;
	D3D11_VIEWPORT m_PreviousViewport;

public:
	static constexpr unsigned int RESOLUTION = 2048;

	ShadowMap();
	ShadowMap(const ShadowMap&) = delete;
	ShadowMap& operator=(const ShadowMap&) = delete;
	~ShadowMap() = default;

	/// Clears the map and makes it the only render target
	void begin();
	/// Restores the viewport, states and off screen render target
	void end();

	/// Bind the comparison sampler, and the map itself if it holds this frame's shadows
	void bindToPS(bool enabled);
	void unbindFromPS();
};
