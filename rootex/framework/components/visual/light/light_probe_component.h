#pragma once

#include "common/common.h"
#include "component.h"
#include "components/space/transform_component.h"

/// Marks a point where the environment light is captured. Bake with "Bake Light Probes" in the editor,
/// RTX.BakeLightProbes() or the RTX_BAKE_PROBES=1 environment variable (see EnvironmentLighting).
class LightProbeComponent : public Component
{
	COMPONENT(LightProbeComponent, Category::Light);
	DEPENDS_ON(TransformComponent);

public:
	LightProbeComponent(Entity& owner, const JSON::json& data);
	~LightProbeComponent() = default;

	JSON::json getJSON() const override;
	void draw() override;
};

DECLARE_COMPONENT(LightProbeComponent);
