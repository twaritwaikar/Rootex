#pragma once

#include "common/types.h"
#include "system.h"
#include "event_manager.h"
#include "core/renderer/shader.h"
#include "PostProcess.h"

/// Procedural combat effects: short lived primitives spawned from scripts and a full screen pass.
/// Time only moves through advance(), so scripts control hit stop and slow motion.
class VfxSystem : public System
{
public:
	enum class Shape
	{
		Sprite, ///< Camera facing quad
		Streak, ///< Stretched along its velocity
		Arc, ///< Sweeping crescent in a plane
		Ring, ///< Flat annulus in a plane (camera facing if the normal is zero)
		Shard, ///< Tumbling triangle
		Beam ///< Camera facing ribbon between two points
	};

	struct Primitive
	{
		Shape shape = Shape::Sprite;
		int style = 0;
		Vector3 position;
		Vector3 to;
		Vector3 velocity;
		Vector3 normal;
		Vector3 axis = { 1.0f, 0.0f, 0.0f };
		float gravity = 0.0f;
		float drag = 0.0f;
		float size0 = 1.0f, size1 = 1.0f;
		float width0 = 0.1f, width1 = 0.1f;
		float rotation = 0.0f, spin = 0.0f;
		Color color0 = { 1.0f, 1.0f, 1.0f, 1.0f };
		Color color1 = { 1.0f, 1.0f, 1.0f, 0.0f };
		float additive = 1.0f;
		float life = 0.5f;
		float age = 0.0f; ///< Negative while waiting to appear
		float fadeIn = 0.0f, fadeOut = 0.35f; ///< Fractions of life
		float angle0 = -1.5f, angle1 = 1.5f;
		float sweep = 0.4f; ///< Fraction of life the head of an arc or beam takes to arrive
		float trail = 0.8f; ///< Length of the visible part of an arc or beam, 0..1
		float jag = 0.0f;
		float seed = 0.0f;
		bool onTop = false;
	};

	struct Screen
	{
		Color flash = { 1.0f, 1.0f, 1.0f, 0.0f }; ///< Alpha is the amount
		Color tint = { 1.0f, 1.0f, 1.0f, 0.0f }; ///< Multiplies the image, alpha is the amount
		float desaturate = 0.0f;
		float chromatic = 0.0f;
		float blur = 0.0f; ///< Radial blur
		float vignette = 0.0f;
		float speedLines = 0.0f;
		Vector2 center = { 0.5f, 0.5f };

		bool isActive() const { return flash.w > 0.001f || tint.w > 0.001f || desaturate > 0.001f || chromatic > 0.001f || blur > 0.001f || vignette > 0.001f || speedLines > 0.001f; }
	};

	static VfxSystem* GetSingleton();

	void spawn(const Primitive& primitive);
	void advance(float seconds);
	void clear();
	void setScreen(const Screen& screen) { m_Screen = screen; }
	size_t getLiveCount() const { return m_Primitives.size(); }
	/// Normalized screen coordinates (0..1, top left origin) of a world point. False if behind the camera.
	bool project(const Vector3& world, Vector2& screen) const;

	void update(float deltaMilliseconds) override;
	/// Called after the other post processes
	void drawScreen();

private:
	struct Vertex
	{
		Vector3 position;
		Vector2 uv;
		Vector4 color;
		Vector4 params; ///< style, seed, life fraction, additive
	};

	Vector<Primitive> m_Primitives;
	Vector<Vertex> m_Vertices;
	Vector<Vertex> m_TopVertices;
	Screen m_Screen;
	float m_Time = 0.0f;

	bool m_IsReady = false;
	Ptr<Shader> m_Shader;
	Ptr<Shader> m_ScreenShader;
	Microsoft::WRL::ComPtr<ID3D11Buffer> m_VertexBuffer;
	Microsoft::WRL::ComPtr<ID3D11Buffer> m_FrameCB;
	Microsoft::WRL::ComPtr<ID3D11Buffer> m_ScreenCB;
	Microsoft::WRL::ComPtr<ID3D11BlendState> m_BlendState;
	Microsoft::WRL::ComPtr<ID3D11DepthStencilState> m_DepthTest;
	Microsoft::WRL::ComPtr<ID3D11DepthStencilState> m_NoDepth;
	Microsoft::WRL::ComPtr<ID3D11SamplerState> m_Sampler;
	Microsoft::WRL::ComPtr<ID3D11RenderTargetView> m_CacheRTV;
	Microsoft::WRL::ComPtr<ID3D11ShaderResourceView> m_CacheSRV;
	Ptr<DirectX::BasicPostProcess> m_Copy;
	EventBinder<VfxSystem> m_Binder;

	VfxSystem();
	VfxSystem(const VfxSystem&) = delete;

	void initializeResources();
	Variant onWindowResized(const Event* event);
	Variant onOpenedScene(const Event* event);
	void build(const Primitive& p, const Vector3& eye, const Vector3& right, const Vector3& up);
	void flush(const Vector<Vertex>& vertices);
};
