#pragma once

#include "common.h"

#include "PostProcess.h"
#include "ASSAO.h"
#include "shader.h"

class CameraComponent;

struct PostProcessingDetails
{
	bool isPostProcessing = false;
	bool isGodRays = false;
	bool isASSAO = false;
	bool isBloom = false;
	bool isSepia = false;
	bool isMonochrome = false;
	bool isGaussianBlur = false;
	bool isToneMap = false;
	bool isFXAA = false;
	int godRaysNumSamples = 100;
	float godRaysDensity = 1.0f;
	float godRaysWeight = 0.01f;
	float godRaysDecay = 1.0f;
	float godRaysExposure = 1.0f;
	float assaoRadius = 1.2f;
	float assaoDetailShadowStrength = 0.5f;
	int assaoBlurPassCount = 2;
	float assaoFadeOutFrom = 50.0f;
	float assaoFadeOutTo = 300.0f;
	float assaoHorizonAngleThreshold = 0.06f;
	int assaoQualityLevel = 2;
	float assaoShadowClamp = 0.98f;
	float assaoShadowMultiplier = 1.0f;
	float assaoShadowPower = 1.5f;
	float assaoSharpness = 0.98f;
	float assaoAdaptiveQualityLimit = 0.45f;
	float bloomThreshold = 0.8f;
	float bloomSize = 1.0f;
	float bloomBrightness = 1.0f;
	float bloomValue = 1.0f;
	float bloomBase = 1.0f;
	float bloomSaturation = 1.0f;
	float bloomBaseSaturation = 1.0f;
	float gaussianBlurMultiplier = 1.0f;
	float toneMapExposure = 0.0f;
	int toneMapOperator = 0;
	int toneMapTransferFunction = 0;
	float toneMapWhiteNits = 200.0f;
	Map<String, bool> customPostProcessing;
	/// Handed to the custom post processing shaders as a float4 at register b0
	float gradeStyle = 0.0f;
	float gradeCombat = 0.0f;
	float gradeImpact = 0.0f;
	float gradeGrain = 0.0f;
	/// Strength of the stylisation in the custom post processing shaders, 0 to 1
	float gradeStylise = 0.0f;
	/// Which stylisation they use (0 their own default) and three strengths of it, 1 as designed.
	/// Set at run time, not saved with the scene
	float gradeCollage = 0.0f;
	float gradeCollageA = 1.0f;
	float gradeCollageB = 1.0f;
	float gradeCollageC = 1.0f;
	/// Mirrors the scene in the floor plane y = 0 for wet surfaces
	bool isPlanarReflections = false;
	/// Shadow maps for the static lamps nearest the camera
	bool isLampShadows = false;
};

/// The player's graphics choices, which override what a scene's camera switches on or off. The scene keeps
/// how an effect looks (radius, strength). -1 leaves the scene's choice, as in the editor
struct GraphicsSettings
{
	/// 0 off, 1 low, 2 high
	int ambientOcclusion = -1;
	/// 0 off, 1 FXAA
	int antiAliasing = -1;
	int bloom = -1;
	/// 0 off, 1 low (smaller maps), 2 high
	int shadows = -1;
	/// Mirror image in the floor: 0 off, 1 on
	int reflections = -1;
	/// 0 drops the stylisation of the custom post processing shaders
	int stylise = -1;
	bool vsync = false;
	/// Frames per second, 0 for no limit
	int frameCap = 0;

	static GraphicsSettings& Get();

	void apply(PostProcessingDetails& details) const;
};

class PostProcess
{
public:
	virtual ~PostProcess() = default;

	/// Performs the post processing step. The source for next post process step is altered when a post process step takes place.
	virtual void draw(CameraComponent* camera, ID3D11ShaderResourceView*& nextSource) = 0;
};

class CustomPostProcess : public PostProcess
{
	Vector<Ptr<PostProcess>> m_PostProcesses;

	EventBinder<CustomPostProcess> m_Binder;

	BufferFormat s_BufferFormat;

	Ptr<Shader> shader;

	Microsoft::WRL::ComPtr<ID3D11Buffer> m_ParamsCB;

	Microsoft::WRL::ComPtr<ID3D11RenderTargetView> m_CacheRTV;
	Microsoft::WRL::ComPtr<ID3D11ShaderResourceView> m_CacheSRV;

	Variant loadRTVAndSRV(const Event* event);

public:
	String m_PostProcessPath;

	CustomPostProcess(const String& path);

	void draw(CameraComponent* camera, ID3D11ShaderResourceView*& nextSource) override;
};

class PostProcessor
{
	Vector<Ptr<PostProcess>> m_PostProcesses;

	Ptr<DirectX::BasicPostProcess> m_BasicPostProcess;

public:
	PostProcessor();
	PostProcessor(PostProcessor&) = delete;
	~PostProcessor() = default;

	void draw(CameraComponent* camera);

	friend class PostProcessSystem;
};
