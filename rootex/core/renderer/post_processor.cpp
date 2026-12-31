#include "post_processor.h"

#include "application.h"
#include "core/renderer/rendering_device.h"
#include "framework/ecs_factory.h"
#include "framework/components/visual/camera_component.h"
#include "framework/components/visual/light/directional_light_component.h"
#include "vertex_buffer.h"
#include "index_buffer.h"
#include "shader.h"

#include "frame_profiler.h"

#include "Tracy.hpp"

GraphicsSettings& GraphicsSettings::Get()
{
	static GraphicsSettings settings;
	return settings;
}

void GraphicsSettings::apply(PostProcessingDetails& details) const
{
	if (ambientOcclusion >= 0)
	{
		details.isASSAO = ambientOcclusion > 0;
		details.assaoQualityLevel = ambientOcclusion > 1 ? 2 : 0;
	}
	if (antiAliasing >= 0)
	{
		details.isFXAA = antiAliasing > 0;
	}
	if (bloom >= 0)
	{
		details.isBloom = bloom > 0;
	}
	if (shadows >= 0)
	{
		details.isLampShadows = shadows > 0;
	}
	if (reflections >= 0)
	{
		details.isPlanarReflections = reflections > 0;
	}
	if (stylise == 0)
	{
		details.gradeStylise = 0.0f;
	}
	// A scene which switches all post processing off still gets the effects asked for
	if (ambientOcclusion > 0 || antiAliasing > 0 || bloom > 0)
	{
		details.isPostProcessing = true;
	}
}

class ASSAOPostProcess : public PostProcess
{
	ASSAO_Effect* m_ASSAO = nullptr;

public:
	ASSAOPostProcess()
	{
		const FileBuffer& assaoShader = OS::LoadFileContents("rootex/vendor/ASSAO/ASSAO.hlsl");
		ASSAO_CreateDescDX11 assaoDesc(RenderingDevice::GetSingleton()->getDevice(), assaoShader.data(), assaoShader.size());
		m_ASSAO = ASSAO_Effect::CreateInstance(&assaoDesc);
	}

	~ASSAOPostProcess()
	{
		ASSAO_Effect::DestroyInstance(m_ASSAO);
	}

	void draw(CameraComponent* camera, ID3D11ShaderResourceView*& nextSource) override
	{
		const PostProcessingDetails& postProcessingDetails = camera->getRenderedPostProcessingDetails();
		if (postProcessingDetails.isASSAO)
		{
			RenderingDevice::GetSingleton()->unbindSRVs();
			RenderingDevice::GetSingleton()->setOffScreenRTVOnly();

			ASSAO_InputsDX11 assaoInputs;
			assaoInputs.ViewportX = 0;
			assaoInputs.ViewportY = 0;
			assaoInputs.ViewportHeight = Application::GetSingleton()->getWindow()->getHeight();
			assaoInputs.ViewportWidth = Application::GetSingleton()->getWindow()->getWidth();
			assaoInputs.ProjectionMatrix = *reinterpret_cast<ASSAO_Float4x4*>(&camera->getProjectionMatrix());
			assaoInputs.MatricesRowMajorOrder = true;
			assaoInputs.DrawOpaque = false;
			assaoInputs.DeviceContext = RenderingDevice::GetSingleton()->getContext();
			assaoInputs.DepthSRV = RenderingDevice::GetSingleton()->getDepthSSRV().Get();
			assaoInputs.NormalSRV = nullptr;
			assaoInputs.OverrideOutputRTV = nullptr;
			ASSAO_Settings assaoSettings;
			assaoSettings.Radius = postProcessingDetails.assaoRadius;
			assaoSettings.DetailShadowStrength = postProcessingDetails.assaoDetailShadowStrength;
			assaoSettings.BlurPassCount = postProcessingDetails.assaoBlurPassCount;
			assaoSettings.FadeOutFrom = postProcessingDetails.assaoFadeOutFrom;
			assaoSettings.FadeOutTo = postProcessingDetails.assaoFadeOutTo;
			assaoSettings.HorizonAngleThreshold = postProcessingDetails.assaoHorizonAngleThreshold;
			assaoSettings.QualityLevel = postProcessingDetails.assaoQualityLevel;
			assaoSettings.ShadowClamp = postProcessingDetails.assaoShadowClamp;
			assaoSettings.ShadowMultiplier = postProcessingDetails.assaoShadowMultiplier;
			assaoSettings.ShadowPower = postProcessingDetails.assaoShadowPower;
			assaoSettings.Sharpness = postProcessingDetails.assaoSharpness;
			assaoSettings.AdaptiveQualityLimit = postProcessingDetails.assaoAdaptiveQualityLimit;
			m_ASSAO->Draw(assaoSettings, &assaoInputs);

			RenderingDevice::GetSingleton()->setOffScreenRTVDSV();

			nextSource = nextSource;
		}
	}
};

class GodRaysPostProcess : public PostProcess
{
	EventBinder<GodRaysPostProcess> m_Binder;

	Ptr<Shader> m_GodRaysShader;

	Microsoft::WRL::ComPtr<ID3D11RenderTargetView> m_CacheRTV;
	Microsoft::WRL::ComPtr<ID3D11ShaderResourceView> m_CacheSRV;

	Microsoft::WRL::ComPtr<ID3D11SamplerState> m_GodRaysSS;

	Ptr<VertexBuffer> m_FrameVertexBuffer;
	Ptr<IndexBuffer> m_FrameIndexBuffer;

	Microsoft::WRL::ComPtr<ID3D11Buffer> m_GodRaysPSCB;

	Variant loadRTVAndSRV(const Event* event)
	{
		RenderingDevice::GetSingleton()->createRTVAndSRV(m_CacheRTV, m_CacheSRV);
		return true;
	}

public:
	GodRaysPostProcess()
	{
		m_Binder.bind(RootexEvents::WindowResized, this, &GodRaysPostProcess::loadRTVAndSRV);

		if (!m_GodRaysShader)
		{
			BufferFormat godRaysFormat;
			godRaysFormat.push(VertexBufferElement::Type::FloatFloatFloat, "POSITION", D3D11_INPUT_PER_VERTEX_DATA, 0, false, 0);
			godRaysFormat.push(VertexBufferElement::Type::FloatFloat, "TEXCOORD", D3D11_INPUT_PER_VERTEX_DATA, 0, false, 0);
			m_GodRaysShader.reset(new Shader("rootex/core/renderer/shaders/custom_post_processing_vertex_shader.hlsl", "rootex/core/renderer/shaders/god_rays_pixel_shader.hlsl", godRaysFormat));
		}

		m_GodRaysSS = RenderingDevice::GetSingleton()->createSS(RenderingDevice::SamplerState::Default);

		loadRTVAndSRV(nullptr);

		Vector<GodRaysData> godRaysData = {
			// Position                    // Texcoord
			{ Vector3(-1.0f, -1.0f, 0.0f), Vector2(0.0f, 1.0f) },
			{ Vector3(1.0f, -1.0f, 0.0f), Vector2(1.0f, 1.0f) },
			{ Vector3(1.0f, 1.0f, 0.0f), Vector2(1.0f, 0.0f) },
			{ Vector3(-1.0f, 1.0f, 0.0f), Vector2(0.0f, 0.0f) }
		};
		m_FrameVertexBuffer.reset(new VertexBuffer((const char*)godRaysData.data(), godRaysData.size(), sizeof(GodRaysData), D3D11_USAGE_IMMUTABLE, 0));

		Vector<unsigned int> godRaysDataIndices = {
			0, 2, 1,
			0, 3, 2
		};
		m_FrameIndexBuffer.reset(new IndexBuffer(godRaysDataIndices));

		m_GodRaysPSCB = RenderingDevice::GetSingleton()->createBuffer<PSGodRaysCB>(PSGodRaysCB(), D3D11_BIND_CONSTANT_BUFFER, D3D11_USAGE_DYNAMIC, D3D11_CPU_ACCESS_WRITE);
	}

	void draw(CameraComponent* camera, ID3D11ShaderResourceView*& nextSource) override
	{
		const PostProcessingDetails& postProcessingDetails = camera->getRenderedPostProcessingDetails();
		if (postProcessingDetails.isGodRays)
		{
			ComponentArray<DirectionalLightComponent>& directionalLightComponents = ECSFactory::GetAllDirectionalLightComponent();
			if (directionalLightComponents.size() > 0)
			{
				if (directionalLightComponents.size() > 1)
				{
					WARN("Directional lights specified are greater than 1. Using only the first directional light found.");
				}

				DirectionalLightComponent& sun = directionalLightComponents[0];

				RenderingDevice::GetSingleton()->unbindSRVs();
				RenderingDevice::GetSingleton()->setRTV(m_CacheRTV.Get());

				m_FrameVertexBuffer->bind();
				m_FrameIndexBuffer->bind();
				m_GodRaysShader->bind();

				RenderingDevice::GetSingleton()->setPSSS(0, 1, m_GodRaysSS.GetAddressOf());

				const Matrix& view = camera->getViewMatrix();
				const Matrix& proj = camera->getProjectionMatrix();
				const Matrix& model = sun.getTransformComponent()->getAbsoluteTransform();

				Matrix mvp = model * view * proj;
				Vector4 dc = Vector4::Transform(Vector4(0.0f, 0.0f, 0.0f, 1.0f), mvp);
				Vector3 ndc = Vector3(dc.x, -dc.y, dc.z) / dc.w;
				Vector3 sunScreenSpacePos = ndc / 2.0f + Vector3(0.5f, 0.5f, 0.5f);

				PSGodRaysCB cb;
				cb.sunScreenSpacePos = sunScreenSpacePos;
				cb.numSamples = postProcessingDetails.godRaysNumSamples;
				cb.density = postProcessingDetails.godRaysDensity;
				cb.weight = postProcessingDetails.godRaysWeight;
				cb.decay = postProcessingDetails.godRaysDecay;
				cb.exposure = postProcessingDetails.godRaysExposure;
				RenderingDevice::GetSingleton()->editBuffer<PSGodRaysCB>(cb, m_GodRaysPSCB.Get());
				RenderingDevice::GetSingleton()->setPSCB(GOD_RAYS_PS_CPP, 1, m_GodRaysPSCB.GetAddressOf());

				RenderingDevice::GetSingleton()->setPSSRV(0, 1, &nextSource);
				RenderingDevice::GetSingleton()->setPSSRV(1, 1, RenderingDevice::GetSingleton()->getStencilSRV().GetAddressOf());

				RenderingDevice::GetSingleton()->drawIndexed(m_FrameIndexBuffer->getCount());

				nextSource = m_CacheSRV.Get();
			}
		}
	};
};

class GaussianPostProcess : public PostProcess
{
	EventBinder<GaussianPostProcess> m_Binder;

	Ptr<DirectX::BasicPostProcess> m_BasicPostProcess;

	Microsoft::WRL::ComPtr<ID3D11RenderTargetView> m_CacheRTV;
	Microsoft::WRL::ComPtr<ID3D11ShaderResourceView> m_CacheSRV;

	Variant loadRTVAndSRV(const Event* event)
	{
		RenderingDevice::GetSingleton()->createRTVAndSRV(m_CacheRTV, m_CacheSRV);
		return true;
	}

public:
	GaussianPostProcess()
	{
		m_Binder.bind(RootexEvents::WindowResized, this, &GaussianPostProcess::loadRTVAndSRV);

		loadRTVAndSRV(nullptr);

		m_BasicPostProcess.reset(new DirectX::BasicPostProcess(RenderingDevice::GetSingleton()->getDevice()));
	}

	void draw(CameraComponent* camera, ID3D11ShaderResourceView*& nextSource) override
	{
		const PostProcessingDetails& postProcessingDetails = camera->getRenderedPostProcessingDetails();
		if (postProcessingDetails.isGaussianBlur)
		{
			RenderingDevice::GetSingleton()->unbindSRVs();
			RenderingDevice::GetSingleton()->setRTV(m_CacheRTV.Get());

			m_BasicPostProcess->SetEffect(DirectX::BasicPostProcess::Effect::GaussianBlur_5x5);
			m_BasicPostProcess->SetSourceTexture(nextSource);
			m_BasicPostProcess->SetGaussianParameter(postProcessingDetails.gaussianBlurMultiplier);
			m_BasicPostProcess->Process(RenderingDevice::GetSingleton()->getContext());

			nextSource = m_CacheSRV.Get();
		}
	}
};

class MonochromePostProcess : public PostProcess
{
	EventBinder<MonochromePostProcess> m_Binder;

	Ptr<DirectX::BasicPostProcess> m_BasicPostProcess;

	Microsoft::WRL::ComPtr<ID3D11RenderTargetView> m_CacheRTV;
	Microsoft::WRL::ComPtr<ID3D11ShaderResourceView> m_CacheSRV;

	Variant loadRTVAndSRV(const Event* event)
	{
		RenderingDevice::GetSingleton()->createRTVAndSRV(m_CacheRTV, m_CacheSRV);
		return true;
	}

public:
	MonochromePostProcess()
	{
		m_Binder.bind(RootexEvents::WindowResized, this, &MonochromePostProcess::loadRTVAndSRV);

		loadRTVAndSRV(nullptr);

		m_BasicPostProcess.reset(new DirectX::BasicPostProcess(RenderingDevice::GetSingleton()->getDevice()));
	}

	void draw(CameraComponent* camera, ID3D11ShaderResourceView*& nextSource) override
	{
		const PostProcessingDetails& postProcessingDetails = camera->getRenderedPostProcessingDetails();
		if (postProcessingDetails.isMonochrome)
		{
			RenderingDevice::GetSingleton()->unbindSRVs();
			RenderingDevice::GetSingleton()->setRTV(m_CacheRTV.Get());

			m_BasicPostProcess->SetEffect(DirectX::BasicPostProcess::Effect::Monochrome);
			m_BasicPostProcess->SetSourceTexture(nextSource);
			m_BasicPostProcess->Process(RenderingDevice::GetSingleton()->getContext());

			nextSource = m_CacheSRV.Get();
		}
	}
};

class SepiaPostProcess : public PostProcess
{
	EventBinder<SepiaPostProcess> m_Binder;

	Ptr<DirectX::BasicPostProcess> m_BasicPostProcess;

	Microsoft::WRL::ComPtr<ID3D11RenderTargetView> m_CacheRTV;
	Microsoft::WRL::ComPtr<ID3D11ShaderResourceView> m_CacheSRV;

	Variant loadRTVAndSRV(const Event* event)
	{
		RenderingDevice::GetSingleton()->createRTVAndSRV(m_CacheRTV, m_CacheSRV);
		return true;
	}

public:
	SepiaPostProcess()
	{
		m_Binder.bind(RootexEvents::WindowResized, this, &SepiaPostProcess::loadRTVAndSRV);

		loadRTVAndSRV(nullptr);

		m_BasicPostProcess.reset(new DirectX::BasicPostProcess(RenderingDevice::GetSingleton()->getDevice()));
	}

	void draw(CameraComponent* camera, ID3D11ShaderResourceView*& nextSource) override
	{
		const PostProcessingDetails& postProcessingDetails = camera->getRenderedPostProcessingDetails();
		if (postProcessingDetails.isSepia)
		{
			RenderingDevice::GetSingleton()->unbindSRVs();
			RenderingDevice::GetSingleton()->setRTV(m_CacheRTV.Get());

			m_BasicPostProcess->SetEffect(DirectX::BasicPostProcess::Effect::Sepia);
			m_BasicPostProcess->SetSourceTexture(nextSource);
			m_BasicPostProcess->Process(RenderingDevice::GetSingleton()->getContext());

			nextSource = m_CacheSRV.Get();
		}
	}
};

class BloomPostProcess : public PostProcess
{
	EventBinder<BloomPostProcess> m_Binder;

	Ptr<DirectX::BasicPostProcess> m_BasicPostProcess;
	Ptr<DirectX::DualPostProcess> m_DualPostProcess;
	Microsoft::WRL::ComPtr<ID3D11PixelShader> m_ExtractShader;
	Microsoft::WRL::ComPtr<ID3D11Buffer> m_ExtractBuffer;

	struct Target
	{
		Microsoft::WRL::ComPtr<ID3D11RenderTargetView> rtv;
		Microsoft::WRL::ComPtr<ID3D11ShaderResourceView> srv;
		float width = 1.0f;
		float height = 1.0f;
	};

	/// Bright parts at half size, then a tight glow at a quarter and a wide one at an eighth, each blurred back and forth
	Target m_Extract;
	Target m_Tight[2];
	Target m_Wide[2];
	Target m_Combined;
	Target m_Cache;

	static void Create(Target& target, unsigned int downscale)
	{
		RenderingDevice::GetSingleton()->createRTVAndSRV(target.rtv, target.srv, downscale);

		Microsoft::WRL::ComPtr<ID3D11Resource> resource;
		target.srv->GetResource(&resource);
		Microsoft::WRL::ComPtr<ID3D11Texture2D> texture;
		resource.As(&texture);
		D3D11_TEXTURE2D_DESC desc;
		texture->GetDesc(&desc);
		target.width = (float)desc.Width;
		target.height = (float)desc.Height;
	}

	Variant loadRTVAndSRV(const Event* event)
	{
		Create(m_Extract, 2);
		for (int i = 0; i < 2; i++)
		{
			Create(m_Tight[i], 4);
			Create(m_Wide[i], 8);
		}
		Create(m_Combined, 1);
		Create(m_Cache, 1);
		return true;
	}

	void bindTarget(const Target& target)
	{
		RenderingDevice::GetSingleton()->unbindSRVs();
		RenderingDevice::GetSingleton()->setRTV(target.rtv);
		const D3D11_VIEWPORT viewport = { 0.0f, 0.0f, target.width, target.height, 0.0f, 1.0f };
		RenderingDevice::GetSingleton()->setViewport(&viewport);
	}

	void apply(DirectX::BasicPostProcess::Effect effect, ID3D11ShaderResourceView* source, const Target& target)
	{
		bindTarget(target);
		m_BasicPostProcess->SetEffect(effect);
		m_BasicPostProcess->SetSourceTexture(source);
		m_BasicPostProcess->Process(RenderingDevice::GetSingleton()->getContext());
	}

	/// Draws with DirectXTK's full screen triangle and our own extract in place of its pixel shader
	void extract(float threshold, ID3D11ShaderResourceView* source, const Target& target)
	{
		ID3D11DeviceContext* context = RenderingDevice::GetSingleton()->getContext();
		const float constants[4] = { threshold, 0.0f, 0.0f, 0.0f };
		context->UpdateSubresource(m_ExtractBuffer.Get(), 0, nullptr, constants, 0, 0);

		bindTarget(target);
		m_BasicPostProcess->SetEffect(DirectX::BasicPostProcess::Effect::Copy);
		m_BasicPostProcess->SetSourceTexture(source);
		m_BasicPostProcess->Process(context, [&]() {
			context->PSSetShader(m_ExtractShader.Get(), nullptr, 0);
			context->PSSetConstantBuffers(0, 1, m_ExtractBuffer.GetAddressOf());
		});
	}

	void blur(Target (&targets)[2], float size, float brightness)
	{
		for (int i = 0; i < 2; i++)
		{
			m_BasicPostProcess->SetBloomBlurParameters(true, size, brightness);
			apply(DirectX::BasicPostProcess::Effect::BloomBlur, targets[0].srv.Get(), targets[1]);
			m_BasicPostProcess->SetBloomBlurParameters(false, size, brightness);
			apply(DirectX::BasicPostProcess::Effect::BloomBlur, targets[1].srv.Get(), targets[0]);
		}
	}

public:
	BloomPostProcess()
	{
		m_Binder.bind(RootexEvents::WindowResized, this, &BloomPostProcess::loadRTVAndSRV);

		loadRTVAndSRV(nullptr);

		m_BasicPostProcess.reset(new DirectX::BasicPostProcess(RenderingDevice::GetSingleton()->getDevice()));
		m_DualPostProcess.reset(new DirectX::DualPostProcess(RenderingDevice::GetSingleton()->getDevice()));

		Microsoft::WRL::ComPtr<ID3DBlob> blob = RenderingDevice::GetSingleton()->compileShader("rootex/core/renderer/shaders/bloom_extract_pixel_shader.hlsl", "main", "ps_4_0");
		ID3D11Device* device = RenderingDevice::GetSingleton()->getDevice();
		if (FAILED(device->CreatePixelShader(blob->GetBufferPointer(), blob->GetBufferSize(), nullptr, &m_ExtractShader)))
		{
			ERR("Could not create the bloom extract pass");
		}
		const CD3D11_BUFFER_DESC bufferDesc(16, D3D11_BIND_CONSTANT_BUFFER);
		if (FAILED(device->CreateBuffer(&bufferDesc, nullptr, &m_ExtractBuffer)))
		{
			ERR("Could not create the bloom extract pass");
		}
	}

	void draw(CameraComponent* camera, ID3D11ShaderResourceView*& nextSource) override
	{
		const PostProcessingDetails& details = camera->getRenderedPostProcessingDetails();
		if (!details.isBloom)
		{
			return;
		}

		UINT viewportCount = 1;
		D3D11_VIEWPORT screen;
		RenderingDevice::GetSingleton()->getContext()->RSGetViewports(&viewportCount, &screen);

		extract(details.bloomThreshold, nextSource, m_Extract);
		apply(DirectX::BasicPostProcess::Effect::Copy, m_Extract.srv.Get(), m_Tight[0]);
		blur(m_Tight, details.bloomSize, details.bloomBrightness);
		apply(DirectX::BasicPostProcess::Effect::Copy, m_Tight[0].srv.Get(), m_Wide[0]);
		blur(m_Wide, details.bloomSize, details.bloomBrightness);

		RenderingDevice::GetSingleton()->setViewport(&screen);

		// Plain addition. DirectXTK's BloomCombine darkens each channel of the image by that channel of the glow,
		// which on HDR values swaps hues: a magenta burst comes out green, an orange one blue or black
		auto combine = [&](ID3D11ShaderResourceView* base, const Target& glow, float strength, float baseStrength, const Target& target) {
			bindTarget(target);
			RenderingDevice::GetSingleton()->setViewport(&screen);
			m_DualPostProcess->SetEffect(DirectX::DualPostProcess::Effect::Merge);
			m_DualPostProcess->SetSourceTexture(base);
			m_DualPostProcess->SetSourceTexture2(glow.srv.Get());
			m_DualPostProcess->SetMergeParameters(baseStrength, strength);
			m_DualPostProcess->Process(RenderingDevice::GetSingleton()->getContext());
		};
		combine(nextSource, m_Tight[0], details.bloomValue, details.bloomBase, m_Combined);
		combine(m_Combined.srv.Get(), m_Wide[0], details.bloomValue * 0.8f, 1.0f, m_Cache);

		nextSource = m_Cache.srv.Get();
	}
};

class ToneMapPostProcess : public PostProcess
{
	EventBinder<ToneMapPostProcess> m_Binder;

	Ptr<DirectX::ToneMapPostProcess> m_ToneMapPostProcess;

	Microsoft::WRL::ComPtr<ID3D11RenderTargetView> m_CacheRTV;
	Microsoft::WRL::ComPtr<ID3D11ShaderResourceView> m_CacheSRV;

	Variant loadRTVAndSRV(const Event* event)
	{
		RenderingDevice::GetSingleton()->createRTVAndSRV(m_CacheRTV, m_CacheSRV);
		return true;
	}

public:
	ToneMapPostProcess()
	{
		m_Binder.bind(RootexEvents::WindowResized, this, &ToneMapPostProcess::loadRTVAndSRV);

		loadRTVAndSRV(nullptr);

		m_ToneMapPostProcess.reset(new DirectX::ToneMapPostProcess(RenderingDevice::GetSingleton()->getDevice()));
	}

	void draw(CameraComponent* camera, ID3D11ShaderResourceView*& nextSource) override
	{
		const PostProcessingDetails& postProcessingDetails = camera->getRenderedPostProcessingDetails();
		if (postProcessingDetails.isToneMap)
		{
			RenderingDevice::GetSingleton()->unbindSRVs();
			RenderingDevice::GetSingleton()->setRTV(m_CacheRTV.Get());

			m_ToneMapPostProcess->SetOperator((DirectX::ToneMapPostProcess::Operator)postProcessingDetails.toneMapOperator);
			m_ToneMapPostProcess->SetHDRSourceTexture(nextSource);
			m_ToneMapPostProcess->SetExposure(postProcessingDetails.toneMapExposure);
			m_ToneMapPostProcess->SetTransferFunction((DirectX::ToneMapPostProcess::TransferFunction)postProcessingDetails.toneMapTransferFunction);
			m_ToneMapPostProcess->SetST2084Parameter(postProcessingDetails.toneMapWhiteNits);
			m_ToneMapPostProcess->Process(RenderingDevice::GetSingleton()->getContext());

			nextSource = m_CacheSRV.Get();
		}
	}
};

class FXAAPostProcess : public PostProcess
{
	EventBinder<FXAAPostProcess> m_Binder;

	Ptr<DirectX::BasicPostProcess> m_BasicPostProcess;

	Shader m_FXAAShader;
	Shader m_LumaShader;

	Microsoft::WRL::ComPtr<ID3D11RenderTargetView> m_LumaCacheRTV;
	Microsoft::WRL::ComPtr<ID3D11ShaderResourceView> m_LumaCacheSRV;
	Microsoft::WRL::ComPtr<ID3D11RenderTargetView> m_CacheRTV;
	Microsoft::WRL::ComPtr<ID3D11ShaderResourceView> m_CacheSRV;

	Microsoft::WRL::ComPtr<ID3D11SamplerState> m_LumaSS;

	Ptr<VertexBuffer> m_FrameVertexBuffer;
	Ptr<IndexBuffer> m_FrameIndexBuffer;

	Microsoft::WRL::ComPtr<ID3D11Buffer> m_FXAAPSCB;

	Variant loadRTVAndSRV(const Event* event)
	{
		RenderingDevice::GetSingleton()->createRTVAndSRV(m_CacheRTV, m_CacheSRV);
		RenderingDevice::GetSingleton()->createRTVAndSRV(m_LumaCacheRTV, m_LumaCacheSRV);
		return true;
	}

public:
	FXAAPostProcess()
	{
		m_Binder.bind(RootexEvents::WindowResized, this, &FXAAPostProcess::loadRTVAndSRV);

		BufferFormat fxaaFormat;
		fxaaFormat.push(VertexBufferElement::Type::FloatFloatFloat, "POSITION", D3D11_INPUT_PER_VERTEX_DATA, 0, false, 0);
		fxaaFormat.push(VertexBufferElement::Type::FloatFloat, "TEXCOORD", D3D11_INPUT_PER_VERTEX_DATA, 0, false, 0);
		m_FXAAShader = Shader("rootex/core/renderer/shaders/fxaa_vertex_shader.hlsl", "rootex/core/renderer/shaders/fxaa_pixel_shader.hlsl", fxaaFormat);

		BufferFormat lumaFormat;
		lumaFormat.push(VertexBufferElement::Type::FloatFloatFloat, "POSITION", D3D11_INPUT_PER_VERTEX_DATA, 0, false, 0);
		lumaFormat.push(VertexBufferElement::Type::FloatFloat, "TEXCOORD", D3D11_INPUT_PER_VERTEX_DATA, 0, false, 0);
		m_LumaShader = Shader("rootex/core/renderer/shaders/luma_vertex_shader.hlsl", "rootex/core/renderer/shaders/luma_pixel_shader.hlsl", lumaFormat);

		m_LumaSS = RenderingDevice::GetSingleton()->createSS(RenderingDevice::SamplerState::Anisotropic);

		loadRTVAndSRV(nullptr);

		m_BasicPostProcess.reset(new DirectX::BasicPostProcess(RenderingDevice::GetSingleton()->getDevice()));

		Vector<FXAAData> fxaaData = {
			// Position                    // Texcoord
			{ Vector3(-1.0f, -1.0f, 0.0f), Vector2(0.0f, 1.0f) },
			{ Vector3(1.0f, -1.0f, 0.0f), Vector2(1.0f, 1.0f) },
			{ Vector3(1.0f, 1.0f, 0.0f), Vector2(1.0f, 0.0f) },
			{ Vector3(-1.0f, 1.0f, 0.0f), Vector2(0.0f, 0.0f) }
		};
		m_FrameVertexBuffer.reset(new VertexBuffer((const char*)fxaaData.data(), fxaaData.size(), sizeof(FXAAData), D3D11_USAGE_IMMUTABLE, 0));

		Vector<unsigned int> fxaaDataIndices = {
			0, 2, 1,
			0, 3, 2
		};
		m_FrameIndexBuffer.reset(new IndexBuffer(fxaaDataIndices));

		m_FXAAPSCB = RenderingDevice::GetSingleton()->createBuffer<PSFXAACB>(PSFXAACB(), D3D11_BIND_CONSTANT_BUFFER, D3D11_USAGE_DYNAMIC, D3D11_CPU_ACCESS_WRITE);
	}

	void draw(CameraComponent* camera, ID3D11ShaderResourceView*& nextSource) override
	{
		const PostProcessingDetails& postProcessingDetails = camera->getRenderedPostProcessingDetails();
		if (postProcessingDetails.isFXAA)
		{
			// Convert RGBA to RGBL
			{
				RenderingDevice::GetSingleton()->unbindSRVs();
				RenderingDevice::GetSingleton()->setRTV(m_LumaCacheRTV.Get());
				// Copy source to working buffer
				{
					m_BasicPostProcess->SetSourceTexture(nextSource);
					m_BasicPostProcess->SetEffect(DirectX::BasicPostProcess::Effect::Copy);
					m_BasicPostProcess->Process(RenderingDevice::GetSingleton()->getContext());
				}
				// Perform RGBA to RGBL step
				m_FrameVertexBuffer->bind();
				m_FrameIndexBuffer->bind();
				m_LumaShader.bind();

				RenderingDevice::GetSingleton()->setPSSS(0, 1, m_LumaSS.GetAddressOf());

				RenderingDevice::GetSingleton()->setPSSRV(0, 1, &nextSource);
				RenderingDevice::GetSingleton()->drawIndexed(m_FrameIndexBuffer->getCount());
			}
			// Apply FXAA
			{
				RenderingDevice::GetSingleton()->unbindSRVs();
				RenderingDevice::GetSingleton()->setRTV(m_CacheRTV.Get());

				m_FrameVertexBuffer->bind();
				m_FrameIndexBuffer->bind();
				m_FXAAShader.bind();

				PSFXAACB cb;
				Window* window = Application::GetSingleton()->getWindow();
				cb.rcpFrame = Vector4(1.0f / window->getWidth(), 1.0f / window->getHeight(), 0.0f, 0.0f);
				RenderingDevice::GetSingleton()->editBuffer<PSFXAACB>(cb, m_FXAAPSCB.Get());
				RenderingDevice::GetSingleton()->setPSCB(0, 1, m_FXAAPSCB.GetAddressOf());

				RenderingDevice::GetSingleton()->setPSSRV(0, 1, m_LumaCacheSRV.GetAddressOf());
				RenderingDevice::GetSingleton()->drawIndexed(m_FrameIndexBuffer->getCount());
			}

			nextSource = m_CacheSRV.Get();
		}
	}
};

/// Register b0 of the custom post processing shaders
struct CustomPostProcessParams
{
	Vector4 grade; // style, combat, impact, grain
	Vector4 camera; // projection x and y scale, near and far plane
	Vector4 extra; // stylise strength
	Vector4 collage; // which look, then its three strengths
};

Variant CustomPostProcess::loadRTVAndSRV(const Event* event)
{
	RenderingDevice::GetSingleton()->createRTVAndSRV(m_CacheRTV, m_CacheSRV);
	return true;
}

CustomPostProcess::CustomPostProcess(const String& path)
{
	m_PostProcessPath = path;

	m_Binder.bind(RootexEvents::WindowResized, this, &CustomPostProcess::loadRTVAndSRV);

	loadRTVAndSRV(nullptr);

	m_ParamsCB = RenderingDevice::GetSingleton()->createBuffer<CustomPostProcessParams>(CustomPostProcessParams(), D3D11_BIND_CONSTANT_BUFFER, D3D11_USAGE_DYNAMIC, D3D11_CPU_ACCESS_WRITE);

	s_BufferFormat.push(VertexBufferElement::Type::FloatFloatFloat, "POSITION", D3D11_INPUT_PER_VERTEX_DATA, 0, false, 0);
	s_BufferFormat.push(VertexBufferElement::Type::FloatFloatFloat, "NORMAL", D3D11_INPUT_PER_VERTEX_DATA, 0, false, 0);
	s_BufferFormat.push(VertexBufferElement::Type::FloatFloat, "TEXCOORD", D3D11_INPUT_PER_VERTEX_DATA, 0, false, 0);
	s_BufferFormat.push(VertexBufferElement::Type::FloatFloatFloat, "TANGENT", D3D11_INPUT_PER_VERTEX_DATA, 0, false, 0);

	if (!shader)
	{
		shader.reset(new Shader("rootex/core/renderer/shaders/custom_post_processing_vertex_shader.hlsl", m_PostProcessPath, s_BufferFormat));
	}
}

void CustomPostProcess::draw(CameraComponent* camera, ID3D11ShaderResourceView*& nextSource)
{
	const PostProcessingDetails& postProcessingDetails = camera->getRenderedPostProcessingDetails();

	Map<String, bool> customPostProcessingDetails = postProcessingDetails.customPostProcessing;

	if (customPostProcessingDetails[m_PostProcessPath] == true)
	{
		RenderingDevice::GetSingleton()->unbindSRVs();
		RenderingDevice::GetSingleton()->setRTV(m_CacheRTV.Get());

		Microsoft::WRL::ComPtr<ID3D11ShaderResourceView> texture = nextSource;
		// The scene, its depth and the stencil, which is 2 where an animated character was drawn
		ID3D11ShaderResourceView* textures[3] = { texture.Get(), RenderingDevice::GetSingleton()->getDepthSSRV().Get(), RenderingDevice::GetSingleton()->getStencilSRV().Get() };
		RenderingDevice::GetSingleton()->setPSSRV(0, 3, textures);

		const Matrix& projection = camera->getProjectionMatrix();
		CustomPostProcessParams params;
		params.grade = Vector4(postProcessingDetails.gradeStyle, postProcessingDetails.gradeCombat, postProcessingDetails.gradeImpact, postProcessingDetails.gradeGrain);
		params.camera = Vector4(projection._11, projection._22, projection._43 / projection._33, projection._43 / (projection._33 + 1.0f));
		params.extra = Vector4(postProcessingDetails.gradeStylise, 0.0f, 0.0f, 0.0f);
		params.collage = Vector4(postProcessingDetails.gradeCollage, postProcessingDetails.gradeCollageA, postProcessingDetails.gradeCollageB, postProcessingDetails.gradeCollageC);
		RenderingDevice::GetSingleton()->editBuffer<CustomPostProcessParams>(params, m_ParamsCB.Get());
		RenderingDevice::GetSingleton()->setPSCB(0, 1, m_ParamsCB.GetAddressOf());

		shader->bind();

		RenderingDevice::GetSingleton()->setInputLayout(nullptr);
		RenderingDevice::GetSingleton()->setPrimitiveTopology(D3D11_PRIMITIVE_TOPOLOGY_TRIANGLELIST);
		RenderingDevice::GetSingleton()->draw(3, 0);

		// The depth buffer is written again next frame
		ID3D11ShaderResourceView* none[3] = {};
		RenderingDevice::GetSingleton()->setPSSRV(0, 3, none);

		nextSource = m_CacheSRV.Get();
	}
}

PostProcessor::PostProcessor()
{
	m_BasicPostProcess.reset(new DirectX::BasicPostProcess(RenderingDevice::GetSingleton()->getDevice()));

	m_PostProcesses.emplace_back(new ASSAOPostProcess());
	m_PostProcesses.emplace_back(new GodRaysPostProcess());
	m_PostProcesses.emplace_back(new GaussianPostProcess());
	m_PostProcesses.emplace_back(new MonochromePostProcess());
	m_PostProcesses.emplace_back(new SepiaPostProcess());
	m_PostProcesses.emplace_back(new BloomPostProcess());
	m_PostProcesses.emplace_back(new ToneMapPostProcess());
	m_PostProcesses.emplace_back(new FXAAPostProcess());
}

void PostProcessor::draw(CameraComponent* camera)
{
	ZoneNamedN(postProcessing, "Post Processing", true);

	if (camera->getRenderedPostProcessingDetails().isPostProcessing)
	{
		ID3D11ShaderResourceView* source = RenderingDevice::GetSingleton()->getOffScreenSRV().Get();
		for (auto& postProcess : m_PostProcesses)
		{
			FrameProfiler::Zone zone(typeid(*postProcess).name() + sizeof("class"), true);
			postProcess->draw(camera, source);
		}

		// If any post processing happened outside the current texture, copy the result of the last run post process into current texture.
		if (source != RenderingDevice::GetSingleton()->getOffScreenSRV().Get())
		{
			RenderingDevice::GetSingleton()->unbindSRVs();
			RenderingDevice::GetSingleton()->setOffScreenRTVDSV();
			m_BasicPostProcess->SetSourceTexture(source);
			m_BasicPostProcess->SetEffect(DirectX::BasicPostProcess::Effect::Copy);
			m_BasicPostProcess->Process(RenderingDevice::GetSingleton()->getContext());
		}
	}
}
