#pragma once

#include "core/renderer/renderer.h"
#include "core/renderer/render_pass.h"
#include "core/renderer/shadow_map.h"
#include "core/resource_files/basic_material_resource_file.h"
#include "main/window.h"
#include "framework/components/visual/camera_component.h"
#include "components/visual/model/model_component.h"
#include "components/visual/model/animated_model_component.h"
#include "components/visual/model/sprite_component.h"
#include "transform_system.h"
#include "light_system.h"

#include "ASSAO/ASSAO.h"

/// Responsible for handling all the rendering in the editor.
class RenderSystem : public System
{
	EventBinder<RenderSystem> m_Binder;

	struct LineRequests
	{
		Vector<float> m_Endpoints;
		Vector<unsigned short> m_Indices;
	};

	CameraComponent* m_Camera;

	Ptr<Renderer> m_Renderer;

	Ref<BasicMaterialResourceFile> m_LineMaterial;
	LineRequests m_CurrentFrameLines;

	Microsoft::WRL::ComPtr<ID3D11Buffer> m_PerFrameVSCB;
	Microsoft::WRL::ComPtr<ID3D11Buffer> m_PerCameraChangeVSCB;

	Microsoft::WRL::ComPtr<ID3D11Buffer> m_PerCameraChangePSCB;
	Microsoft::WRL::ComPtr<ID3D11Buffer> m_PerFrameCustomPSCB;
	Microsoft::WRL::ComPtr<ID3D11Buffer> m_PerFramePSCB;
	Microsoft::WRL::ComPtr<ID3D11Buffer> m_PerScenePSCB;

	Ptr<ShadowMap> m_ShadowMap;
	Microsoft::WRL::ComPtr<ID3D11Buffer> m_ShadowPerFrameVSCB;
	Microsoft::WRL::ComPtr<ID3D11Buffer> m_ShadowPerCameraVSCB;
	Microsoft::WRL::ComPtr<ID3D11Buffer> m_ShadowPSCB;

	Ptr<LampShadowMaps> m_LampShadows;
	Ptr<PlanarReflection> m_Reflection;
	Microsoft::WRL::ComPtr<ID3D11Buffer> m_WorldFxPSCB;

	bool m_IsFrustumCullingEnabled;
	/// World space planes of the camera frustum, normals pointing inwards
	Vector4 m_FrustumPlanes[6];
	unsigned int m_DrawnModelCount;
	unsigned int m_CulledModelCount;

	bool m_IsEditorRenderPassEnabled;

	RenderSystem();
	RenderSystem(RenderSystem&) = delete;

	void recordPositions();
	void renderPassRender(float deltaMilliseconds, RenderPass renderPass);
	void renderShadowPass(float deltaMilliseconds, const DirectionalShadow& shadow);
	void setShadowPSBinds(const Optional<DirectionalShadow>& shadow);
	void renderDepthCasters(float deltaMilliseconds, const Vector3* skipAround);
	/// Fills the lamp shadow maps and the mirrored image, and hands both to the pixel shaders
	void renderWorldFx(float deltaMilliseconds, float fogStart, float fogEnd);

	float m_WorldFade = 0.0f;
	Vector2 m_FadeKeepFirst;
	Vector2 m_FadeKeepSecond;
	void updateFrustumPlanes();
	bool isOutsideFrustum(TransformComponent* transform, bool inFloorMirror = false) const;

	/// Captures every light probe of the scene and hands the result to EnvironmentLighting
	void bakeLightProbes();
	Variant onOpenedScene(const Event* event);

public:
	/// Fades everything but the surroundings of two spots on the ground (basic_pixel_shader.hlsl). 0 is off, 1 gone
	void setWorldFade(float amount, const Vector2& keepFirst, const Vector2& keepSecond);

	static RenderSystem* GetSingleton();

	void setConfig(const SceneSettings& sceneSettings) override;
	void update(float deltaMilliseconds) override;
	void renderLines();

	void submitLine(const Vector3& from, const Vector3& to);

	void submitBox(const Vector3& min, const Vector3& max);
	void submitSphere(const Vector3& center, const float& radius);
	void submitCone(const Matrix& transform, const float& height, const float& radius);

	void recoverLostDevice();

	void setCamera(CameraComponent* camera);
	void restoreCamera();

	void enableWireframeRasterizer();
	void resetDefaultRasterizer();

	void setPerCameraVSCBs();
	void setPerFrameVSCBs(float fogStart, float fogEnd);
	void setPerCameraChangePSCBs();
	void setPerFramePSCBs(const Color& fogColor);
	void setPerScenePSCBs();
	void updateStaticLights();
	void updatePerSceneBinds();

	void setIsEditorRenderPass(bool enabled) { m_IsEditorRenderPassEnabled = enabled; }

	void enableLineRenderMode();
	void resetRenderMode();

	CameraComponent* getCamera() const { return m_Camera; }
	Renderer* getRenderer() const { return m_Renderer.get(); }

	void draw() override;
};
