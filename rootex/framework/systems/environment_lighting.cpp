#include "environment_lighting.h"

#include "components/visual/light/directional_light_component.h"
#include "os/os.h"
#include "scene_loader.h"

#include <algorithm>
#include <cstdlib>

/// Share of the flat ambient colour which the probes replace; the rest stays as a floor under dark corners
#define ENVIRONMENT_SHARE 0.85f

static float Luminance(const Vector3& color)
{
	return color.x * 0.299f + color.y * 0.587f + color.z * 0.114f;
}

EnvironmentLighting* EnvironmentLighting::GetSingleton()
{
	static EnvironmentLighting singleton;
	return &singleton;
}

String EnvironmentLighting::getProbeFile() const
{
	Scene* scene = SceneLoader::GetSingleton()->getCurrentScene();
	if (!scene)
	{
		return "";
	}
	String path = scene->getScenePath();
	const size_t extension = path.rfind(".scene.json");
	return extension == String::npos ? "" : path.substr(0, extension) + ".probes.json";
}

void EnvironmentLighting::computeGain()
{
	float captured = 0.0f;
	for (auto& probe : m_Probes)
	{
		captured += Luminance(probe.sh[0]);
	}
	captured /= std::max((int)m_Probes.size(), 1);

	float flat = 0.1f;
	if (!ECSFactory::GetAllDirectionalLightComponent().empty())
	{
		const Color& ambient = ECSFactory::GetAllDirectionalLightComponent()[0].getDirectionalLight().ambientColor;
		flat = Luminance(Vector3(ambient.x, ambient.y, ambient.z));
	}
	// Night scenes capture very little, and must stay as readable as they were
	m_Gain = std::clamp(flat / std::max(captured, 1e-4f), 0.5f, 16.0f);
}

void EnvironmentLighting::load()
{
	m_Probes.clear();
	if (std::getenv("RTX_BAKE_PROBES"))
	{
		requestBake();
	}

	const String path = getProbeFile();
	if (path.empty() || !OS::IsExists(path))
	{
		return;
	}

	try
	{
		const JSON::json data = OS::LoadFileContentsToJSONObject(path);
		for (auto& entry : data.at("probes"))
		{
			Probe probe;
			const JSON::json& position = entry.at("position");
			probe.position = { position.at(0), position.at(1), position.at(2) };
			for (int i = 0; i < COEFFICIENTS; i++)
			{
				const JSON::json& value = entry.at("sh").at(i);
				probe.sh[i] = { value.at(0), value.at(1), value.at(2) };
			}
			m_Probes.push_back(probe);
		}
	}
	catch (const std::exception& error)
	{
		WARN("Could not read light probes from " + path + ": " + error.what());
		m_Probes.clear();
	}
	computeGain();
	PRINT("Loaded " + std::to_string(m_Probes.size()) + " light probes from " + path);
}

void EnvironmentLighting::setProbes(const Vector<Probe>& probes)
{
	m_Probes = probes;
	computeGain();

	const String path = getProbeFile();
	if (path.empty())
	{
		WARN("This scene has no file to keep its light probes beside");
		return;
	}

	auto rounded = [](const Vector3& v) {
		auto round = [](float x) { return std::round(x * 100000.0) / 100000.0; };
		return JSON::json::array({ round(v.x), round(v.y), round(v.z) });
	};
	JSON::json data;
	data["probes"] = JSON::json::array();
	for (auto& probe : m_Probes)
	{
		JSON::json entry;
		entry["position"] = rounded(probe.position);
		entry["sh"] = JSON::json::array();
		for (auto& value : probe.sh)
		{
			entry["sh"].push_back(rounded(value));
		}
		data["probes"].push_back(entry);
	}
	const String text = data.dump() + "\n";
	if (OS::SaveFile(path, text.c_str(), text.size()))
	{
		PRINT("Saved " + std::to_string(m_Probes.size()) + " light probes to " + path);
	}
}

bool EnvironmentLighting::takeBakeRequest()
{
	const bool requested = m_IsBakeRequested;
	m_IsBakeRequested = false;
	return requested;
}

void EnvironmentLighting::fill(const Vector3& position, PerModelPSCB& buffer) const
{
	if (!m_IsEnabled || m_IsBaking || m_Probes.empty())
	{
		return;
	}

	Vector3 sum[COEFFICIENTS] = {};
	float total = 0.0f;
	for (auto& probe : m_Probes)
	{
		// Falls off steeply but never to nothing, so the blend changes smoothly as an object moves
		const float squared = Vector3::DistanceSquared(position, probe.position) + 1.0f;
		const float weight = 1.0f / (squared * squared * squared);
		total += weight;
		for (int i = 0; i < COEFFICIENTS; i++)
		{
			sum[i] += probe.sh[i] * weight;
		}
	}
	if (total <= 0.0f)
	{
		return;
	}

	const float scale = m_Gain * m_Strength / total;
	for (int i = 0; i < COEFFICIENTS; i++)
	{
		buffer.environment[i] = Vector4(sum[i].x * scale, sum[i].y * scale, sum[i].z * scale, 0.0f);
	}
	buffer.environment[0].w = ENVIRONMENT_SHARE;
}
