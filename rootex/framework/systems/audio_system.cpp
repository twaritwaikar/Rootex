#include "audio_system.h"

#include <chrono>
#include <thread>

#include "framework/ecs_factory.h"
#include "components/audio/music_component.h"
#include "components/audio/short_music_component.h"
#include "components/physics/rigid_body_component.h"
#include "core/audio/audio_source.h"
#include "core/audio/static_audio_buffer.h"
#include "core/audio/streaming_audio_buffer.h"
#include "scene_loader.h"

String AudioSystem::GetALErrorString(int errID)
{
	switch (errID)
	{
	case AL_NO_ERROR:
		return "OK";
	case AL_INVALID_NAME:
		return "Invalid Name";
	case AL_INVALID_ENUM:
		return "Invalid Enum";
	case AL_INVALID_VALUE:
		return "Invalid Value";
	case AL_INVALID_OPERATION:
		return "Invalid Operation";
	case AL_OUT_OF_MEMORY:
		return "Out of Memory";
	}
	return "Unknown Error: " + std::to_string(errID);
}

String AudioSystem::GetALCErrorString(int errID)
{
	switch (errID)
	{
	case ALC_NO_ERROR:
		return "OK";
	case ALC_INVALID_DEVICE:
		return "Invalid Device";
	case ALC_INVALID_CONTEXT:
		return "Invalid Context";
	case ALC_INVALID_ENUM:
		return "Invalid Enum";
	case ALC_INVALID_VALUE:
		return "Invalid Value";
	case ALC_OUT_OF_MEMORY:
		return "Out of Memory";
	}
	return "Unknown Error: " + std::to_string(errID);
}

void AudioSystem::CheckALError(const char* msg, const char* fname, int line)
{
	ALenum err = alGetError();
	if (err != AL_NO_ERROR)
	{
		ERR("OpenAL error (" + std::to_string(err) + "): " + GetALErrorString(err) + " at " + String(fname) + ":" + std::to_string(line));
	}
}

void AudioSystem::CheckALCError(const char* msg, const char* fname, int line)
{
	ALCenum err = alcGetError(GetSingleton()->m_Device);
	if (err != ALC_NO_ERROR)
	{
		ERR("OpenALC error (" + std::to_string(err) + "): " + GetALCErrorString(err) + " at " + String(fname) + ":" + std::to_string(line));
	}
}

void AudioSystem::CheckALUTError(const char* msg, const char* fname, int line)
{
	ALenum err = alutGetError();
	if (err != ALUT_ERROR_NO_ERROR)
	{
		ERR("ALUT error (" + std::to_string(err) + "): " + alutGetErrorString(err) + " at " + String(fname) + ":" + std::to_string(line));
	}
}

bool AudioSystem::initialize(const JSON::json& systemData)
{
	if (systemData.is_object() && systemData.count("buses") && systemData.at("buses").is_object())
	{
		for (auto& [name, settings] : systemData.at("buses").items())
		{
			addBus(name);
			if (settings.is_object())
			{
				setBusVolume(name, settings.value("volume", 1.0f));
				setBusMuted(name, settings.value("muted", false));
			}
		}
	}

	if (!alutInit(NULL, NULL))
	{
		ERR("AudioSystem: AL, ALC, ALUT failed to initialize");
		return false;
	}
	return true;
}

AudioBus* AudioSystem::findBus(const String& name)
{
	for (auto& bus : m_Buses)
	{
		if (bus.name == name)
		{
			return &bus;
		}
	}
	return nullptr;
}

AudioBus* AudioSystem::requireBus(const String& name)
{
	AudioBus* bus = findBus(name);
	if (!bus)
	{
		WARN("Audio bus not found: " + name);
	}
	return bus;
}

Vector<String> AudioSystem::getBusNames() const
{
	Vector<String> names;
	for (auto& bus : m_Buses)
	{
		names.push_back(bus.name);
	}
	return names;
}

bool AudioSystem::hasBus(const String& name)
{
	return findBus(name) != nullptr;
}

void AudioSystem::addBus(const String& name)
{
	if (!findBus(name))
	{
		AudioBus bus;
		bus.name = name;
		m_Buses.push_back(bus);
	}
}

void AudioSystem::setBusVolume(const String& name, float volume)
{
	if (AudioBus* bus = requireBus(name))
	{
		bus->volume = std::max(volume, 0.0f);
		bus->fadeRemainingMs = 0.0f;
	}
}

float AudioSystem::getBusVolume(const String& name)
{
	AudioBus* bus = requireBus(name);
	return bus ? bus->volume : 1.0f;
}

void AudioSystem::setBusMuted(const String& name, bool muted)
{
	if (AudioBus* bus = requireBus(name))
	{
		bus->muted = muted;
	}
}

bool AudioSystem::isBusMuted(const String& name)
{
	AudioBus* bus = requireBus(name);
	return bus && bus->muted;
}

void AudioSystem::fadeBus(const String& name, float target, float durationMs)
{
	if (durationMs <= 0.0f)
	{
		setBusVolume(name, target);
	}
	else if (AudioBus* bus = requireBus(name))
	{
		bus->fadeTarget = std::max(target, 0.0f);
		bus->fadeRemainingMs = durationMs;
	}
}

float AudioSystem::getBusGain(const String& name)
{
	AudioBus* bus = requireBus(name);
	if (!bus)
	{
		return 1.0f;
	}

	float gain = bus->muted ? 0.0f : bus->volume;
	AudioBus* master = findBus("Master");
	if (master && master != bus)
	{
		gain *= master->muted ? 0.0f : master->volume;
	}
	return gain;
}

void AudioSystem::refreshGains()
{
	for (auto& mc : ECSFactory::GetAllMusicComponent())
	{
		mc.applyGain();
	}
	for (auto& smc : ECSFactory::GetAllShortMusicComponent())
	{
		smc.applyGain();
	}
}

void AudioSystem::begin()
{
	refreshGains();

	for (auto& mc : ECSFactory::GetAllMusicComponent())
	{
		if (mc.isPlayOnStart())
		{
			mc.play();
		}
	}
	for (auto& smc : ECSFactory::GetAllShortMusicComponent())
	{
		if (smc.isPlayOnStart())
		{
			smc.play();
		}
	}
}

void AudioSystem::update(float deltaMilliseconds)
{
	ZoneScoped;

	for (auto& bus : m_Buses)
	{
		if (bus.fadeRemainingMs > 0.0f)
		{
			const float step = std::min(deltaMilliseconds, bus.fadeRemainingMs);
			bus.volume += (bus.fadeTarget - bus.volume) * (step / bus.fadeRemainingMs);
			bus.fadeRemainingMs -= step;
			if (bus.fadeRemainingMs <= 0.0f)
			{
				bus.volume = bus.fadeTarget;
			}
		}
	}
	refreshGains();

	for (auto& mc : ECSFactory::GetAllMusicComponent())
	{
		if (!(mc.getOwner().getScene()->getIsScenePaused() && m_IsSystemPaused))
		{
			if (mc.getAudioSource())
			{
				mc.getAudioSource()->queueNewBuffers();
			}
			mc.update();
		}
	}
	for (auto& smc : ECSFactory::GetAllShortMusicComponent())
	{
		if (!(smc.getOwner().getScene()->getIsScenePaused() && m_IsSystemPaused))
		{
			smc.update();
		}
	}

	if (m_Listener)
	{
		m_Listener->update();
	}
}

AudioSystem* AudioSystem::GetSingleton()
{
	static AudioSystem singleton;
	return &singleton;
}

void AudioSystem::end()
{
	for (auto& mc : ECSFactory::GetAllMusicComponent())
	{
		mc.stop();
	}
	for (auto& smc : ECSFactory::GetAllShortMusicComponent())
	{
		smc.stop();
	}
}

void AudioSystem::setListener(AudioListenerComponent* listenerComponent)
{
	m_Listener = listenerComponent;
}

void AudioSystem::setConfig(const SceneSettings& sceneSettings)
{
	Scene* listenerScene = SceneLoader::GetSingleton()->getRootScene()->findScene(sceneSettings.listener);
	if (!listenerScene)
	{
		ERR("Listener scene not found with ID " + std::to_string(sceneSettings.listener));
		restoreListener();
		return;
	}

	AudioListenerComponent* listen = listenerScene->getEntity().getComponent<AudioListenerComponent>();
	if (!listen)
	{
		ERR("AudioListenerComponent not found on entity " + listenerScene->getFullName());
		restoreListener();
		return;
	}

	setListener(listen);
}

void AudioSystem::restoreListener()
{
	Scene* rootScene = SceneLoader::GetSingleton()->getRootScene();
	setListener(rootScene ? rootScene->getEntity().getComponent<AudioListenerComponent>() : nullptr);
}

void AudioSystem::shutDown()
{
	alutExit();
}

void AudioSystem::draw()
{
	System::draw();

	for (auto& bus : m_Buses)
	{
		ImGui::PushID(bus.name.c_str());
		float volume = bus.volume;
		if (ImGui::SliderFloat(bus.name.c_str(), &volume, 0.0f, 1.0f))
		{
			setBusVolume(bus.name, volume);
		}
		ImGui::SameLine();
		ImGui::Checkbox("Mute", &bus.muted);
		ImGui::PopID();
	}
}

AudioSystem::AudioSystem()
    : System("AudioSystem", UpdateOrder::Async, true)
{
	addBus("Master");
	addBus("Music");
	addBus("SFX");
}
