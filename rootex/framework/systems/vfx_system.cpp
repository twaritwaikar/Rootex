#include "vfx_system.h"

#include "application.h"
#include "core/renderer/dxgi_debug_interface.h"
#include "core/renderer/frame_profiler.h"
#include "core/renderer/rendering_device.h"
#include "systems/render_system.h"

#include <algorithm>
#include <cmath>

#define VFX_MAX_PRIMITIVES 3000
#define VFX_MAX_VERTICES 60000

namespace
{
struct VfxFrameCB
{
	Matrix viewProjection;
	float time;
	float padding[3];
};

struct VfxScreenCB
{
	Color flash;
	Color tint;
	Vector4 effects; ///< desaturate, chromatic, blur, vignette
	Vector4 extra; ///< center x, center y, speed lines, time
};

float clamp01(float x)
{
	return std::min(std::max(x, 0.0f), 1.0f);
}

float easeOut(float x)
{
	x = 1.0f - clamp01(x);
	return 1.0f - x * x * x;
}

float hashf(float x)
{
	const float h = std::sin(x * 127.1f) * 43758.5453f;
	return h - std::floor(h);
}

Vector3 normalizedOr(Vector3 v, const Vector3& fallback)
{
	if (v.LengthSquared() < 0.000001f)
	{
		return fallback;
	}
	v.Normalize();
	return v;
}
}

VfxSystem::VfxSystem()
    : System("VfxSystem", UpdateOrder::PostRender, true)
{
	m_Binder.bind(RootexEvents::WindowResized, this, &VfxSystem::onWindowResized);
	m_Binder.bind(RootexEvents::OpenedScene, this, &VfxSystem::onOpenedScene);
}

VfxSystem* VfxSystem::GetSingleton()
{
	static VfxSystem singleton;
	return &singleton;
}

Variant VfxSystem::onWindowResized(const Event* event)
{
	if (m_IsReady)
	{
		RenderingDevice::GetSingleton()->createRTVAndSRV(m_CacheRTV, m_CacheSRV);
	}
	return true;
}

Variant VfxSystem::onOpenedScene(const Event* event)
{
	clear();
	return true;
}

void VfxSystem::initializeResources()
{
	RenderingDevice* device = RenderingDevice::GetSingleton();

	BufferFormat format;
	format.push(VertexBufferElement::Type::FloatFloatFloat, "POSITION", D3D11_INPUT_PER_VERTEX_DATA, 0, false, 0);
	format.push(VertexBufferElement::Type::FloatFloat, "TEXCOORD", D3D11_INPUT_PER_VERTEX_DATA, 0, false, 0);
	format.push(VertexBufferElement::Type::FloatFloatFloatFloat, "COLOR", D3D11_INPUT_PER_VERTEX_DATA, 0, false, 0);
	format.push(VertexBufferElement::Type::FloatFloatFloatFloat, "PARAMS", D3D11_INPUT_PER_VERTEX_DATA, 0, false, 0);
	m_Shader.reset(new Shader("rootex/core/renderer/shaders/vfx_vertex_shader.hlsl", "rootex/core/renderer/shaders/vfx_pixel_shader.hlsl", format));
	m_ScreenShader.reset(new Shader("rootex/core/renderer/shaders/custom_post_processing_vertex_shader.hlsl", "rootex/core/renderer/shaders/vfx_screen_pixel_shader.hlsl", format));

	m_Vertices.reserve(VFX_MAX_VERTICES);
	const Vector<Vertex> empty(VFX_MAX_VERTICES);
	m_VertexBuffer = device->createBuffer((const char*)empty.data(), empty.size() * sizeof(Vertex), D3D11_BIND_VERTEX_BUFFER, D3D11_USAGE_DYNAMIC, D3D11_CPU_ACCESS_WRITE);
	m_FrameCB = device->createBuffer<VfxFrameCB>(VfxFrameCB(), D3D11_BIND_CONSTANT_BUFFER, D3D11_USAGE_DYNAMIC, D3D11_CPU_ACCESS_WRITE);
	m_ScreenCB = device->createBuffer<VfxScreenCB>(VfxScreenCB(), D3D11_BIND_CONSTANT_BUFFER, D3D11_USAGE_DYNAMIC, D3D11_CPU_ACCESS_WRITE);

	// Premultiplied alpha, so one state draws both glowing and opaque primitives
	D3D11_BLEND_DESC blend = {};
	blend.RenderTarget[0].BlendEnable = TRUE;
	blend.RenderTarget[0].SrcBlend = D3D11_BLEND_ONE;
	blend.RenderTarget[0].DestBlend = D3D11_BLEND_INV_SRC_ALPHA;
	blend.RenderTarget[0].BlendOp = D3D11_BLEND_OP_ADD;
	blend.RenderTarget[0].SrcBlendAlpha = D3D11_BLEND_ZERO;
	blend.RenderTarget[0].DestBlendAlpha = D3D11_BLEND_ONE;
	blend.RenderTarget[0].BlendOpAlpha = D3D11_BLEND_OP_ADD;
	blend.RenderTarget[0].RenderTargetWriteMask = D3D11_COLOR_WRITE_ENABLE_ALL;
	GFX_ERR_CHECK(device->getDevice()->CreateBlendState(&blend, &m_BlendState));

	D3D11_DEPTH_STENCIL_DESC depth = {};
	depth.DepthEnable = TRUE;
	depth.DepthWriteMask = D3D11_DEPTH_WRITE_MASK_ZERO;
	depth.DepthFunc = D3D11_COMPARISON_LESS_EQUAL;
	GFX_ERR_CHECK(device->getDevice()->CreateDepthStencilState(&depth, &m_DepthTest));
	depth.DepthEnable = FALSE;
	GFX_ERR_CHECK(device->getDevice()->CreateDepthStencilState(&depth, &m_NoDepth));

	D3D11_SAMPLER_DESC sampler = {};
	sampler.Filter = D3D11_FILTER_MIN_MAG_MIP_LINEAR;
	sampler.AddressU = sampler.AddressV = sampler.AddressW = D3D11_TEXTURE_ADDRESS_CLAMP;
	GFX_ERR_CHECK(device->getDevice()->CreateSamplerState(&sampler, &m_Sampler));

	device->createRTVAndSRV(m_CacheRTV, m_CacheSRV);
	m_Copy.reset(new DirectX::BasicPostProcess(device->getDevice()));
	m_IsReady = true;
}

void VfxSystem::spawn(const Primitive& primitive)
{
	if (m_Primitives.size() < VFX_MAX_PRIMITIVES)
	{
		m_Primitives.push_back(primitive);
		m_Primitives.back().life = std::max(primitive.life, 0.01f);
	}
}

void VfxSystem::advance(float seconds)
{
	m_Time += seconds;
	for (Primitive& p : m_Primitives)
	{
		p.age += seconds;
		if (p.age <= 0.0f)
		{
			continue;
		}
		p.velocity.y -= p.gravity * seconds;
		p.velocity *= std::max(0.0f, 1.0f - p.drag * seconds);
		p.position += p.velocity * seconds;
		p.to += p.velocity * seconds;
		p.rotation += p.spin * seconds;
	}
	m_Primitives.erase(std::remove_if(m_Primitives.begin(), m_Primitives.end(), [](const Primitive& p) { return p.age >= p.life; }), m_Primitives.end());
}

void VfxSystem::clear()
{
	m_Primitives.clear();
	m_Screen = Screen();
}

bool VfxSystem::project(const Vector3& world, Vector2& screen) const
{
	CameraComponent* camera = RenderSystem::GetSingleton()->getCamera();
	const Matrix viewProjection = camera->getViewMatrix() * camera->getProjectionMatrix();
	const Vector4 clip = Vector4::Transform(Vector4(world.x, world.y, world.z, 1.0f), viewProjection);
	if (clip.w <= 0.0001f)
	{
		return false;
	}
	screen = { clip.x / clip.w * 0.5f + 0.5f, 0.5f - clip.y / clip.w * 0.5f };
	return true;
}

void VfxSystem::build(const Primitive& p, const Vector3& eye, const Vector3& right, const Vector3& up)
{
	const float t = clamp01(p.age / p.life);
	Color c = Color::Lerp(p.color0, p.color1, t);
	float alpha = c.w;
	if (p.fadeIn > 0.0f)
	{
		alpha *= clamp01(t / p.fadeIn);
	}
	if (p.fadeOut > 0.0f)
	{
		alpha *= clamp01((1.0f - t) / p.fadeOut);
	}
	if (alpha <= 0.002f)
	{
		return;
	}
	const Vector4 color(c.x, c.y, c.z, alpha);
	const Vector4 params((float)p.style, p.seed, t, p.additive);
	const float grow = easeOut(t);
	const float size = p.size0 + (p.size1 - p.size0) * grow;
	const float width = p.width0 + (p.width1 - p.width0) * grow;

	Vector<Vertex>& out = p.onTop ? m_TopVertices : m_Vertices;
	auto quad = [&](const Vector3& a, const Vector3& b, const Vector3& d, const Vector3& e, const Vector2& ua, const Vector2& ub, const Vector2& ud, const Vector2& ue) {
		if (m_Vertices.size() + m_TopVertices.size() + 6 > VFX_MAX_VERTICES)
		{
			return;
		}
		out.push_back({ a, ua, color, params });
		out.push_back({ b, ub, color, params });
		out.push_back({ d, ud, color, params });
		out.push_back({ a, ua, color, params });
		out.push_back({ d, ud, color, params });
		out.push_back({ e, ue, color, params });
	};
	auto square = [&](const Vector3& center, const Vector3& x, const Vector3& y) {
		quad(center - x - y, center + x - y, center + x + y, center - x + y, { 0, 1 }, { 1, 1 }, { 1, 0 }, { 0, 0 });
	};

	switch (p.shape)
	{
	case Shape::Sprite:
	{
		const float cr = std::cos(p.rotation), sr = std::sin(p.rotation);
		const Vector3 x = (right * cr + up * sr) * (size * 0.5f);
		const Vector3 y = (up * cr - right * sr) * (size * 0.5f);
		square(p.position, x, y);
		break;
	}
	case Shape::Streak:
	{
		const Vector3 direction = normalizedOr(p.velocity, up);
		const Vector3 side = normalizedOr(direction.Cross(eye - p.position), right);
		const float length = size * std::min(1.0f, 0.25f + p.velocity.Length() * 0.2f);
		const Vector3 x = direction * (length * 0.5f);
		const Vector3 y = side * (width * 0.5f * (1.0f - t * 0.5f));
		square(p.position, x, y);
		break;
	}
	case Shape::Shard:
	{
		const Vector3 axis = normalizedOr(p.axis, up);
		const Matrix spin = Matrix::CreateFromAxisAngle(axis, p.rotation);
		const Vector3 base = normalizedOr(axis.Cross(Vector3(0.31f, 0.77f, 0.55f)), right);
		const Vector3 a = Vector3::TransformNormal(base, spin);
		const Vector3 b = a.Cross(axis);
		const float skew = hashf(p.seed + 3.0f);
		const Vector3 v0 = p.position + a * size;
		const Vector3 v1 = p.position - a * (size * 0.45f) + b * (size * (0.25f + skew * 0.35f));
		const Vector3 v2 = p.position - a * (size * (0.2f + skew * 0.4f)) - b * (size * 0.35f);
		if (m_Vertices.size() + m_TopVertices.size() + 3 <= VFX_MAX_VERTICES)
		{
			out.push_back({ v0, { 1.0f, 0.5f }, color, params });
			out.push_back({ v1, { 0.0f, 0.0f }, color, params });
			out.push_back({ v2, { 0.0f, 1.0f }, color, params });
		}
		break;
	}
	case Shape::Ring:
	{
		Vector3 x, y;
		if (p.normal.LengthSquared() < 0.0001f)
		{
			x = right;
			y = up;
		}
		else
		{
			const Vector3 n = normalizedOr(p.normal, up);
			x = normalizedOr(n.Cross(std::abs(n.y) > 0.9f ? Vector3(1, 0, 0) : Vector3(0, 1, 0)), right);
			y = n.Cross(x);
		}
		const int segments = 48;
		const float outer = size, inner = std::max(0.0f, size - width);
		for (int i = 0; i < segments; i++)
		{
			const float u0 = (float)i / segments, u1 = (float)(i + 1) / segments;
			const Vector3 d0 = x * std::cos(u0 * DirectX::XM_2PI + p.rotation) + y * std::sin(u0 * DirectX::XM_2PI + p.rotation);
			const Vector3 d1 = x * std::cos(u1 * DirectX::XM_2PI + p.rotation) + y * std::sin(u1 * DirectX::XM_2PI + p.rotation);
			quad(p.position + d0 * inner, p.position + d1 * inner, p.position + d1 * outer, p.position + d0 * outer,
			    { u0, 0.0f }, { u1, 0.0f }, { u1, 1.0f }, { u0, 1.0f });
		}
		break;
	}
	case Shape::Arc:
	{
		// Without a normal the arc lies in the screen plane and its axis is given in screen terms
		const bool screenPlane = p.normal.LengthSquared() < 0.0001f;
		const Vector3 n = screenPlane ? normalizedOr(eye - p.position, up) : normalizedOr(p.normal, up);
		const Vector3 wanted = screenPlane ? right * p.axis.x + up * p.axis.y : p.axis;
		const Vector3 a = normalizedOr(wanted - n * wanted.Dot(n), right);
		const Vector3 b = n.Cross(a);
		const float progress = t / std::max(p.sweep, 0.01f);
		const float head = easeOut(progress);
		// The tail catches up with the head once the swing has arrived
		const float tail = std::max(0.0f, head - p.trail * (1.0f - clamp01((progress - 1.0f) * p.sweep / std::max(1.0f - p.sweep, 0.01f)) * 0.75f));
		if (head - tail < 0.001f)
		{
			break;
		}
		const int segments = 40;
		Vector3 previousInner, previousOuter;
		float previousU = 0.0f;
		for (int i = 0; i <= segments; i++)
		{
			const float u = (float)i / segments;
			const float s = tail + (head - tail) * u;
			const float angle = p.angle0 + (p.angle1 - p.angle0) * s + p.rotation;
			const Vector3 direction = a * std::cos(angle) + b * std::sin(angle);
			const float taper = std::pow(std::max(0.0f, std::sin(DirectX::XM_PI * (0.04f + 0.94f * std::pow(u, 1.5f)))), 0.7f);
			const float w = width * taper;
			const Vector3 outerPoint = p.position + direction * (size + w * 0.25f);
			const Vector3 innerPoint = p.position + direction * (size - w * 0.75f);
			if (i > 0)
			{
				quad(previousInner, innerPoint, outerPoint, previousOuter, { previousU, 0.0f }, { u, 0.0f }, { u, 1.0f }, { previousU, 1.0f });
			}
			previousInner = innerPoint;
			previousOuter = outerPoint;
			previousU = u;
		}
		break;
	}
	case Shape::Beam:
	{
		const float progress = t / std::max(p.sweep, 0.01f);
		const float head = clamp01(progress * progress);
		const float tail = std::max(0.0f, clamp01(progress) - p.trail) + clamp01((progress - 1.0f) * p.sweep / std::max(1.0f - p.sweep, 0.01f)) * p.trail;
		if (head - tail < 0.001f)
		{
			break;
		}
		const Vector3 line = p.to - p.position;
		const Vector3 direction = normalizedOr(line, up);
		const Vector3 side = normalizedOr(direction.Cross(eye - p.position), right);
		const Vector3 other = direction.Cross(side);
		const int segments = 24;
		Vector3 previousLow, previousHigh;
		float previousU = 0.0f;
		for (int i = 0; i <= segments; i++)
		{
			const float u = (float)i / segments;
			const float s = tail + (head - tail) * u;
			const float bulge = std::sin(DirectX::XM_PI * s);
			Vector3 point = p.position + line * s + p.normal * bulge;
			if (p.jag > 0.0f)
			{
				const float frame = std::floor(m_Time * 24.0f);
				point += (side * (hashf(p.seed + i * 1.37f + frame) - 0.5f) + other * (hashf(p.seed + i * 2.91f + frame) - 0.5f)) * (p.jag * bulge);
			}
			const float w = width * 0.5f * (0.15f + 0.85f * std::sin(DirectX::XM_PI * (0.05f + 0.9f * u)));
			const Vector3 low = point - side * w;
			const Vector3 high = point + side * w;
			if (i > 0)
			{
				quad(previousLow, low, high, previousHigh, { previousU, 0.0f }, { u, 0.0f }, { u, 1.0f }, { previousU, 1.0f });
			}
			previousLow = low;
			previousHigh = high;
			previousU = u;
		}
		break;
	}
	}
}

void VfxSystem::flush(const Vector<Vertex>& vertices)
{
	RenderingDevice* device = RenderingDevice::GetSingleton();
	device->editBuffer((const char*)vertices.data(), vertices.size() * sizeof(Vertex), m_VertexBuffer.Get());
	const unsigned int stride = sizeof(Vertex);
	const unsigned int offset = 0;
	device->bind(m_VertexBuffer.GetAddressOf(), 1, &stride, &offset);
	device->draw(vertices.size(), 0);
}

void VfxSystem::update(float deltaMilliseconds)
{
	// On the first frame, not at the first effect: compiling the shaders then stalls the game
	if (!m_IsReady)
	{
		initializeResources();
	}
	if (m_Primitives.empty())
	{
		return;
	}

	CameraComponent* camera = RenderSystem::GetSingleton()->getCamera();
	const Matrix view = camera->getViewMatrix();
	const Matrix world = view.Invert();
	const Vector3 eye = world.Translation();
	Vector3 right = world.Right();
	Vector3 up = world.Up();
	right.Normalize();
	up.Normalize();

	m_Vertices.clear();
	m_TopVertices.clear();
	for (const Primitive& p : m_Primitives)
	{
		if (p.age >= 0.0f)
		{
			build(p, eye, right, up);
		}
	}
	if (m_Vertices.empty() && m_TopVertices.empty())
	{
		return;
	}

	RenderingDevice* device = RenderingDevice::GetSingleton();
	ID3D11DeviceContext* context = device->getContext();

	device->unbindSRVs();
	device->setOffScreenRTVDSV();
	VfxFrameCB cb = {};
	cb.viewProjection = (view * camera->getProjectionMatrix()).Transpose();
	cb.time = m_Time;
	device->editBuffer<VfxFrameCB>(cb, m_FrameCB.Get());
	device->setVSCB(0, 1, m_FrameCB.GetAddressOf());
	device->setPSCB(0, 1, m_FrameCB.GetAddressOf());

	m_Shader->bind();
	device->setPrimitiveTopology(D3D11_PRIMITIVE_TOPOLOGY_TRIANGLELIST);
	device->setTemporaryUIRS(); // no culling
	const float blendFactors[4] = { 0.0f, 0.0f, 0.0f, 0.0f };
	context->OMSetBlendState(m_BlendState.Get(), blendFactors, 0xffffffff);

	if (!m_Vertices.empty())
	{
		context->OMSetDepthStencilState(m_DepthTest.Get(), 0);
		flush(m_Vertices);
	}
	if (!m_TopVertices.empty())
	{
		context->OMSetDepthStencilState(m_NoDepth.Get(), 0);
		flush(m_TopVertices);
	}

	device->setDSS();
	device->setAlphaBS();
	device->setCurrentRS();
	// The engine only rebinds what it thinks has changed
	RenderSystem::GetSingleton()->setPerCameraVSCBs();
}

void VfxSystem::drawScreen()
{
	if (!m_Screen.isActive())
	{
		return;
	}
	if (!m_IsReady)
	{
		initializeResources();
	}

	RenderingDevice* device = RenderingDevice::GetSingleton();
	ID3D11DeviceContext* context = device->getContext();

	device->unbindSRVs();
	device->setRTV(m_CacheRTV.Get());

	FrameProfiler::Zone zone("VfxScreen", true);
	VfxScreenCB cb;
	cb.flash = m_Screen.flash;
	cb.tint = m_Screen.tint;
	cb.effects = { m_Screen.desaturate, m_Screen.chromatic, m_Screen.blur, m_Screen.vignette };
	cb.extra = { m_Screen.center.x, m_Screen.center.y, m_Screen.speedLines, m_Time };
	device->editBuffer<VfxScreenCB>(cb, m_ScreenCB.Get());
	device->setPSCB(0, 1, m_ScreenCB.GetAddressOf());

	ID3D11ShaderResourceView* source = device->getOffScreenSRV().Get();
	device->setPSSRV(0, 1, &source);
	device->setPSSS(0, 1, m_Sampler.GetAddressOf());
	m_ScreenShader->bind();
	device->setInputLayout(nullptr);
	device->setPrimitiveTopology(D3D11_PRIMITIVE_TOPOLOGY_TRIANGLELIST);
	device->setTemporaryUIRS();
	const float blendFactors[4] = { 0.0f, 0.0f, 0.0f, 0.0f };
	context->OMSetBlendState(nullptr, blendFactors, 0xffffffff);
	context->OMSetDepthStencilState(m_NoDepth.Get(), 0);
	device->draw(3, 0);

	device->unbindSRVs();
	device->setOffScreenRTVOnly();
	m_Copy->SetSourceTexture(m_CacheSRV.Get());
	m_Copy->SetEffect(DirectX::BasicPostProcess::Effect::Copy);
	m_Copy->Process(context);

	device->unbindSRVs();
	device->setOffScreenRTVDSV();
	device->setDSS();
	device->setAlphaBS();
	device->setCurrentRS();
}
