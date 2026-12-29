#include "cpu_particles_component.h"

#include "random.h"
#include "resource_loader.h"
#include "systems/render_system.h"
#include "renderer/dxgi_debug_interface.h"
#include "timer.h"

/// GPU state shared by all scripted systems
struct ScriptedParticleState
{
	Ptr<Shader> shader;
	Microsoft::WRL::ComPtr<ID3D11BlendState> blend;
	Microsoft::WRL::ComPtr<ID3D11DepthStencilState> depth;

	ScriptedParticleState()
	{
		BufferFormat format;
		format.push(VertexBufferElement::Type::FloatFloatFloat, "POSITION", D3D11_INPUT_PER_VERTEX_DATA, 0, false, 0);
		format.push(VertexBufferElement::Type::FloatFloatFloat, "NORMAL", D3D11_INPUT_PER_VERTEX_DATA, 0, false, 0);
		format.push(VertexBufferElement::Type::FloatFloat, "TEXCOORD", D3D11_INPUT_PER_VERTEX_DATA, 0, false, 0);
		format.push(VertexBufferElement::Type::FloatFloatFloat, "TANGENT", D3D11_INPUT_PER_VERTEX_DATA, 0, false, 0);
		const char* names[] = { "INSTANCE_ROWX", "INSTANCE_ROWY", "INSTANCE_ROWZ", "INSTANCE_ROWW", "INSTANCE_PARAMS", "INSTANCE_UNUSEDY", "INSTANCE_UNUSEDZ", "INSTANCE_UNUSEDW", "INSTANCE_COLOR" };
		for (int i = 0; i < 9; i++)
		{
			format.push(VertexBufferElement::Type::FloatFloatFloatFloat, names[i], D3D11_INPUT_PER_INSTANCE_DATA, 1, i == 0, 1);
		}
		shader.reset(new Shader("rootex/core/renderer/shaders/scripted_particle_vertex_shader.hlsl", "rootex/core/renderer/shaders/scripted_particle_pixel_shader.hlsl", format));

		D3D11_BLEND_DESC blendDesc = {};
		blendDesc.RenderTarget[0].BlendEnable = TRUE;
		blendDesc.RenderTarget[0].SrcBlend = D3D11_BLEND_ONE;
		blendDesc.RenderTarget[0].DestBlend = D3D11_BLEND_INV_SRC_ALPHA;
		blendDesc.RenderTarget[0].BlendOp = D3D11_BLEND_OP_ADD;
		blendDesc.RenderTarget[0].SrcBlendAlpha = D3D11_BLEND_ZERO;
		blendDesc.RenderTarget[0].DestBlendAlpha = D3D11_BLEND_ONE;
		blendDesc.RenderTarget[0].BlendOpAlpha = D3D11_BLEND_OP_ADD;
		blendDesc.RenderTarget[0].RenderTargetWriteMask = D3D11_COLOR_WRITE_ENABLE_ALL;
		GFX_ERR_CHECK(RenderingDevice::GetSingleton()->getDevice()->CreateBlendState(&blendDesc, &blend));

		D3D11_DEPTH_STENCIL_DESC depthDesc = {};
		depthDesc.DepthEnable = TRUE;
		depthDesc.DepthWriteMask = D3D11_DEPTH_WRITE_MASK_ZERO;
		depthDesc.DepthFunc = D3D11_COMPARISON_LESS_EQUAL;
		GFX_ERR_CHECK(RenderingDevice::GetSingleton()->getDevice()->CreateDepthStencilState(&depthDesc, &depth));
	}

	static ScriptedParticleState& Get()
	{
		static ScriptedParticleState state;
		return state;
	}
};

DEFINE_COMPONENT(CPUParticlesComponent);

void to_json(JSON::json& j, const ParticleTemplate p)
{
	j["velocity"] = p.velocity;
	j["colorBegin"] = p.colorBegin;
	j["colorEnd"] = p.colorEnd;
	j["velocityVariation"] = p.velocityVariation;
	j["rotationVariation"] = p.rotationVariation;
	j["angularVelocityVariation"] = p.angularVelocityVariation;
	j["sizeBegin"] = p.sizeBegin;
	j["sizeEnd"] = p.sizeEnd;
	j["sizeVariation"] = p.sizeVariation;
	j["lifeTime"] = p.lifeTime;
}

void from_json(const JSON::json& j, ParticleTemplate& p)
{
	p.velocity = j.at("velocity");
	p.colorBegin = j.at("colorBegin");
	p.colorEnd = j.at("colorEnd");
	p.velocityVariation = j.at("velocityVariation");
	p.rotationVariation = j.value("rotationVariation", DirectX::XM_PI);
	p.angularVelocityVariation = j.at("angularVelocityVariation");
	p.sizeBegin = j.at("sizeBegin");
	p.sizeEnd = j.at("sizeEnd");
	p.sizeVariation = j.at("sizeVariation");
	p.lifeTime = j.at("lifeTime");
}

CPUParticlesComponent::CPUParticlesComponent(Entity& owner, const JSON::json& data)
    : ModelComponent(owner, data)
    , m_ParticleTemplate(data.value("particleTemplate", ParticleTemplate()))
    , m_CurrentEmitMode((EmitMode)data.value("emitMode", (int)EmitMode::Point))
    , m_EmitterDimensions(data.value("emitterDimensions", Vector3 { 1.0f, 1.0f, 1.0f }))
    , m_EmitRate(data.value("emitRate", 1))
    , m_LiveParticlesCount(0)
    , m_IsScripted(false)
{
	m_ParticlesMaterial = ResourceLoader::CreateInstancingBasicMaterialResourceFile(data.value("materialPath", "rootex/assets/materials/default.instance.rmat"));
	expandPool(data.value("poolSize", 1000));
	setScripted(data.value("scripted", false));
}

bool CPUParticlesComponent::setupData()
{
	const bool result = ModelComponent::setupData();
	if (m_IsScripted)
	{
		// Particles fly anywhere, so the emitter is never frustum culled
		getTransformComponent()->setBounds(BoundingBox(Vector3::Zero, Vector3::Zero));
	}
	return result;
}

bool CPUParticlesComponent::preRender(float deltaMilliseconds)
{
	ZoneScoped;

	ModelComponent::preRender(deltaMilliseconds);

	if (m_IsScripted)
	{
		buildScriptedInstances();
		return true;
	}

	const float delta = deltaMilliseconds * MS_TO_S;
	m_EmitCount += m_EmitRate;
	while (m_EmitCount > 0.0f)
	{
		emit(m_ParticleTemplate);
		m_EmitCount--;
	}
	{
		ZoneNamedN(particleInterpolation, "Particle Interpolation", true);

		// Particle animation
		for (int i = 0; i < m_ParticlePool.size(); i++)
		{
			Particle& particle = m_ParticlePool[i];

			particle.lifeRemaining -= delta;

			if (particle.lifeRemaining < 0.0f)
			{
				continue;
			}

			float life = particle.lifeRemaining / particle.lifeTime;
			float size = particle.sizeBegin * (life) + particle.sizeEnd * (1.0f - life);

			particle.position = particle.position + particle.velocity * delta;
			particle.rotation = Quaternion::Concatenate(
			    particle.rotation,
			    Quaternion::CreateFromYawPitchRoll(
			        particle.angularVelocity.x * delta,
			        particle.angularVelocity.y * delta,
			        particle.angularVelocity.z * delta));

			InstanceData& instance = m_InstanceBufferData[i];
			instance.transform = Matrix::CreateScale(size)
			    * Matrix::CreateFromQuaternion(particle.rotation)
			    * Matrix::CreateTranslation(particle.position);
			instance.inverseTransposeTransform = instance.transform.Invert().Transpose();
			instance.color = Color::Lerp(particle.colorEnd, particle.colorBegin, life);
		}

		// Count the size of the final live buffer
		m_LiveParticlesCount = 0;
		for (auto& particle : m_ParticlePool)
		{
			if (particle.lifeRemaining > 0.0f)
			{
				m_LiveParticlesCount++;
			}
		}

		// Copy live particles to the buffer which will be sent to the GPU
		if (m_InstanceBufferLiveData.size() < m_LiveParticlesCount)
		{
			expandInstanceData(m_LiveParticlesCount);
		}
		int liveCount = 0;
		for (int i = 0; i < m_ParticlePool.size(); i++)
		{
			if (m_ParticlePool[i].lifeRemaining > 0.0f)
			{
				m_InstanceBufferLiveData[liveCount] = m_InstanceBufferData[i];
				liveCount++;
			}
		}
	}
	return true;
}

void CPUParticlesComponent::render(float viewDistance)
{
	ZoneScoped;

	if (m_LiveParticlesCount <= 0)
	{
		return;
	}

	RenderingDevice::GetSingleton()->editBuffer((const char*)m_InstanceBufferLiveData.data(), sizeof(InstanceData) * m_InstanceBufferLiveData.size(), m_InstanceBuffer->getBuffer());

	RenderingDevice* device = RenderingDevice::GetSingleton();
	if (m_IsScripted)
	{
		ScriptedParticleState& state = ScriptedParticleState::Get();
		const float blendFactors[4] = { 0.0f, 0.0f, 0.0f, 0.0f };
		state.shader->bind();
		device->setTemporaryUIRS(); // no culling
		device->getContext()->OMSetBlendState(state.blend.Get(), blendFactors, 0xffffffff);
		device->getContext()->OMSetDepthStencilState(state.depth.Get(), 0);
	}
	else
	{
		RenderSystem::GetSingleton()->getRenderer()->bind(m_ParticlesMaterial.get());
	}
	for (auto& [material, meshes] : m_ModelResourceFile->getMeshes())
	{
		for (auto& mesh : meshes)
		{
			RenderSystem::GetSingleton()->getRenderer()->drawInstanced(mesh.m_VertexBuffer.get(), mesh.getLOD(1.0f).get(), m_InstanceBuffer.get(), m_LiveParticlesCount);
		}
	}
	if (m_IsScripted)
	{
		device->setAlphaBS();
		device->setDSS();
		device->setCurrentRS();
		RenderSystem::GetSingleton()->getRenderer()->resetCurrentShader();
	}
}

void CPUParticlesComponent::setScripted(bool scripted)
{
	m_IsScripted = scripted;
	if (scripted)
	{
		m_EmitRate = 0.0f;
		m_RenderPass = (int)RenderPass::Alpha;
		m_CastShadows = false;
		if (Ref<ModelResourceFile> quad = ResourceLoader::CreateModelResourceFile("rootex/assets/square.obj"))
		{
			assignOverrides(quad, {});
		}
		clear();
	}
}

void CPUParticlesComponent::clear()
{
	for (auto& particle : m_ParticlePool)
	{
		particle.lifeRemaining = 0.0f;
	}
	m_LiveParticlesCount = 0;
}

void CPUParticlesComponent::burst(const ParticleBurst& burst)
{
	for (int i = 0; i < burst.count; i++)
	{
		Particle& particle = m_ParticlePool[m_PoolIndex];
		m_PoolIndex = m_PoolIndex == 0 ? m_ParticlePool.size() - 1 : m_PoolIndex - 1;

		// A uniformly random direction
		const float y = Random::Float() * 2.0f - 1.0f;
		const float angle = Random::Float() * DirectX::XM_2PI;
		const float flat = std::sqrt(std::max(0.0f, 1.0f - y * y));
		Vector3 direction = { flat * std::cos(angle), y, flat * std::sin(angle) };
		if (direction.y < 0.0f && Random::Float() < burst.upBias)
		{
			direction.y = -direction.y;
		}

		particle.position = burst.position + direction * (burst.radius * Random::Float());
		particle.velocity = burst.velocity + direction * (burst.speedMin + (burst.speedMax - burst.speedMin) * Random::Float());
		particle.lifeTime = burst.lifeMin + (burst.lifeMax - burst.lifeMin) * Random::Float();
		particle.lifeRemaining = particle.lifeTime;
		particle.delay = burst.delay * Random::Float();
		particle.sizeBegin = burst.sizeMin + (burst.sizeMax - burst.sizeMin) * Random::Float();
		particle.sizeEnd = particle.sizeBegin * burst.sizeEnd;
		particle.colorBegin = burst.colorBegin;
		particle.colorEnd = burst.colorEnd;
		particle.gravity = burst.gravity;
		particle.drag = burst.drag;
		particle.stretch = burst.stretch;
		particle.spin = burst.spin * (Random::Float() * 2.0f - 1.0f);
		particle.angle = Random::Float() * DirectX::XM_2PI;
		particle.additive = burst.additive;
		particle.seed = Random::Float() * 90.0f;
		particle.shape = burst.shape;
	}
}

void CPUParticlesComponent::advance(float seconds)
{
	for (auto& particle : m_ParticlePool)
	{
		if (particle.lifeRemaining <= 0.0f)
		{
			continue;
		}
		if (particle.delay > 0.0f)
		{
			particle.delay -= seconds;
			continue;
		}
		particle.lifeRemaining -= seconds;
		particle.velocity.y -= particle.gravity * seconds;
		particle.velocity *= std::max(0.0f, 1.0f - particle.drag * seconds);
		particle.position += particle.velocity * seconds;
		particle.angle += particle.spin * seconds;
	}
}

void CPUParticlesComponent::buildScriptedInstances()
{
	CameraComponent* camera = RenderSystem::GetSingleton()->getCamera();
	const Matrix world = camera->getViewMatrix().Invert();
	const Vector3 eye = world.Translation();
	Vector3 right = world.Right();
	Vector3 up = world.Up();
	right.Normalize();
	up.Normalize();

	int live = 0;
	for (auto& particle : m_ParticlePool)
	{
		if (particle.lifeRemaining <= 0.0f || particle.delay > 0.0f)
		{
			continue;
		}
		const float age = 1.0f - particle.lifeRemaining / particle.lifeTime;
		const float size = particle.sizeBegin + (particle.sizeEnd - particle.sizeBegin) * age;
		Vector3 x = (right * std::cos(particle.angle) + up * std::sin(particle.angle)) * size;
		Vector3 y = (up * std::cos(particle.angle) - right * std::sin(particle.angle)) * size;
		Vector3 position = particle.position;
		const float speed = particle.velocity.Length();
		if (particle.stretch > 0.0f && speed > 0.05f)
		{
			const Vector3 direction = particle.velocity / speed;
			Vector3 side = direction.Cross(eye - position);
			side.Normalize();
			const float length = size + speed * particle.stretch;
			x = direction * length;
			y = side * size;
			position -= direction * (length * 0.4f);
		}

		if (m_InstanceBufferLiveData.size() <= live)
		{
			break;
		}
		InstanceData& instance = m_InstanceBufferLiveData[live++];
		instance.transform = Matrix(
		    Vector4(x.x, x.y, x.z, 0.0f),
		    Vector4(y.x, y.y, y.z, 0.0f),
		    Vector4(0.0f, 0.0f, 1.0f, 0.0f),
		    Vector4(position.x, position.y, position.z, 1.0f));
		// The unlit shader has no use for the normal matrix, so it carries the particle's look
		instance.inverseTransposeTransform._11 = (float)particle.shape;
		instance.inverseTransposeTransform._12 = particle.seed;
		instance.inverseTransposeTransform._13 = age;
		instance.inverseTransposeTransform._14 = particle.additive;
		instance.color = Color::Lerp(particle.colorBegin, particle.colorEnd, age);
	}
	m_LiveParticlesCount = live;
}

void CPUParticlesComponent::setMaterial(Ref<InstancingBasicMaterialResourceFile> particlesMaterial)
{
	if (!particlesMaterial)
	{
		WARN("Instancing material was tried to set to nullptr. Ignored attempt.");
		return;
	}

	m_ParticlesMaterial = particlesMaterial;
}

void CPUParticlesComponent::emit(const ParticleTemplate& particleTemplate)
{
	ZoneScoped;

	Particle& particle = m_ParticlePool[m_PoolIndex];

	particle.velocity = particleTemplate.velocity + particleTemplate.velocityVariation * 2.0f * Vector3 { Random::Float() - 0.5f, Random::Float() - 0.5f, Random::Float() - 0.5f };
	particle.angularVelocity = 2.0f * Vector3(Random::Float() - 0.5f, Random::Float() - 0.5f, Random::Float() - 0.5f) * particleTemplate.angularVelocityVariation;
	particle.angularVelocity.Normalize();

	particle.colorBegin = particleTemplate.colorBegin;
	particle.colorEnd = particleTemplate.colorEnd;

	particle.lifeTime = particleTemplate.lifeTime;
	particle.lifeRemaining = particleTemplate.lifeTime;
	particle.sizeBegin = particleTemplate.sizeBegin * (1.0f + particleTemplate.sizeVariation * 2.0f * (Random::Float() - 0.5f));
	particle.sizeEnd = particleTemplate.sizeEnd;

	Matrix initialTransform = Matrix::Identity;
	Vector3 position;
	switch (m_CurrentEmitMode)
	{
	case EmitMode::Point:
		break;
	case EmitMode::Square:
		position = {
			2.0f * (Random::Float() - 0.5f) * m_EmitterDimensions.x,
			2.0f * (Random::Float() - 0.5f) * m_EmitterDimensions.y,
			0.0f
		};
		break;
	case EmitMode::Cube:
		position = {
			2.0f * (Random::Float() - 0.5f) * m_EmitterDimensions.x,
			2.0f * (Random::Float() - 0.5f) * m_EmitterDimensions.y,
			2.0f * (Random::Float() - 0.5f) * m_EmitterDimensions.z
		};
		break;
	case EmitMode::Sphere:
		position = Vector3::Transform(
		    Vector3 { m_EmitterDimensions.x, 0.0f, 0.0f },
		    Quaternion::CreateFromYawPitchRoll(
		        2.0f * (Random::Float() - 0.5f) * DirectX::XM_PI,
		        2.0f * (Random::Float() - 0.5f) * DirectX::XM_PI,
		        2.0f * (Random::Float() - 0.5f) * DirectX::XM_PI));
		break;
	default:
		break;
	}
	initialTransform = Matrix::CreateTranslation(position);

	Quaternion rotation = Quaternion::CreateFromYawPitchRoll(
	    particleTemplate.rotationVariation * Random::Float(),
	    particleTemplate.rotationVariation * Random::Float(),
	    particleTemplate.rotationVariation * Random::Float());
	initialTransform = Matrix::CreateFromQuaternion(rotation) * initialTransform;
	m_InstanceBufferData[m_PoolIndex].transform = initialTransform * getTransformComponent()->getAbsoluteTransform();

	particle.position = position + getTransformComponent()->getAbsolutePosition();
	particle.rotation = Quaternion::Concatenate(rotation, getTransformComponent()->getAbsoluteRotation());
	particle.scale = getTransformComponent()->getAbsoluteScale();

	m_PoolIndex = --m_PoolIndex % m_ParticlePool.size();
}

void CPUParticlesComponent::expandInstanceData(const size_t& poolSize)
{
	m_InstanceBufferLiveData.resize(poolSize);
	m_InstanceBuffer.reset(new VertexBuffer(
	    (const char*)m_InstanceBufferLiveData.data(),
	    m_InstanceBufferLiveData.size(),
	    sizeof(InstanceData),
	    D3D11_USAGE_DYNAMIC,
	    D3D11_CPU_ACCESS_WRITE));
}

void CPUParticlesComponent::expandPool(const size_t& poolSize)
{
	if (poolSize < 1)
	{
		WARN("Cancelled attempt to add too little particles in: " + m_Owner->getFullName());
		return;
	}
	if (poolSize > MAX_PARTICLES)
	{
		WARN("Cancelled attempt to add too many particles in: " + m_Owner->getFullName());
		return;
	}

	m_ParticlePool.assign(poolSize, Particle {});
	m_InstanceBufferData.resize(poolSize);
	expandInstanceData(poolSize);
	m_PoolIndex = poolSize - 1;
}

JSON::json CPUParticlesComponent::getJSON() const
{
	JSON::json& j = ModelComponent::getJSON();

	j["materialPath"] = m_ParticlesMaterial->getPath().generic_string();
	j["poolSize"] = m_ParticlePool.size();
	j["particleTemplate"] = m_ParticleTemplate;
	j["emitMode"] = (int)m_CurrentEmitMode;
	j["emitterDimensions"]["x"] = m_EmitterDimensions.x;
	j["emitterDimensions"]["y"] = m_EmitterDimensions.y;
	j["emitterDimensions"]["z"] = m_EmitterDimensions.z;

	return j;
}

void CPUParticlesComponent::draw()
{
	ImGui::Text("Model");
	ModelComponent::draw();

	ImGui::Separator();

	ImGui::Text("%s", "Particles Material");
	ImGui::Image(m_ParticlesMaterial->getPreview(), { 50, 50 });
	ImGui::SameLine();

	ImGui::BeginGroup();
	ImGui::Text("%s", m_ParticlesMaterial->getPath().generic_string().c_str());
	if (ImGui::Button(ICON_ROOTEX_PENCIL_SQUARE_O "##Particles Material"))
	{
		EventManager::GetSingleton()->call(EditorEvents::EditorOpenFile, VariantVector { m_ParticlesMaterial->getPath().generic_string(), (int)m_ParticlesMaterial->getType() });
	}
	ImGui::SameLine();
	if (ImGui::Button(ICON_ROOTEX_FOLDER_OPEN "##Particles Material"))
	{
		if (Optional<String> result = OS::SelectFile("Material(*.rmat)\0*.rmat\0", "game/assets/materials/"))
		{
			setMaterial(ResourceLoader::CreateInstancingBasicMaterialResourceFile(*result));
		}
	}
	ImGui::EndGroup();
	if (ImGui::BeginDragDropTarget())
	{
		if (const ImGuiPayload* payload = ImGui::AcceptDragDropPayload("MATERIAL_PAYLOAD"))
		{
			const char* path = (const char*)payload->Data;
			setMaterial(ResourceLoader::CreateInstancingBasicMaterialResourceFile(path));
		}
	}

	ImGui::Separator();

	ImGui::Text("Emitter");
	ImGui::Combo("Emit Mode", (int*)&m_CurrentEmitMode, "Point\0Square\0Cube\0Sphere");
	switch (m_CurrentEmitMode)
	{
	case CPUParticlesComponent::EmitMode::Point:
		break;
	case CPUParticlesComponent::EmitMode::Square:
		ImGui::DragFloat2("Dimensions", &m_EmitterDimensions.x, 0.01f, 0.0f);
		break;
	case CPUParticlesComponent::EmitMode::Cube:
		ImGui::DragFloat3("Dimensions", &m_EmitterDimensions.x, 0.01f, 0.0f);
		break;
	case CPUParticlesComponent::EmitMode::Sphere:
		ImGui::DragFloat("Dimensions", &m_EmitterDimensions.x, 0.01f, 0.0f);
		break;
	}
	int poolSize = m_ParticlePool.size();
	if (ImGui::DragInt("Pool Size", &poolSize, 1.0f, 1, MAX_PARTICLES))
	{
		expandPool(poolSize);
	}
	ImGui::DragFloat("Emit Rate", &m_EmitRate, 0.1f, 0.0f, FLT_MAX);

	ImGui::Separator();

	ImGui::Text("Particle");
	ImGui::DragFloat3("Velocity", &m_ParticleTemplate.velocity.x, 0.01f);
	ImGui::DragFloat("Velocity Variation", &m_ParticleTemplate.velocityVariation, 0.01f, 0.0f);
	ImGui::SliderAngle("Rotation Variation", &m_ParticleTemplate.rotationVariation, 0.0f, 180.0f);
	ImGui::DragFloat("Angular Velocity Variation", &m_ParticleTemplate.angularVelocityVariation, 0.01f, 0.0f);
	ImGui::ColorEdit4("Color Begin", &m_ParticleTemplate.colorBegin.x);
	ImGui::ColorEdit4("Color End", &m_ParticleTemplate.colorEnd.x);
	ImGui::DragFloat("Size Begin", &m_ParticleTemplate.sizeBegin, 0.01f);
	ImGui::DragFloat("Size End", &m_ParticleTemplate.sizeEnd, 0.01f);
	ImGui::DragFloat("Size Variation", &m_ParticleTemplate.sizeVariation, 0.01f);
	ImGui::DragFloat("Lifetime", &m_ParticleTemplate.lifeTime, 0.01f);
}
