#include "light_probe_component.h"

#include "systems/environment_lighting.h"
#include "systems/render_system.h"

DEFINE_COMPONENT(LightProbeComponent);

LightProbeComponent::LightProbeComponent(Entity& owner, const JSON::json& data)
    : Component(owner)
    , m_DependencyOnTransformComponent(this)
{
}

JSON::json LightProbeComponent::getJSON() const
{
	return JSON::json::object();
}

void LightProbeComponent::draw()
{
	RenderSystem::GetSingleton()->submitSphere(getTransformComponent()->getAbsoluteTransform().Translation(), 0.2f);
	if (ImGui::Button("Bake Light Probes"))
	{
		EnvironmentLighting::GetSingleton()->requestBake();
	}
}
