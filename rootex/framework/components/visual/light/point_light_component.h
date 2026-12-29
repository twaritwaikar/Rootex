#pragma once

#include "common/common.h"
#include "core/renderer/point_light.h"
#include "component.h"
#include "components/space/transform_component.h"

/// Component to apply dynamic point lights to the scene
class PointLightComponent : public Component
{
	COMPONENT(PointLightComponent, Category::Light);
	DEPENDS_ON(TransformComponent);

	PointLight m_PointLight;

public:
	PointLightComponent::PointLightComponent(Entity& owner, const JSON::json& data);
	~PointLightComponent() = default;

	Matrix getAbsoluteTransform() { return getTransformComponent()->getAbsoluteTransform(); }
	const PointLight& getPointLight() const { return m_PointLight; }

	float getDiffuseIntensity() const { return m_PointLight.diffuseIntensity; }
	void setDiffuseIntensity(float diffuseIntensity) { m_PointLight.diffuseIntensity = diffuseIntensity; }
	Color getDiffuseColor() const { return m_PointLight.diffuseColor; }
	void setDiffuseColor(const Color& diffuseColor) { m_PointLight.diffuseColor = diffuseColor; }
	Color getAmbientColor() const { return m_PointLight.ambientColor; }
	void setAmbientColor(const Color& ambientColor) { m_PointLight.ambientColor = ambientColor; }
	float getRange() const { return m_PointLight.range; }
	void setRange(float range) { m_PointLight.range = range; }

	JSON::json getJSON() const override;
	void draw() override;
};

DECLARE_COMPONENT(PointLightComponent);
