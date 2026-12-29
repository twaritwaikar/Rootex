#pragma once

#include "component.h"
#include "common/common.h"

#include "components/space/transform_component.h"
#include "core/renderer/spot_light.h"

/// Component to apply dynamic spot lights to the scene
class SpotLightComponent : public Component
{
	COMPONENT(SpotLightComponent, Category::Light);
	DEPENDS_ON(TransformComponent);

	SpotLight m_SpotLight;

public:
	SpotLightComponent::SpotLightComponent(Entity& owner, const JSON::json& data);
	~SpotLightComponent() = default;

	Matrix getAbsoluteTransform() { return getTransformComponent()->getAbsoluteTransform(); }
	const SpotLight& getSpotLight() const { return m_SpotLight; }

	float getDiffuseIntensity() const { return m_SpotLight.diffuseIntensity; }
	void setDiffuseIntensity(float diffuseIntensity) { m_SpotLight.diffuseIntensity = diffuseIntensity; }
	Color getDiffuseColor() const { return m_SpotLight.diffuseColor; }
	void setDiffuseColor(const Color& diffuseColor) { m_SpotLight.diffuseColor = diffuseColor; }
	Color getAmbientColor() const { return m_SpotLight.ambientColor; }
	void setAmbientColor(const Color& ambientColor) { m_SpotLight.ambientColor = ambientColor; }
	float getRange() const { return m_SpotLight.range; }
	void setRange(float range) { m_SpotLight.range = range; }

	JSON::json getJSON() const override;
	void draw() override;
};

DECLARE_COMPONENT(SpotLightComponent);
