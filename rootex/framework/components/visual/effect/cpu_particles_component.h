#pragma once

#include "renderer/vertex_data.h"
#include "core/resource_files/instancing_basic_material_resource_file.h"
#include "components/visual/model/model_component.h"

#define MAX_PARTICLES 5000

struct ParticleTemplate
{
	Vector3 velocity = { 1.0f, 0.0f, 0.0f };
	Color colorBegin = ColorPresets::Red;
	Color colorEnd = ColorPresets::Blue;
	float velocityVariation = 10.0f;
	float rotationVariation = DirectX::XM_PI;
	float angularVelocityVariation = 0.5f;
	float sizeBegin = 0.1f;
	float sizeEnd = 0.0f;
	float sizeVariation = 0.1f;
	float lifeTime = 1.0f;
};

void to_json(JSON::json& j, const ParticleTemplate p);
void from_json(const JSON::json& j, ParticleTemplate& p);

/// One burst of particles requested by a script
struct ParticleBurst
{
	int count = 16;
	Vector3 position;
	float radius = 0.0f; ///< Particles start within this distance of the position
	Vector3 velocity; ///< Shared by all particles
	float speedMin = 1.0f, speedMax = 4.0f; ///< Extra speed in a random direction
	float upBias = 0.0f; ///< 0..1, folds downward directions upwards
	float gravity = 0.0f;
	float drag = 0.0f;
	float sizeMin = 0.05f, sizeMax = 0.1f;
	float sizeEnd = 0.0f; ///< Fraction of the start size
	float stretch = 0.0f; ///< Seconds of motion drawn as a trail. 0 draws a tumbling billboard
	float spin = 0.0f;
	float lifeMin = 0.3f, lifeMax = 0.6f;
	float delay = 0.0f;
	float additive = 1.0f; ///< 1 glows, 0 covers what is behind
	int shape = 0; ///< 0 soft dot, 1 spark, 2 shard, 3 dust
	Color colorBegin = { 1.0f, 1.0f, 1.0f, 1.0f };
	Color colorEnd = { 1.0f, 1.0f, 1.0f, 0.0f };
};

/// Creates particle systems on the CPU, drawn with instancing. A "scripted" system emits only through burst()
/// and only moves through advance(), so scripts control hit stop and slow motion.
class CPUParticlesComponent : public ModelComponent
{
	COMPONENT(CPUParticlesComponent, Category::Effect);

	Vector<InstanceData> m_InstanceBufferData;
	Vector<InstanceData> m_InstanceBufferLiveData;
	int m_LiveParticlesCount;
	Ref<VertexBuffer> m_InstanceBuffer;

	struct Particle
	{
		float sizeBegin;
		float sizeEnd;
		float lifeTime;
		float lifeRemaining;
		Color colorBegin;
		Color colorEnd;
		Vector3 velocity;
		Vector3 angularVelocity;

		// Scripted particles
		float gravity;
		float drag;
		float stretch;
		float spin;
		float angle;
		float delay;
		float additive;
		float seed;
		int shape;

		// Not for use outside
		Vector3 position;
		Quaternion rotation;
		Vector3 scale;
	};

	ParticleTemplate m_ParticleTemplate;
	Vector<Particle> m_ParticlePool;
	Ref<InstancingBasicMaterialResourceFile> m_ParticlesMaterial;
	size_t m_PoolIndex;
	float m_EmitRate;

	enum class EmitMode : int
	{
		Point = 0,
		Square = 1,
		Cube = 2,
		Sphere = 3,
		End
	};

	EmitMode m_CurrentEmitMode;
	Vector3 m_EmitterDimensions;

	float m_EmitCount = 0;
	bool m_IsScripted;

	void buildScriptedInstances();

	void expandInstanceData(const size_t& poolSize);

public:
	CPUParticlesComponent(Entity& owner, const JSON::json& data);
	~CPUParticlesComponent() = default;

	void setMaterial(Ref<InstancingBasicMaterialResourceFile> particlesMaterial);
	void emit(const ParticleTemplate& particleTemplate);
	void expandPool(const size_t& poolSize);

	void setScripted(bool scripted);
	void burst(const ParticleBurst& burst);
	void advance(float seconds);
	void clear();
	int getLiveCount() const { return m_LiveParticlesCount; }

	bool setupData() override;
	bool preRender(float deltaMilliseconds) override;
	void render(float viewDistance) override;

	JSON::json getJSON() const override;
	void draw() override;
};

DECLARE_COMPONENT(CPUParticlesComponent);
