#include "light_system.h"

#include "core/renderer/shaders/register_locations_pixel_shader.h"
#include "components/visual/light/point_light_component.h"
#include "components/visual/light/static_point_light_component.h"
#include "components/visual/light/directional_light_component.h"
#include "components/visual/light/spot_light_component.h"
#include "components/space/transform_component.h"
#include "framework/systems/render_system.h"

#include <algorithm>
#include <cmath>

/// Extra depth towards the light, so casters outside the camera's view are kept
#define SHADOW_CASTER_MARGIN 50.0f

LightSystem::LightSystem()
    : System("LightSystem", UpdateOrder::Async, false)
{
}

LightSystem* LightSystem::GetSingleton()
{
	static LightSystem singleton;
	return &singleton;
}

StaticPointLightsInfo LightSystem::getStaticPointLights()
{
	StaticPointLightsInfo staticLights;
	ComponentArray<StaticPointLightComponent>& staticPointLightComponents = ECSFactory::GetAllStaticPointLightComponent();

	int i = 0;
	for (auto&& staticLight : staticPointLightComponents)
	{
		Vector3 transformedPosition = staticLight.getAbsoluteTransform().Translation();
		const PointLight& pointLight = staticLight.getPointLight();

		staticLights.pointLightInfos[i].ambientColor = pointLight.ambientColor;
		staticLights.pointLightInfos[i].diffuseColor = pointLight.diffuseColor;
		staticLights.pointLightInfos[i].diffuseIntensity = pointLight.diffuseIntensity;
		staticLights.pointLightInfos[i].attConst = pointLight.attConst;
		staticLights.pointLightInfos[i].attLin = pointLight.attLin;
		staticLights.pointLightInfos[i].attQuad = pointLight.attQuad;
		staticLights.pointLightInfos[i].lightPos = transformedPosition;
		staticLights.pointLightInfos[i].range = pointLight.range;
		i++;
		if (i == MAX_STATIC_POINT_LIGHTS)
		{
			break;
		}
	}
	return staticLights;
}

LightsInfo LightSystem::getDynamicLights()
{
	LightsInfo lights;

	Vector3 cameraPos = RenderSystem::GetSingleton()->getCamera()->getAbsolutePosition();
	lights.cameraPos = cameraPos;

	Vector<PointLightComponent*> pointLightComponents;
	for (auto&& light : ECSFactory::GetAllPointLightComponent())
	{
		pointLightComponents.push_back(&light);
	}
	// Nearest lights first, so the ones dropped are the farthest
	std::sort(pointLightComponents.begin(), pointLightComponents.end(), [cameraPos](PointLightComponent* a, PointLightComponent* b) {
		return Vector3::DistanceSquared(cameraPos, a->getAbsoluteTransform().Translation()) < Vector3::DistanceSquared(cameraPos, b->getAbsoluteTransform().Translation());
	});

	int i = 0;
	for (auto* light : pointLightComponents)
	{
		Vector3 transformedPosition = light->getAbsoluteTransform().Translation();
		const PointLight& pointLight = light->getPointLight();

		lights.pointLightInfos[i].ambientColor = pointLight.ambientColor;
		lights.pointLightInfos[i].diffuseColor = pointLight.diffuseColor;
		lights.pointLightInfos[i].diffuseIntensity = pointLight.diffuseIntensity;
		lights.pointLightInfos[i].attConst = pointLight.attConst;
		lights.pointLightInfos[i].attLin = pointLight.attLin;
		lights.pointLightInfos[i].attQuad = pointLight.attQuad;
		lights.pointLightInfos[i].lightPos = transformedPosition;
		lights.pointLightInfos[i].range = pointLight.range;
		i++;
		if (i == MAX_DYNAMIC_POINT_LIGHTS)
		{
			break;
		}
	}
	lights.pointLightCount = i;

	ComponentArray<DirectionalLightComponent>& directionalLightComponents = ECSFactory::GetAllDirectionalLightComponent();
	if (directionalLightComponents.size() > 0)
	{
		if (directionalLightComponents.size() > 1)
		{
			WARN("Directional lights specified are greater than 1. Using only the first directional light found.");
		}

		DirectionalLightComponent& light = directionalLightComponents[0];
		const DirectionalLight& directionalLight = light.getDirectionalLight();
		const Vector3& forward = light.getDirection();

		lights.directionalLightInfo.direction = forward;
		lights.directionalLightInfo.diffuseIntensity = directionalLight.diffuseIntensity;
		lights.directionalLightInfo.ambientColor = directionalLight.ambientColor;
		lights.directionalLightInfo.diffuseColor = directionalLight.diffuseColor;
		lights.directionalLightPresent = 1;
	}

	Vector<SpotLightComponent*> spotLightComponents;
	for (auto&& light : ECSFactory::GetAllSpotLightComponent())
	{
		spotLightComponents.push_back(&light);
	}
	std::sort(spotLightComponents.begin(), spotLightComponents.end(), [cameraPos](SpotLightComponent* a, SpotLightComponent* b) {
		return Vector3::DistanceSquared(cameraPos, a->getAbsoluteTransform().Translation()) < Vector3::DistanceSquared(cameraPos, b->getAbsoluteTransform().Translation());
	});

	i = 0;
	for (auto* light : spotLightComponents)
	{
		Matrix transform = light->getAbsoluteTransform();
		const SpotLight& spotLight = light->getSpotLight();

		lights.spotLightInfos[i] = {
			spotLight.ambientColor,
			spotLight.diffuseColor,
			spotLight.diffuseIntensity,
			spotLight.attConst,
			spotLight.attLin,
			spotLight.attQuad,
			transform.Translation(),
			spotLight.range,
			transform.Forward(),
			spotLight.spot,
			cos(spotLight.angleRange)
		};
		i++;
		if (i == MAX_DYNAMIC_SPOT_LIGHTS)
		{
			break;
		}
	}
	lights.spotLightCount = i;

	return lights;
}

Optional<DirectionalShadow> LightSystem::getDirectionalShadow(CameraComponent* camera, unsigned int shadowMapResolution)
{
	ComponentArray<DirectionalLightComponent>& directionalLightComponents = ECSFactory::GetAllDirectionalLightComponent();
	if (!camera || directionalLightComponents.size() == 0)
	{
		return {};
	}

	DirectionalLightComponent& light = directionalLightComponents[0];
	const DirectionalLight& directionalLight = light.getDirectionalLight();
	if (!directionalLight.castShadows)
	{
		return {};
	}

	Vector3 direction = light.getDirection();
	const float length = direction.Length();
	if (!std::isfinite(length) || length < 1e-6f)
	{
		return {};
	}
	direction /= length;

	// Camera frustum cut at the shadow distance. The camera looks down -Z, right handed
	const Matrix& projection = camera->getProjectionMatrix();
	const float nearPlane = projection._43 / projection._33;
	const float farPlane = projection._43 / (projection._33 + 1.0f);
	const float cutPlane = std::max(std::min(farPlane, directionalLight.shadowDistance), nearPlane + 0.1f);
	const float fov = 2.0f * std::atan(1.0f / projection._22);
	const float aspectRatio = projection._22 / projection._11;
	const Matrix cutProjection = Matrix::CreatePerspectiveFieldOfView(fov, aspectRatio, nearPlane, cutPlane);
	const Matrix inverseViewProjection = (camera->getViewMatrix() * cutProjection).Invert();

	Vector3 corners[8];
	Vector3 center = Vector3::Zero;
	for (int i = 0; i < 8; i++)
	{
		const Vector3 ndc((i & 1) ? 1.0f : -1.0f, (i & 2) ? 1.0f : -1.0f, (i & 4) ? 1.0f : 0.0f);
		corners[i] = Vector3::Transform(ndc, inverseViewProjection);
		center += corners[i];
	}
	center /= 8.0f;

	// A bounding sphere keeps the map's size constant while the camera rotates
	float radius = 0.0f;
	for (auto& corner : corners)
	{
		radius = std::max(radius, Vector3::Distance(center, corner));
	}
	radius = std::ceil(radius * 16.0f) / 16.0f;
	if (!std::isfinite(radius) || radius <= 0.0f)
	{
		return {};
	}

	const Vector3 up = std::abs(direction.y) > 0.99f ? Vector3(1.0f, 0.0f, 0.0f) : Vector3(0.0f, 1.0f, 0.0f);

	// Move in whole shadow texels only, so that shadow edges don't shimmer with the camera
	const Matrix lightRotation = Matrix::CreateLookAt(Vector3::Zero, direction, up);
	const float texelSize = 2.0f * radius / shadowMapResolution;
	Vector3 lightSpaceCenter = Vector3::Transform(center, lightRotation);
	lightSpaceCenter.x = std::floor(lightSpaceCenter.x / texelSize) * texelSize;
	lightSpaceCenter.y = std::floor(lightSpaceCenter.y / texelSize) * texelSize;
	center = Vector3::Transform(lightSpaceCenter, lightRotation.Invert());

	DirectionalShadow shadow;
	shadow.view = Matrix::CreateLookAt(center - direction * (radius + SHADOW_CASTER_MARGIN), center, up);
	shadow.projection = Matrix::CreateOrthographic(2.0f * radius, 2.0f * radius, 0.0f, 2.0f * radius + SHADOW_CASTER_MARGIN);
	shadow.strength = std::clamp(directionalLight.shadowStrength, 0.0f, 1.0f);
	shadow.normalBias = directionalLight.shadowNormalBias;
	return shadow;
}
