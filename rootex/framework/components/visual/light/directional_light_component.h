#pragma once

#include "component.h"
#include "common/common.h"
#include "components/space/transform_component.h"
#include "core/renderer/directional_light.h"

/// Component to apply a dynamic directional light to the scene, only the first created instance is used in case of multiple such components
class DirectionalLightComponent : public Component
{
	COMPONENT(DirectionalLightComponent, Category::Light);
	DEPENDS_ON(TransformComponent);

	DirectionalLight m_DirectionalLight;

public:
	DirectionalLightComponent(Entity& owner, const JSON::json& data);
	~DirectionalLightComponent() = default;

	Vector3 getDirection() { return getTransformComponent()->getAbsoluteTransform().Forward(); }
	const DirectionalLight& getDirectionalLight() const { return m_DirectionalLight; }

	float getDiffuseIntensity() const { return m_DirectionalLight.diffuseIntensity; }
	void setDiffuseIntensity(float diffuseIntensity) { m_DirectionalLight.diffuseIntensity = diffuseIntensity; }
	Color getDiffuseColor() const { return m_DirectionalLight.diffuseColor; }
	void setDiffuseColor(const Color& diffuseColor) { m_DirectionalLight.diffuseColor = diffuseColor; }
	Color getAmbientColor() const { return m_DirectionalLight.ambientColor; }
	void setAmbientColor(const Color& ambientColor) { m_DirectionalLight.ambientColor = ambientColor; }
	bool getCastShadows() const { return m_DirectionalLight.castShadows; }
	void setCastShadows(bool castShadows) { m_DirectionalLight.castShadows = castShadows; }
	float getShadowStrength() const { return m_DirectionalLight.shadowStrength; }
	void setShadowStrength(float shadowStrength) { m_DirectionalLight.shadowStrength = shadowStrength; }
	float getShadowDistance() const { return m_DirectionalLight.shadowDistance; }
	void setShadowDistance(float shadowDistance) { m_DirectionalLight.shadowDistance = shadowDistance; }
	float getShadowNormalBias() const { return m_DirectionalLight.shadowNormalBias; }
	void setShadowNormalBias(float shadowNormalBias) { m_DirectionalLight.shadowNormalBias = shadowNormalBias; }

	JSON::json getJSON() const override;
	void draw() override;
};

DECLARE_COMPONENT(DirectionalLightComponent);
