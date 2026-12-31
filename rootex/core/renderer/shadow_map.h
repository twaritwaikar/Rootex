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

	unsigned int m_Resolution;

public:
	static constexpr unsigned int RESOLUTION = 2048;

	ShadowMap(unsigned int resolution = RESOLUTION);
	unsigned int getResolution() const { return m_Resolution; }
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

/// Shadow maps of a few static lamps, each looking straight down with a wide field of view,
/// which covers the floor and the characters around a lamp post far more cheaply than a cube map
class LampShadowMaps
{
public:
	/// Size of each lamp's tile; four of them share one texture (comparison samples of arrays need a newer shader model)
	static constexpr unsigned int RESOLUTION = 1024;
	static constexpr unsigned int COUNT = 4;

private:
	Microsoft::WRL::ComPtr<ID3D11DepthStencilView> m_DSV;
	Microsoft::WRL::ComPtr<ID3D11ShaderResourceView> m_SRV;
	Microsoft::WRL::ComPtr<ID3D11RasterizerState> m_RasterizerState;
	Microsoft::WRL::ComPtr<ID3D11DepthStencilState> m_DepthStencilState;
	unsigned int m_Resolution;

public:
	LampShadowMaps(unsigned int resolution = RESOLUTION);
	unsigned int getResolution() const { return m_Resolution; }

	/// Makes a lamp's tile the only render target, clearing all tiles for the first. Restore with ShadowMap::end()
	void begin(unsigned int slot);
	ID3D11ShaderResourceView* getSRV() const { return m_SRV.Get(); }
};

/// Half resolution colour and depth of the scene mirrored in the floor plane y = 0
class PlanarReflection
{
	Microsoft::WRL::ComPtr<ID3D11RenderTargetView> m_RTV;
	Microsoft::WRL::ComPtr<ID3D11ShaderResourceView> m_SRV;
	Microsoft::WRL::ComPtr<ID3D11DepthStencilView> m_DSV;
	Microsoft::WRL::ComPtr<ID3D11RasterizerState> m_RasterizerState;
	D3D11_VIEWPORT m_Viewport = {};
	int m_Width = 0;
	int m_Height = 0;

public:
	PlanarReflection();

	/// Follows the size of the window, clears the target and draws into it with the winding of a mirror
	void begin(int windowWidth, int windowHeight);
	ID3D11ShaderResourceView* getSRV() const { return m_SRV.Get(); }
};
