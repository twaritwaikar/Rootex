#include "render_system.h"
#include "core/renderer/frame_profiler.h"

#include "core/resource_loader.h"
#include "components/visual/effect/fog_component.h"
#include "components/visual/effect/sky_component.h"
#include "components/visual/effect/decal_component.h"
#include "components/visual/model/grid_model_component.h"
#include "components/visual/effect/cpu_particles_component.h"
#include "components/visual/light/static_point_light_component.h"
#include "renderer/shaders/register_locations_vertex_shader.h"
#include "renderer/shaders/register_locations_pixel_shader.h"
#include "components/visual/light/light_probe_component.h"
#include "core/renderer/dxgi_debug_interface.h"
#include "components/visual/model/bone_attachment_component.h"
#include "components/visual/model/physics_chain_component.h"
#include "environment_lighting.h"
#include "light_system.h"
#include "application.h"
#include "scene_loader.h"

#include <DirectXPackedVector.h>
#include <cmath>

#define LINE_MAX_VERTEX_COUNT 1000
#define LINE_VERTEX_COUNT 2

/// Matches the WorldFx cbuffer of basic_pixel_shader.hlsl
struct WorldFxPSCB
{
	Matrix lampViewProj[LampShadowMaps::COUNT];
	int lampIndex[LampShadowMaps::COUNT] = { -1, -1, -1, -1 };
	float lampStrength[LampShadowMaps::COUNT] = {};
	float inverseWidth = 0.0f;
	float inverseHeight = 0.0f;
	float reflection = 0.0f;
	float lampTexelSize = 1.0f / LampShadowMaps::RESOLUTION;
	float fadeKeepFirst[4] = {};
	float fadeKeepSecond[4] = {};
	float worldFade = 0.0f;
	float padding[3] = {};
};

/// Metres around the two kept spots within which the world fade leaves characters alone
static const float FADE_KEEP_RADIUS = 2.6f;

RenderSystem* RenderSystem::GetSingleton()
{
	static RenderSystem singleton;
	return &singleton;
}

RenderSystem::RenderSystem()
    : System("RenderSystem", UpdateOrder::Render, true)
    , m_Renderer(new Renderer())
    , m_IsEditorRenderPassEnabled(false)
    , m_IsFrustumCullingEnabled(true)
    , m_DrawnModelCount(0)
    , m_CulledModelCount(0)
{
	m_Binder.bind(RootexEvents::OpenedScene, this, &RenderSystem::onOpenedScene);

	m_Camera = SceneLoader::GetSingleton()->getRootScene()->getEntity().getComponent<CameraComponent>();

	m_LineMaterial = ResourceLoader::CreateBasicMaterialResourceFile("rootex/assets/materials/line.basic.rmat");
	m_CurrentFrameLines.m_Endpoints.reserve(LINE_MAX_VERTEX_COUNT * LINE_VERTEX_COUNT * 3);
	m_CurrentFrameLines.m_Indices.reserve(LINE_MAX_VERTEX_COUNT * LINE_VERTEX_COUNT);

	m_PerFrameVSCB = RenderingDevice::GetSingleton()->createBuffer(PerFrameVSCB(), D3D11_BIND_CONSTANT_BUFFER, D3D11_USAGE_DYNAMIC, D3D11_CPU_ACCESS_WRITE);
	m_PerCameraChangeVSCB = RenderingDevice::GetSingleton()->createBuffer(Matrix(), D3D11_BIND_CONSTANT_BUFFER, D3D11_USAGE_DYNAMIC, D3D11_CPU_ACCESS_WRITE);
	m_PerCameraChangePSCB = RenderingDevice::GetSingleton()->createBuffer(PerCameraChangePSCB(), D3D11_BIND_CONSTANT_BUFFER, D3D11_USAGE_DYNAMIC, D3D11_CPU_ACCESS_WRITE);
	m_PerFramePSCB = RenderingDevice::GetSingleton()->createBuffer(PerFramePSCB(), D3D11_BIND_CONSTANT_BUFFER, D3D11_USAGE_DYNAMIC, D3D11_CPU_ACCESS_WRITE);
	m_PerFrameCustomPSCB = RenderingDevice::GetSingleton()->createBuffer(PerFrameCustomPSCBData(), D3D11_BIND_CONSTANT_BUFFER, D3D11_USAGE_DYNAMIC, D3D11_CPU_ACCESS_WRITE);
	m_PerScenePSCB = RenderingDevice::GetSingleton()->createBuffer(PerScenePSCB(), D3D11_BIND_CONSTANT_BUFFER, D3D11_USAGE_DYNAMIC, D3D11_CPU_ACCESS_WRITE);

	m_ShadowMap.reset(new ShadowMap());
	m_ShadowPerFrameVSCB = RenderingDevice::GetSingleton()->createBuffer(PerFrameVSCB(), D3D11_BIND_CONSTANT_BUFFER, D3D11_USAGE_DYNAMIC, D3D11_CPU_ACCESS_WRITE);
	m_ShadowPerCameraVSCB = RenderingDevice::GetSingleton()->createBuffer(Matrix(), D3D11_BIND_CONSTANT_BUFFER, D3D11_USAGE_DYNAMIC, D3D11_CPU_ACCESS_WRITE);
	m_ShadowPSCB = RenderingDevice::GetSingleton()->createBuffer(ShadowPSCB(), D3D11_BIND_CONSTANT_BUFFER, D3D11_USAGE_DYNAMIC, D3D11_CPU_ACCESS_WRITE);
	m_LampShadows.reset(new LampShadowMaps());
	m_Reflection.reset(new PlanarReflection());
	m_WorldFxPSCB = RenderingDevice::GetSingleton()->createBuffer(WorldFxPSCB(), D3D11_BIND_CONSTANT_BUFFER, D3D11_USAGE_DYNAMIC, D3D11_CPU_ACCESS_WRITE);
}

void RenderSystem::recoverLostDevice()
{
	ERR("Fatal error: D3D Device lost");
}

void RenderSystem::setConfig(const SceneSettings& sceneSettings)
{
	Scene* cameraScene = SceneLoader::GetSingleton()->getRootScene()->findScene(sceneSettings.camera);
	if (!cameraScene)
	{
		ERR("Camera scene not found with ID " + std::to_string(sceneSettings.camera));
		restoreCamera();
		return;
	}

	CameraComponent* camera = cameraScene->getEntity().getComponent<CameraComponent>();
	if (!camera)
	{
		ERR("CameraComponent not found on entity " + cameraScene->getFullName());
		restoreCamera();
		return;
	}

	setCamera(camera);

	TransformSystem::GetSingleton()->calculateTransforms(SceneLoader::GetSingleton()->getRootScene());
}

void RenderSystem::renderPassRender(float deltaMilliseconds, RenderPass renderPass)
{
	for (auto& mc : ECSFactory::GetAllModelComponent())
	{
		if (mc.getRenderPass() & (unsigned int)renderPass)
		{
			if (renderPass != RenderPass::Editor && mc.isVisible())
			{
				if (m_IsFrustumCullingEnabled && isOutsideFrustum(mc.getTransformComponent()))
				{
					m_CulledModelCount++;
					continue;
				}
				m_DrawnModelCount++;
			}

			mc.preRender(deltaMilliseconds);
			if (mc.isVisible())
			{
				Vector3 viewDistance = mc.getTransformComponent()->getAbsolutePosition() - m_Camera->getAbsolutePosition();
				mc.render(viewDistance.Length());
			}
			mc.postRender();
		}
	}

	for (auto& mc : ECSFactory::GetAllSpriteComponent())
	{
		if (mc.getRenderPass() & (unsigned int)renderPass)
		{
			mc.preRender(deltaMilliseconds);
			if (mc.isVisible())
			{
				Vector3 viewDistance = mc.getTransformComponent()->getAbsolutePosition() - m_Camera->getAbsolutePosition();
				mc.render(viewDistance.Length());
			}
			mc.postRender();
		}
	}

	for (auto& mc : ECSFactory::GetAllGridModelComponent())
	{
		if (mc.getRenderPass() & (unsigned int)renderPass)
		{
			mc.preRender(deltaMilliseconds);
			if (mc.isVisible())
			{
				Vector3 viewDistance = mc.getTransformComponent()->getAbsolutePosition() - m_Camera->getAbsolutePosition();
				mc.render(viewDistance.Length());
			}
			mc.postRender();
		}
	}

	for (auto& mc : ECSFactory::GetAllCPUParticlesComponent())
	{
		if (mc.getRenderPass() & (unsigned int)renderPass)
		{
			mc.preRender(deltaMilliseconds);
			if (mc.isVisible())
			{
				Vector3 viewDistance = mc.getTransformComponent()->getAbsolutePosition() - m_Camera->getAbsolutePosition();
				mc.render(viewDistance.Length());
			}
			mc.postRender();
		}
	}

	RenderingDevice::GetSingleton()->setStencilRef(2);
	for (auto& mc : ECSFactory::GetAllAnimatedModelComponent())
	{
		if (mc.getRenderPass() & (unsigned int)renderPass)
		{
			mc.preRender(deltaMilliseconds);
			if (mc.isVisible())
			{
				Vector3 viewDistance = mc.getTransformComponent()->getAbsolutePosition() - m_Camera->getAbsolutePosition();
				mc.render(viewDistance.Length());
			}
			mc.postRender();
		}
	}
	RenderingDevice::GetSingleton()->setStencilRef(1);
}

void RenderSystem::renderShadowPass(float deltaMilliseconds, const DirectionalShadow& shadow)
{
	m_ShadowMap->begin();

	// The usual vertex shaders are reused, with the light standing in for the camera. Fog output is unused
	RenderingDevice::GetSingleton()->editBuffer(PerFrameVSCB { shadow.view.Transpose(), 0.0f, 1.0f }, m_ShadowPerFrameVSCB.Get());
	RenderingDevice::GetSingleton()->setVSCB(PER_FRAME_VS_CPP, 1, m_ShadowPerFrameVSCB.GetAddressOf());
	RenderingDevice::GetSingleton()->editBuffer(shadow.projection.Transpose(), m_ShadowPerCameraVSCB.Get());
	RenderingDevice::GetSingleton()->setVSCB(PER_CAMERA_CHANGE_VS_CPP, 1, m_ShadowPerCameraVSCB.GetAddressOf());

	renderDepthCasters(deltaMilliseconds, nullptr);

	m_ShadowMap->end();
	// The per frame buffer is rebound every frame, but this one only on camera changes
	setPerCameraVSCBs();
	m_Renderer->resetCurrentShader();
}

void RenderSystem::renderDepthCasters(float deltaMilliseconds, const Vector3* skipAround)
{
	// No frustum culling here: objects out of view can cast shadows into it
	for (auto& mc : ECSFactory::GetAllModelComponent())
	{
		if ((mc.getRenderPass() & (unsigned int)RenderPass::Basic) && mc.isVisible() && mc.getCastShadows())
		{
			if (skipAround)
			{
				// The lamp's own post would black out the ground under it
				const Vector3 position = mc.getTransformComponent()->getAbsolutePosition();
				if (Vector2(position.x - skipAround->x, position.z - skipAround->z).LengthSquared() < 0.09f)
				{
					continue;
				}
			}
			mc.preRender(deltaMilliseconds);
			Vector3 viewDistance = mc.getTransformComponent()->getAbsolutePosition() - m_Camera->getAbsolutePosition();
			mc.renderDepth(viewDistance.Length());
			mc.postRender();
		}
	}

	for (auto& mc : ECSFactory::GetAllAnimatedModelComponent())
	{
		if ((mc.getRenderPass() & (unsigned int)RenderPass::Basic) && mc.isVisible() && mc.getCastShadows())
		{
			mc.preRender(deltaMilliseconds);
			Vector3 viewDistance = mc.getTransformComponent()->getAbsolutePosition() - m_Camera->getAbsolutePosition();
			mc.renderDepth(viewDistance.Length());
			mc.postRender();
		}
	}
}

void RenderSystem::setWorldFade(float amount, const Vector2& keepFirst, const Vector2& keepSecond)
{
	m_WorldFade = amount;
	m_FadeKeepFirst = keepFirst;
	m_FadeKeepSecond = keepSecond;
}

void RenderSystem::renderWorldFx(float deltaMilliseconds, float fogStart, float fogEnd)
{
	ID3D11DeviceContext* context = RenderingDevice::GetSingleton()->getContext();
	ID3D11ShaderResourceView* none[2] = {};
	context->PSSetShaderResources(LAMP_SHADOW_TEXTURE_PS_CPP, 2, none);

	const PostProcessingDetails details = m_Camera->getRenderedPostProcessingDetails();
	WorldFxPSCB worldFx;
	worldFx.lampTexelSize = 1.0f / m_LampShadows->getResolution();

	UINT viewportCount = 1;
	D3D11_VIEWPORT viewport;
	context->RSGetViewports(&viewportCount, &viewport);

	if (details.isLampShadows)
	{
		FrameProfiler::Zone zone("LampShadows", true);
		// The lamps nearest to a point a few steps ahead of the camera, where the player stands
		const Matrix cameraWorld = m_Camera->getViewMatrix().Invert();
		const Vector3 focus = cameraWorld.Translation() + cameraWorld.Forward() * 5.0f;

		struct Lamp
		{
			float distance;
			int index;
			Vector3 position;
			float range;
		};
		Vector<Lamp> lamps;
		int index = 0;
		for (auto&& light : ECSFactory::GetAllStaticPointLightComponent())
		{
			const Vector3 position = light.getAbsoluteTransform().Translation();
			lamps.push_back({ Vector2(position.x - focus.x, position.z - focus.z).Length(), index++, position, light.getPointLight().range });
		}
		std::sort(lamps.begin(), lamps.end(), [](const Lamp& a, const Lamp& b) { return a.distance < b.distance; });

		for (unsigned int slot = 0; slot < LampShadowMaps::COUNT && slot < lamps.size(); slot++)
		{
			const Lamp& lamp = lamps[slot];
			const Matrix view = Matrix::CreateLookAt(lamp.position, lamp.position + Vector3(0.0f, -1.0f, 0.0f), Vector3(0.0f, 0.0f, -1.0f));
			const Matrix projection = Matrix::CreatePerspectiveFieldOfView(DirectX::XMConvertToRadians(140.0f), 1.0f, 0.3f, std::max(lamp.range, 1.0f) * 1.5f);

			m_LampShadows->begin(slot);
			RenderingDevice::GetSingleton()->editBuffer(PerFrameVSCB { view.Transpose(), 0.0f, 1.0f }, m_ShadowPerFrameVSCB.Get());
			RenderingDevice::GetSingleton()->setVSCB(PER_FRAME_VS_CPP, 1, m_ShadowPerFrameVSCB.GetAddressOf());
			RenderingDevice::GetSingleton()->editBuffer(projection.Transpose(), m_ShadowPerCameraVSCB.Get());
			RenderingDevice::GetSingleton()->setVSCB(PER_CAMERA_CHANGE_VS_CPP, 1, m_ShadowPerCameraVSCB.GetAddressOf());
			renderDepthCasters(deltaMilliseconds, &lamp.position);

			worldFx.lampViewProj[slot] = (view * projection).Transpose();
			worldFx.lampIndex[slot] = lamp.index;
			// Fades out before another lamp takes the slot over, so shadows don't pop
			const float next = lamps.size() > LampShadowMaps::COUNT ? lamps[LampShadowMaps::COUNT].distance : lamp.distance + 3.0f;
			worldFx.lampStrength[slot] = std::clamp((next - lamp.distance) / 3.0f, 0.0f, 1.0f) * 0.85f;
		}
		// Not ShadowMap::end(): it restores what its own begin() saw, which without a directional shadow
		// this frame is a viewport the size of a shadow map, and every later frame would keep it
		RenderingDevice::GetSingleton()->setOffScreenRTVDSV();
		RenderingDevice::GetSingleton()->setViewport(&viewport);
		RenderingDevice::GetSingleton()->setCurrentRS();
		RenderingDevice::GetSingleton()->setDSS();
		setPerCameraVSCBs();
		setPerFrameVSCBs(fogStart, fogEnd);
		m_Renderer->resetCurrentShader();
	}

	if (details.isPlanarReflections)
	{
		FrameProfiler::Zone zone("Reflection", true);
		const int width = Application::GetSingleton()->getWindow()->getWidth();
		const int height = Application::GetSingleton()->getWindow()->getHeight();
		m_Reflection->begin(width, height);

		const Matrix mirrored = Matrix::CreateScale(1.0f, -1.0f, 1.0f) * m_Camera->getViewMatrix();
		RenderingDevice::GetSingleton()->editBuffer(PerFrameVSCB { mirrored.Transpose(), -fogStart, -fogEnd }, m_ShadowPerFrameVSCB.Get());
		RenderingDevice::GetSingleton()->setVSCB(PER_FRAME_VS_CPP, 1, m_ShadowPerFrameVSCB.GetAddressOf());
		// The buffer of the mirrored pass must not sample itself
		RenderingDevice::GetSingleton()->editBuffer(worldFx, m_WorldFxPSCB.Get());
		RenderingDevice::GetSingleton()->setPSCB(WORLD_FX_PS_CPP, 1, m_WorldFxPSCB.GetAddressOf());
		ID3D11ShaderResourceView* lampMaps = details.isLampShadows ? m_LampShadows->getSRV() : nullptr;
		context->PSSetShaderResources(LAMP_SHADOW_TEXTURE_PS_CPP, 1, &lampMaps);

		auto draw = [&](auto& components, bool cull) {
			for (auto& mc : components)
			{
				if (!(mc.getRenderPass() & (unsigned int)RenderPass::Basic) || !mc.isVisible())
				{
					continue;
				}
				// Nothing which lies in or under the floor, the floor itself above all
				const BoundingBox box = mc.getTransformComponent()->getWorldSpaceBounds();
				if (box.Extents.y > 0.0f && box.Center.y + box.Extents.y < 0.05f)
				{
					continue;
				}
				// Animated bounds do not follow the pose, so only scenery is culled
				if (cull && m_IsFrustumCullingEnabled && isOutsideFrustum(mc.getTransformComponent(), true))
				{
					continue;
				}
				mc.preRender(deltaMilliseconds);
				mc.render(Vector3::Distance(mc.getTransformComponent()->getAbsolutePosition(), m_Camera->getAbsolutePosition()));
				mc.postRender();
			}
		};
		draw(ECSFactory::GetAllModelComponent(), true);
		draw(ECSFactory::GetAllAnimatedModelComponent(), false);

		RenderingDevice::GetSingleton()->setOffScreenRTVDSV();
		RenderingDevice::GetSingleton()->setViewport(&viewport);
		RenderingDevice::GetSingleton()->setCurrentRS();
		setPerFrameVSCBs(fogStart, fogEnd);
		m_Renderer->resetCurrentShader();

		worldFx.inverseWidth = 1.0f / std::max(width, 1);
		worldFx.inverseHeight = 1.0f / std::max(height, 1);
		worldFx.reflection = 1.0f;
		ID3D11ShaderResourceView* image = m_Reflection->getSRV();
		context->GenerateMips(image);
		context->PSSetShaderResources(REFLECTION_TEXTURE_PS_CPP, 1, &image);
	}

	worldFx.worldFade = m_WorldFade;
	worldFx.fadeKeepFirst[0] = m_FadeKeepFirst.x;
	worldFx.fadeKeepFirst[1] = m_FadeKeepFirst.y;
	worldFx.fadeKeepFirst[2] = FADE_KEEP_RADIUS;
	worldFx.fadeKeepSecond[0] = m_FadeKeepSecond.x;
	worldFx.fadeKeepSecond[1] = m_FadeKeepSecond.y;
	worldFx.fadeKeepSecond[2] = FADE_KEEP_RADIUS;
	RenderingDevice::GetSingleton()->editBuffer(worldFx, m_WorldFxPSCB.Get());
	RenderingDevice::GetSingleton()->setPSCB(WORLD_FX_PS_CPP, 1, m_WorldFxPSCB.GetAddressOf());
	ID3D11ShaderResourceView* lampMaps = details.isLampShadows ? m_LampShadows->getSRV() : nullptr;
	context->PSSetShaderResources(LAMP_SHADOW_TEXTURE_PS_CPP, 1, &lampMaps);
}

/// Whether a model stays put. Scripted actors and whatever hangs on them are left out of light probes
static bool IsScenery(ModelComponent& model)
{
	Entity& owner = model.getOwner();
	if (owner.getComponent<BoneAttachmentComponent>() || owner.getComponent<PhysicsChainComponent>())
	{
		return false;
	}
	for (Scene* scene = owner.getScene(); scene && scene->getParent(); scene = scene->getParent())
	{
		// The level's own root carries its director script
		if (scene->getEntity().getScript() && scene != SceneLoader::GetSingleton()->getCurrentScene())
		{
			return false;
		}
	}
	return true;
}

void RenderSystem::bakeLightProbes()
{
	constexpr int SIZE = 32;
	ID3D11Device* device = RenderingDevice::GetSingleton()->getDevice();
	ID3D11DeviceContext* context = RenderingDevice::GetSingleton()->getContext();
	EnvironmentLighting* environment = EnvironmentLighting::GetSingleton();

	if (ECSFactory::GetAllLightProbeComponent().empty())
	{
		WARN("This scene has no light probes to bake");
		return;
	}

	D3D11_TEXTURE2D_DESC desc = {};
	desc.Width = SIZE;
	desc.Height = SIZE;
	desc.MipLevels = 1;
	desc.ArraySize = 1;
	desc.Format = DXGI_FORMAT_R16G16B16A16_FLOAT;
	desc.SampleDesc.Count = 1;
	desc.Usage = D3D11_USAGE_DEFAULT;
	desc.BindFlags = D3D11_BIND_RENDER_TARGET;
	Microsoft::WRL::ComPtr<ID3D11Texture2D> face, staging, depth;
	GFX_ERR_CHECK(device->CreateTexture2D(&desc, nullptr, &face));
	Microsoft::WRL::ComPtr<ID3D11RenderTargetView> target;
	GFX_ERR_CHECK(device->CreateRenderTargetView(face.Get(), nullptr, &target));
	desc.Usage = D3D11_USAGE_STAGING;
	desc.BindFlags = 0;
	desc.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
	GFX_ERR_CHECK(device->CreateTexture2D(&desc, nullptr, &staging));
	desc.Usage = D3D11_USAGE_DEFAULT;
	desc.BindFlags = D3D11_BIND_DEPTH_STENCIL;
	desc.CPUAccessFlags = 0;
	desc.Format = DXGI_FORMAT_D24_UNORM_S8_UINT;
	GFX_ERR_CHECK(device->CreateTexture2D(&desc, nullptr, &depth));
	Microsoft::WRL::ComPtr<ID3D11DepthStencilView> depthView;
	GFX_ERR_CHECK(device->CreateDepthStencilView(depth.Get(), nullptr, &depthView));

	UINT viewportCount = 1;
	D3D11_VIEWPORT previousViewport;
	context->RSGetViewports(&viewportCount, &previousViewport);
	const D3D11_VIEWPORT viewport = { 0.0f, 0.0f, (float)SIZE, (float)SIZE, 0.0f, 1.0f };

	environment->setBaking(true);
	// What a probe sees: no fog, no shadow maps, no reflection and none of the moving lights
	Color fogColor = { 0.0f, 0.0f, 0.0f, 1.0f };
	if (!ECSFactory::GetAllFogComponent().empty())
	{
		fogColor = ECSFactory::GetAllFogComponent().front().getColor();
	}
	setShadowPSBinds({});
	RenderingDevice::GetSingleton()->editBuffer(WorldFxPSCB(), m_WorldFxPSCB.Get());
	RenderingDevice::GetSingleton()->setPSCB(WORLD_FX_PS_CPP, 1, m_WorldFxPSCB.GetAddressOf());
	ID3D11ShaderResourceView* none[2] = {};
	context->PSSetShaderResources(LAMP_SHADOW_TEXTURE_PS_CPP, 2, none);

	const Matrix projection = Matrix::CreatePerspectiveFieldOfView(DirectX::XM_PIDIV2, 1.0f, 0.05f, 200.0f);
	RenderingDevice::GetSingleton()->editBuffer(projection.Transpose(), m_ShadowPerCameraVSCB.Get());
	Microsoft::WRL::ComPtr<ID3D11Buffer> skyVSCB = RenderingDevice::GetSingleton()->createBuffer(PerModelVSCBData(), D3D11_BIND_CONSTANT_BUFFER, D3D11_USAGE_DYNAMIC, D3D11_CPU_ACCESS_WRITE);

	const Vector3 forwards[6] = { { 1, 0, 0 }, { -1, 0, 0 }, { 0, 1, 0 }, { 0, -1, 0 }, { 0, 0, 1 }, { 0, 0, -1 } };

	Vector<EnvironmentLighting::Probe> probes;
	for (auto& component : ECSFactory::GetAllLightProbeComponent())
	{
		EnvironmentLighting::Probe probe;
		probe.position = component.getTransformComponent()->getAbsoluteTransform().Translation();

		// Radiance projected onto the nine basis functions, before their constants
		Vector3 sum[EnvironmentLighting::COEFFICIENTS] = {};
		float solidAngle = 0.0f;
		for (const Vector3& forward : forwards)
		{
			const Vector3 reference = std::abs(forward.y) > 0.5f ? Vector3(0.0f, 0.0f, 1.0f) : Vector3(0.0f, 1.0f, 0.0f);
			Vector3 right = forward.Cross(reference);
			right.Normalize();
			const Vector3 up = right.Cross(forward);
			const Matrix view = Matrix::CreateLookAt(probe.position, probe.position + forward, up);

			context->OMSetRenderTargets(1, target.GetAddressOf(), depthView.Get());
			context->ClearRenderTargetView(target.Get(), &fogColor.x);
			context->ClearDepthStencilView(depthView.Get(), D3D11_CLEAR_DEPTH | D3D11_CLEAR_STENCIL, 1.0f, 0);
			context->RSSetViewports(1, &viewport);

			RenderingDevice::GetSingleton()->setPrimitiveTopology(D3D11_PRIMITIVE_TOPOLOGY_TRIANGLELIST);
			RenderingDevice::GetSingleton()->setCurrentRS();
			RenderingDevice::GetSingleton()->setDSS();
			RenderingDevice::GetSingleton()->setAlphaBS();
			setPerFramePSCBs(fogColor);
			// Only the sun or moon and the static lamps light the capture
			LightsInfo lights = LightSystem::GetSingleton()->getDynamicLights();
			lights.cameraPos = probe.position;
			lights.pointLightCount = 0;
			lights.spotLightCount = 0;
			RenderingDevice::GetSingleton()->editBuffer(PerFramePSCB { lights, fogColor }, m_PerFramePSCB.Get());

			// Fog factors of 1 everywhere
			RenderingDevice::GetSingleton()->editBuffer(PerFrameVSCB { view.Transpose(), -1.0e6f, -2.0e6f }, m_ShadowPerFrameVSCB.Get());
			RenderingDevice::GetSingleton()->setVSCB(PER_FRAME_VS_CPP, 1, m_ShadowPerFrameVSCB.GetAddressOf());
			RenderingDevice::GetSingleton()->setVSCB(PER_CAMERA_CHANGE_VS_CPP, 1, m_ShadowPerCameraVSCB.GetAddressOf());
			m_Renderer->resetCurrentShader();

			for (auto& mc : ECSFactory::GetAllModelComponent())
			{
				if ((mc.getRenderPass() & (unsigned int)RenderPass::Basic) && mc.isVisible() && IsScenery(mc))
				{
					mc.preRender(0.0f);
					mc.render(Vector3::Distance(mc.getTransformComponent()->getAbsolutePosition(), probe.position));
					mc.postRender();
				}
			}

			RenderingDevice::GetSingleton()->enableSkyDSS();
			const RenderingDevice::RasterizerState currentRS = RenderingDevice::GetSingleton()->getRSType();
			RenderingDevice::GetSingleton()->setRSType(RenderingDevice::RasterizerState::Sky);
			RenderingDevice::GetSingleton()->setCurrentRS();
			RenderingDevice::GetSingleton()->editBuffer(PerModelVSCBData(Matrix::CreateTranslation(probe.position)), skyVSCB.Get());
			for (auto& sky : ECSFactory::GetAllSkyComponent())
			{
				for (auto& [material, meshes] : sky.getSkySphere()->getMeshes())
				{
					m_Renderer->bind(sky.getSkyMaterial());
					RenderingDevice::GetSingleton()->setVSCB(PER_OBJECT_VS_CPP, 1, skyVSCB.GetAddressOf());
					for (auto& mesh : meshes)
					{
						m_Renderer->draw(mesh.m_VertexBuffer.get(), mesh.getLOD(1.0f).get());
					}
				}
			}
			RenderingDevice::GetSingleton()->setRSType(currentRS);
			RenderingDevice::GetSingleton()->disableSkyDSS();

			context->CopyResource(staging.Get(), face.Get());
			D3D11_MAPPED_SUBRESOURCE mapped;
			GFX_ERR_CHECK(context->Map(staging.Get(), 0, D3D11_MAP_READ, 0, &mapped));
			for (int y = 0; y < SIZE; y++)
			{
				const auto* row = (const DirectX::PackedVector::XMHALF4*)((const char*)mapped.pData + y * mapped.RowPitch);
				for (int x = 0; x < SIZE; x++)
				{
					const float u = (x + 0.5f) / SIZE * 2.0f - 1.0f;
					const float v = 1.0f - (y + 0.5f) / SIZE * 2.0f;
					Vector3 d = forward + right * u + up * v;
					const float weight = 1.0f / std::pow(d.LengthSquared(), 1.5f);
					d.Normalize();

					Vector3 radiance(
					    DirectX::PackedVector::XMConvertHalfToFloat(row[x].x),
					    DirectX::PackedVector::XMConvertHalfToFloat(row[x].y),
					    DirectX::PackedVector::XMConvertHalfToFloat(row[x].z));
					radiance.Clamp(Vector3::Zero, Vector3(4.0f, 4.0f, 4.0f));

					const float basis[EnvironmentLighting::COEFFICIENTS] = { 1.0f, d.y, d.z, d.x, d.x * d.y, d.y * d.z, 3.0f * d.z * d.z - 1.0f, d.x * d.z, d.x * d.x - d.y * d.y };
					for (int i = 0; i < EnvironmentLighting::COEFFICIENTS; i++)
					{
						sum[i] += radiance * (basis[i] * weight);
					}
					solidAngle += weight;
				}
			}
			context->Unmap(staging.Get(), 0);
		}

		// The squared normalisation constants of the basis, times the cosine lobe's share of each band
		// (1, 2/3, 1/4), so that the shader's plain polynomial in the normal gives irradiance / pi
		const float scale[EnvironmentLighting::COEFFICIENTS] = {
			0.079577f,
			0.238732f * 2.0f / 3.0f, 0.238732f * 2.0f / 3.0f, 0.238732f * 2.0f / 3.0f,
			1.193662f / 4.0f, 1.193662f / 4.0f, 0.099472f / 4.0f, 1.193662f / 4.0f, 0.298416f / 4.0f
		};
		for (int i = 0; i < EnvironmentLighting::COEFFICIENTS; i++)
		{
			probe.sh[i] = sum[i] * (scale[i] * 4.0f * DirectX::XM_PI / solidAngle);
		}
		probes.push_back(probe);
	}
	environment->setBaking(false);
	environment->setProbes(probes);

	RenderingDevice::GetSingleton()->setOffScreenRTVDSV();
	RenderingDevice::GetSingleton()->setViewport(&previousViewport);
	setPerCameraVSCBs();
	m_Renderer->resetCurrentShader();
}

void RenderSystem::setShadowPSBinds(const Optional<DirectionalShadow>& shadow)
{
	ShadowPSCB shadowCB;
	if (shadow)
	{
		shadowCB.lightViewProj = (shadow->view * shadow->projection).Transpose();
		shadowCB.enabled = 1;
		shadowCB.texelSize = 1.0f / m_ShadowMap->getResolution();
		shadowCB.strength = shadow->strength;
		shadowCB.normalBias = shadow->normalBias;
	}
	RenderingDevice::GetSingleton()->editBuffer(shadowCB, m_ShadowPSCB.Get());
	RenderingDevice::GetSingleton()->setPSCB(SHADOW_PS_CPP, 1, m_ShadowPSCB.GetAddressOf());
	m_ShadowMap->bindToPS(shadow.has_value());
}

void RenderSystem::updateFrustumPlanes()
{
	// With row vectors the planes come from the columns, and D3D clips z to [0, w]
	const Matrix m = m_Camera->getViewMatrix() * m_Camera->getProjectionMatrix();
	const Vector4 x(m._11, m._21, m._31, m._41);
	const Vector4 y(m._12, m._22, m._32, m._42);
	const Vector4 z(m._13, m._23, m._33, m._43);
	const Vector4 w(m._14, m._24, m._34, m._44);

	m_FrustumPlanes[0] = w + x;
	m_FrustumPlanes[1] = w - x;
	m_FrustumPlanes[2] = w + y;
	m_FrustumPlanes[3] = w - y;
	m_FrustumPlanes[4] = z;
	m_FrustumPlanes[5] = w - z;
}

bool RenderSystem::isOutsideFrustum(TransformComponent* transform, bool inFloorMirror) const
{
	const BoundingBox box = transform->getWorldSpaceBounds();
	Vector3 center = box.Center;
	// A box shows in the floor mirror when its image below the floor is in view
	center.y = inFloorMirror ? -center.y : center.y;
	const Vector3 extents = box.Extents;

	// Unusable bounds count as visible
	if (!std::isfinite(center.LengthSquared()) || !std::isfinite(extents.LengthSquared()) || extents == Vector3::Zero)
	{
		return false;
	}

	for (const Vector4& plane : m_FrustumPlanes)
	{
		const float distance = plane.x * center.x + plane.y * center.y + plane.z * center.z + plane.w;
		const float reach = std::abs(plane.x) * extents.x + std::abs(plane.y) * extents.y + std::abs(plane.z) * extents.z;
		if (distance + reach < 0.0f)
		{
			return true;
		}
	}
	return false;
}

/// Where the camera and the figures on screen are, for finding shaking in the frame log
void RenderSystem::recordPositions()
{
	const Matrix camera = m_Camera->getViewMatrix().Invert();
	FrameProfiler::value("camera", camera.Translation());
	FrameProfiler::value("look", camera.Forward());
	for (auto& mc : ECSFactory::GetAllAnimatedModelComponent())
	{
		if (mc.isVisible())
		{
			FrameProfiler::value(mc.getOwner().getFullName().c_str(), mc.getTransformComponent()->getAbsolutePosition());
		}
	}
}

void RenderSystem::update(float deltaMilliseconds)
{
	ZoneScoped;
	RenderingDevice::GetSingleton()->unbindSRVs();
	RenderingDevice::GetSingleton()->setOffScreenRTVDSV();
	m_Renderer->resetCurrentShader();

	Color clearColor = { 0.0f, 0.0f, 0.0f, 1.0f };
	float fogStart = 0.0f;
	float fogEnd = -1000.0f;
	{
		ZoneNamedN(fogCalculation, "Fog", true);
		if (!ECSFactory::GetAllFogComponent().empty())
		{
			FogComponent& firstFog = ECSFactory::GetAllFogComponent().front();
			clearColor = firstFog.getColor();

			for (auto&& fog : ECSFactory::GetAllFogComponent())
			{
				clearColor = Color::Lerp(clearColor, fog.getColor(), 0.5f);
				fogStart = fog.getNearDistance();
				fogEnd = fog.getFarDistance();
			}
		}
		Application::GetSingleton()->getWindow()->clearOffScreen(clearColor);
	}
	{
		ZoneNamedN(absoluteTransform, "Absolute Transformations", true);
		TransformSystem::GetSingleton()->calculateTransforms(SceneLoader::GetSingleton()->getRootScene());
	}
	if (EnvironmentLighting::GetSingleton()->takeBakeRequest())
	{
		ZoneNamedN(probeBake, "Light Probe Bake", true);
		bakeLightProbes();
		Application::GetSingleton()->getWindow()->clearOffScreen(clearColor);
	}
	const int shadowQuality = GraphicsSettings::Get().shadows;
	const unsigned int divisor = shadowQuality == 1 ? 2 : 1;
	if (m_ShadowMap->getResolution() != ShadowMap::RESOLUTION / divisor)
	{
		m_ShadowMap.reset(new ShadowMap(ShadowMap::RESOLUTION / divisor));
		m_LampShadows.reset(new LampShadowMaps(LampShadowMaps::RESOLUTION / divisor));
	}
	Optional<DirectionalShadow> shadow;
	if (shadowQuality != 0)
	{
		shadow = LightSystem::GetSingleton()->getDirectionalShadow(m_Camera, m_ShadowMap->getResolution());
	}
	{
		ZoneNamedN(shadowPass, "Shadow Pass", true);
		if (shadow)
		{
			FrameProfiler::Zone zone("Shadow", true);
			renderShadowPass(deltaMilliseconds, *shadow);
		}
	}
	updateFrustumPlanes();
	if (FrameProfiler::isOn())
	{
		recordPositions();
	}
	m_DrawnModelCount = 0;
	m_CulledModelCount = 0;
	{
		ZoneNamedN(stateSet, "Render PlayerState Reset", true);
		// Render geometry
		RenderingDevice::GetSingleton()->setPrimitiveTopology(D3D11_PRIMITIVE_TOPOLOGY_TRIANGLELIST);
		RenderingDevice::GetSingleton()->setCurrentRS();
		RenderingDevice::GetSingleton()->setDSS();
		RenderingDevice::GetSingleton()->setAlphaBS();

		setPerFrameVSCBs(fogStart, fogEnd);
		const Color& fogColor = clearColor;
		setPerFramePSCBs(fogColor);
		setShadowPSBinds(shadow);
	}
	{
		ZoneNamedN(worldFx, "Lamp Shadows and Reflection", true);
		renderWorldFx(deltaMilliseconds, fogStart, fogEnd);
	}
	{
		ZoneNamedN(renderPasses, "Render Passes", true);
		if (m_IsEditorRenderPassEnabled)
		{
			ZoneNamedN(editorRenderPass, "Editor Render Pass", true);
			{
				renderPassRender(deltaMilliseconds, RenderPass::Editor);
			}
		}
		{
			ZoneNamedN(basicRenderPass, "Basic Render Pass", true);
			FrameProfiler::Zone zone("Basic", true);
			renderPassRender(deltaMilliseconds, RenderPass::Basic);
		}
		{
			ZoneNamedN(decalRenderPass, "Decal Render Pass", true);
			RenderingDevice::GetSingleton()->unbindSRVs();
			RenderingDevice::GetSingleton()->setOffScreenRTVOnly();
			RenderingDevice::GetSingleton()->disableDSS();
			for (auto& decal : ECSFactory::GetAllDecalComponent())
			{
				decal.preRender(deltaMilliseconds);
				if (decal.isVisible())
				{
					Vector3 viewDistance = decal.getTransformComponent()->getAbsolutePosition() - m_Camera->getAbsolutePosition();
					decal.render(viewDistance.Length());
				}
				decal.postRender();
			}
			RenderingDevice::GetSingleton()->unbindDepthSRV();
			RenderingDevice::GetSingleton()->enableDSS();
			RenderingDevice::GetSingleton()->setOffScreenRTVDSV();
		}
		renderLines();
	}
	{
		ZoneNamedN(skyRendering, "Sky Rendering", true);
		RenderingDevice::GetSingleton()->enableSkyDSS();
		RenderingDevice::RasterizerState currentRS = RenderingDevice::GetSingleton()->getRSType();
		RenderingDevice::GetSingleton()->setRSType(RenderingDevice::RasterizerState::Sky);
		RenderingDevice::GetSingleton()->setCurrentRS();
		for (auto& sky : ECSFactory::GetAllSkyComponent())
		{
			for (auto& [material, meshes] : sky.getSkySphere()->getMeshes())
			{
				m_Renderer->bind(sky.getSkyMaterial());
				for (auto& mesh : meshes)
				{
					m_Renderer->draw(mesh.m_VertexBuffer.get(), mesh.getLOD(1.0f).get());
				}
			}
		}
		RenderingDevice::GetSingleton()->setRSType(currentRS);
		RenderingDevice::GetSingleton()->disableSkyDSS();
	}
	{
		ZoneNamedN(alphaRenderPass, "Alpha Render Pass", true);
		FrameProfiler::Zone zone("Alpha", true);
		renderPassRender(deltaMilliseconds, RenderPass::Alpha);
	}
	m_ShadowMap->unbindFromPS();
}

void RenderSystem::renderLines()
{
	if (m_CurrentFrameLines.m_Endpoints.size())
	{
		m_Renderer->bind(m_LineMaterial.get());

		enableLineRenderMode();

		VertexBuffer vb((const char*)m_CurrentFrameLines.m_Endpoints.data(), m_CurrentFrameLines.m_Endpoints.size() / 3, sizeof(float) * 3, D3D11_USAGE_IMMUTABLE, 0);
		IndexBuffer ib(m_CurrentFrameLines.m_Indices);

		m_Renderer->draw(&vb, &ib);

		m_CurrentFrameLines.m_Endpoints.clear();
		m_CurrentFrameLines.m_Indices.clear();

		resetRenderMode();
	}
}

void RenderSystem::submitLine(const Vector3& from, const Vector3& to)
{
	m_CurrentFrameLines.m_Endpoints.push_back(from.x);
	m_CurrentFrameLines.m_Endpoints.push_back(from.y);
	m_CurrentFrameLines.m_Endpoints.push_back(from.z);

	m_CurrentFrameLines.m_Endpoints.push_back(to.x);
	m_CurrentFrameLines.m_Endpoints.push_back(to.y);
	m_CurrentFrameLines.m_Endpoints.push_back(to.z);

	m_CurrentFrameLines.m_Indices.push_back(m_CurrentFrameLines.m_Indices.size());
	m_CurrentFrameLines.m_Indices.push_back(m_CurrentFrameLines.m_Indices.size());
}

void RenderSystem::submitBox(const Vector3& min, const Vector3& max)
{
	Vector3 d = max - min;
	Vector3 x = Vector3(d.x, 0.0f, 0.0f);
	Vector3 y = Vector3(0.0f, d.y, 0.0f);
	Vector3 z = Vector3(0.0f, 0.0f, d.z);

	/// Representation of all vertices
	///      [7]---------[6]
	///      /|          /|
	///     / |         / |
	///    /  |        /  |
	///  [4]--+------[5]  |
	///   |   |       |   |
	///   |   |       |   |
	///   |   |       |   |
	///   |  [3]------+--[2]
	///   |  /        |  /
	///   | /         | /
	///   |/          |/
	/// [0]----------[1]

	Vector3 corners[8];
	corners[0] = min;
	corners[1] = min + x;
	corners[2] = min + x + z;
	corners[3] = min + z;

	corners[4] = min + y;
	corners[5] = min + y + x;
	corners[6] = max;
	corners[7] = min + y + z;

	// Cube
	submitLine(corners[0], corners[1]);
	submitLine(corners[1], corners[2]);
	submitLine(corners[2], corners[3]);
	submitLine(corners[3], corners[0]);
	submitLine(corners[4], corners[5]);
	submitLine(corners[5], corners[6]);
	submitLine(corners[6], corners[7]);
	submitLine(corners[7], corners[4]);
	submitLine(corners[0], corners[4]);
	submitLine(corners[1], corners[5]);
	submitLine(corners[2], corners[6]);
	submitLine(corners[3], corners[7]);
}

void RenderSystem::submitSphere(const Vector3& center, const float& radius)
{
	Vector3 points[6];
	Vector3 x = { radius, 0.0f, 0.0f };
	Vector3 y = { 0.0f, radius, 0.0f };
	Vector3 z = { 0.0f, 0.0f, radius };

	points[0] = center + x;
	points[1] = center - x;
	points[2] = center + y;
	points[3] = center - y;
	points[4] = center + z;
	points[5] = center - z;

	for (int i = 0; i < 6; i++)
	{
		for (int j = i; j < 6; j++)
		{
			submitLine(points[i], points[j]);
		}
	}
}

void RenderSystem::submitCone(const Matrix& transform, const float& height, const float& radius)
{
	Vector3 direction;
	transform.Forward().Normalize(direction);
	Vector3 up;
	transform.Up().Normalize(up);
	up *= radius;
	Vector3 right;
	transform.Right().Normalize(right);
	right *= radius;
	Vector3 center = transform.Translation();
	Vector3 end = center + height * direction;
	submitLine(transform.Translation(), end);
	submitLine(end - up, end + up);
	submitLine(end - right, end + right);
	submitLine(end - right, end + up);
	submitLine(end - right, end - up);
	submitLine(end + right, end + up);
	submitLine(end + right, end - up);
	submitLine(center, end + up);
	submitLine(center, end - up);
	submitLine(center, end + right);
	submitLine(center, end - right);
}

void RenderSystem::enableWireframeRasterizer()
{
	RenderingDevice::GetSingleton()->setRSType(RenderingDevice::RasterizerState::Wireframe);
}

void RenderSystem::resetDefaultRasterizer()
{
	RenderingDevice::GetSingleton()->setRSType(RenderingDevice::RasterizerState::Default);
}

void RenderSystem::setPerCameraVSCBs()
{
	const Matrix& projection = getCamera()->getProjectionMatrix();
	RenderingDevice::GetSingleton()->editBuffer(projection.Transpose(), m_PerCameraChangeVSCB.Get());

	RenderingDevice::GetSingleton()->setVSCB(PER_CAMERA_CHANGE_VS_CPP, 1, m_PerCameraChangeVSCB.GetAddressOf());
}

void RenderSystem::setPerFrameVSCBs(float fogStart, float fogEnd)
{
	const Matrix& view = getCamera()->getViewMatrix();
	RenderingDevice::GetSingleton()->editBuffer(PerFrameVSCB { view.Transpose(), -fogStart, -fogEnd }, m_PerFrameVSCB.Get());

	RenderingDevice::GetSingleton()->setVSCB(PER_FRAME_VS_CPP, 1, m_PerFrameVSCB.GetAddressOf());
}

void RenderSystem::setPerCameraChangePSCBs()
{
	const Matrix& proj = getCamera()->getProjectionMatrix();
	float depthLinearizeMul = -proj.m[3][2];
	float depthLinearizeAdd = proj.m[2][2];
	if (depthLinearizeMul * depthLinearizeAdd < 0)
		depthLinearizeAdd = -depthLinearizeAdd;
	Vector2 depthUnpackConsts = { depthLinearizeMul, depthLinearizeAdd };

	float width = Application::GetSingleton()->getWindow()->getWidth();
	float height = Application::GetSingleton()->getWindow()->getHeight();
	Vector2 viewport2xPixelSize = { 2.0f / width, 2.0f / height };

	float tanHalfFOVY = 1.0f / proj.m[1][1];
	float tanHalfFOVX = 1.0f / proj.m[0][0];
	Vector2 cameraTanHalfFOV = { tanHalfFOVX, tanHalfFOVY };

	PerCameraChangePSCB perCameraChange;
	perCameraChange.DepthUnpackConsts = depthUnpackConsts;
	perCameraChange.Viewport2xPixelSize = viewport2xPixelSize;
	perCameraChange.CameraTanHalfFOV = cameraTanHalfFOV;

	RenderingDevice::GetSingleton()->editBuffer(perCameraChange, m_PerCameraChangePSCB.Get());
	RenderingDevice::GetSingleton()->setPSCB(PER_CAMERA_CHANGE_PS_CPP, 1, m_PerCameraChangePSCB.GetAddressOf());
}

void RenderSystem::setPerFramePSCBs(const Color& fogColor)
{
	PerFramePSCB perFrame;
	perFrame.lights = LightSystem::GetSingleton()->getDynamicLights();
	perFrame.fogColor = fogColor;
	RenderingDevice::GetSingleton()->editBuffer(perFrame, m_PerFramePSCB.Get());
	RenderingDevice::GetSingleton()->setPSCB(PER_FRAME_PS_CPP, 1, m_PerFramePSCB.GetAddressOf());

	PerFrameCustomPSCBData perFrameCustom;
	perFrameCustom.timeMs = Application::GetSingleton()->getAppTimer().getTimeMs();
	perFrameCustom.deltaTimeMs = Application::GetSingleton()->getAppFrameTimer().getLastFrameTime();
	perFrameCustom.resolution.x = Application::GetSingleton()->getWindow()->getWidth();
	perFrameCustom.resolution.y = Application::GetSingleton()->getWindow()->getHeight();
	perFrameCustom.mouse = InputManager::GetSingleton()->getMousePosition();
	RenderingDevice::GetSingleton()->editBuffer(perFrameCustom, m_PerFrameCustomPSCB.Get());
	RenderingDevice::GetSingleton()->setPSCB(CUSTOM_PER_FRAME_PS_CPP, 1, m_PerFrameCustomPSCB.GetAddressOf());
}

void RenderSystem::setPerScenePSCBs()
{
	TransformSystem::GetSingleton()->calculateTransforms(SceneLoader::GetSingleton()->getRootScene());
	updateStaticLights();
}

void RenderSystem::updateStaticLights()
{
	PerScenePSCB perScene;
	perScene.staticLights = LightSystem::GetSingleton()->getStaticPointLights();
	RenderingDevice::GetSingleton()->editBuffer(perScene, m_PerScenePSCB.Get());

	RenderingDevice::GetSingleton()->setPSCB(PER_SCENE_PS_CPP, 1, m_PerScenePSCB.GetAddressOf());
}

void RenderSystem::updatePerSceneBinds()
{
	setPerScenePSCBs();
}

void RenderSystem::enableLineRenderMode()
{
	RenderingDevice::GetSingleton()->setPrimitiveTopology(D3D11_PRIMITIVE_TOPOLOGY_LINELIST);
}

void RenderSystem::resetRenderMode()
{
	RenderingDevice::GetSingleton()->setPrimitiveTopology(D3D11_PRIMITIVE_TOPOLOGY_TRIANGLELIST);
}

void RenderSystem::setCamera(CameraComponent* camera)
{
	if (camera)
	{
		m_Camera = camera;
		setPerCameraVSCBs();
		setPerCameraChangePSCBs();
	}
}

void RenderSystem::restoreCamera()
{
	if (SceneLoader::GetSingleton()->getRootScene())
	{
		setCamera(SceneLoader::GetSingleton()->getRootScene()->getEntity().getComponent<CameraComponent>());
	}
}

Variant RenderSystem::onOpenedScene(const Event* event)
{
	updatePerSceneBinds();
	EnvironmentLighting::GetSingleton()->load();
	return true;
}

void RenderSystem::draw()
{
	System::draw();

	ImGui::Columns(2);

	ImGui::Text("Camera");
	ImGui::NextColumn();
	if (ImGui::BeginCombo("##Camera", RenderSystem::GetSingleton()->getCamera()->getOwner().getFullName().c_str()))
	{
		for (auto& camera : ECSFactory::GetAllCameraComponent())
		{
			if (ImGui::MenuItem(camera.getOwner().getFullName().c_str()))
			{
				RenderSystem::GetSingleton()->setCamera(&camera);
			}
		}

		ImGui::EndCombo();
	}
	ImGui::NextColumn();
	ImGui::Columns(1);

	ImGui::Checkbox("Frustum Culling", &m_IsFrustumCullingEnabled);
	ImGui::Text("Models drawn: %u, culled: %u", m_DrawnModelCount, m_CulledModelCount);

	if (ImGui::Button("Update Static Lights"))
	{
		updatePerSceneBinds();
	}
}
