#include "directional_light_component.h"

DEFINE_COMPONENT(DirectionalLightComponent);

DirectionalLightComponent::DirectionalLightComponent(Entity& owner, const JSON::json& data)
    : Component(owner)
    , m_DirectionalLight(
          { data.value("diffuseIntensity", 0.8f),
              data.value("diffuseColor", Color(1.0f, 1.0f, 0.5f, 1.0f)),
              data.value("ambientColor", Color(1.0f, 1.0f, 0.5f, 1.0f)),
              data.value("castShadows", true),
              data.value("shadowStrength", 0.8f),
              data.value("shadowDistance", 40.0f),
              data.value("shadowNormalBias", 0.05f) })
    , m_DependencyOnTransformComponent(this)
{
}

JSON::json DirectionalLightComponent::getJSON() const
{
	JSON::json j;

	j["diffuseIntensity"] = m_DirectionalLight.diffuseIntensity;
	j["diffuseColor"] = m_DirectionalLight.diffuseColor;
	j["ambientColor"] = m_DirectionalLight.ambientColor;
	j["castShadows"] = m_DirectionalLight.castShadows;
	j["shadowStrength"] = m_DirectionalLight.shadowStrength;
	j["shadowDistance"] = m_DirectionalLight.shadowDistance;
	j["shadowNormalBias"] = m_DirectionalLight.shadowNormalBias;

	return j;
}

void DirectionalLightComponent::draw()
{
	ImGui::DragFloat("Diffuse Intensity##Directional", &m_DirectionalLight.diffuseIntensity, 0.1f);
	ImGui::ColorEdit4("Diffuse Color##Directional", &m_DirectionalLight.diffuseColor.x);
	ImGui::ColorEdit4("Ambient Color##Directional", &m_DirectionalLight.ambientColor.x);
	ImGui::Checkbox("Cast Shadows##Directional", &m_DirectionalLight.castShadows);
	if (m_DirectionalLight.castShadows)
	{
		ImGui::SliderFloat("Shadow Strength##Directional", &m_DirectionalLight.shadowStrength, 0.0f, 1.0f);
		ImGui::DragFloat("Shadow Distance##Directional", &m_DirectionalLight.shadowDistance, 0.5f, 1.0f, 1000.0f);
		ImGui::DragFloat("Shadow Normal Bias##Directional", &m_DirectionalLight.shadowNormalBias, 0.005f, 0.0f, 1.0f);
	}
}
