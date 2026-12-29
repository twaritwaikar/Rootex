#pragma once

#include "component.h"

/// Adds fog and obscures objects w.r.t the near and far values.
class FogComponent : public Component
{
	COMPONENT(FogComponent, Category::Effect);

	float m_Near;
	float m_Far;
	Color m_Color;

public:
	FogComponent(Entity& owner, const JSON::json& data);
	FogComponent() = default;

	Color getColor() const { return m_Color; }
	float getNearDistance() const { return m_Near; }
	float getFarDistance() const { return m_Far; }
	void setColor(const Color& color) { m_Color = color; }
	void setNearDistance(float nearDistance) { m_Near = nearDistance; }
	void setFarDistance(float farDistance) { m_Far = farDistance; }

	JSON::json getJSON() const override;
	void draw() override;
};

DECLARE_COMPONENT(FogComponent);
