#pragma once

#include "audio/audio_source.h"
#include "component.h"
#include "entity.h"
#include "components/space/transform_component.h"
#include "components/physics/box_collider_component.h"
#include "components/physics/sphere_collider_component.h"
#include "components/physics/capsule_collider_component.h"

/// Component that plays audio according to the listener's position relative to the component.
class AudioComponent : public Component
{
	DEPENDS_ON(TransformComponent);
	SOFT_DEPENDS_ON(CapsuleColliderComponent);
	SOFT_DEPENDS_ON(BoxColliderComponent);
	SOFT_DEPENDS_ON(SphereColliderComponent);

	bool m_IsAttenuated;
	AudioSource::AttenuationModel m_AttenuationModel;
	ALfloat m_RolloffFactor;
	ALfloat m_ReferenceDistance;
	ALfloat m_MaxDistance;
	ALfloat m_Volume;
	String m_BusName;
	AudioSource* m_AudioSource = nullptr;
	/// Last gain sent to the source, negative if none was sent
	float m_AppliedGain = -1.0f;

protected:
	bool m_IsPlayOnStart;
	bool m_IsLooping;

	String m_AttenuationModelName = "Linear";

	void setAudioSource(AudioSource* audioSource)
	{
		m_AudioSource = audioSource;
		m_AppliedGain = -1.0f;
	}

public:
	AudioComponent(
	    Entity& owner,
	    bool playOnStart,
	    float volume,
	    bool isLooping,
	    bool attenuation,
	    AudioSource::AttenuationModel model,
	    ALfloat rolloffFactor,
	    ALfloat referenceDistance,
	    ALfloat maxDistance,
	    const String& busName);
	virtual ~AudioComponent() = default;

	void update();

	bool isPlayOnStart() const { return m_IsPlayOnStart; }
	bool isAttenuated() { return m_IsAttenuated; }

	void setPlaying(bool enabled);
	void play();
	void stop();

	void setLooping(bool enabled);
	bool isLooping();

	float getVolume() const { return m_Volume; }
	void setVolume(float volume);
	const String& getBusName() const { return m_BusName; }
	void setBusName(const String& busName);
	/// Send component volume * bus gain to the source, if it changed
	void applyGain();

	AudioSource* getAudioSource() { return m_AudioSource; }
	/// Seconds of this sound which have been heard since it was started, loops counted on. -1 if unknown
	virtual double getPlaybackPosition() const { return -1.0; }
	float getDuration() const { return m_AudioSource ? m_AudioSource->getDuration() : 0.0f; }
	bool isPlaying() const { return m_AudioSource && m_AudioSource->isPlaying(); }
	RigidBodyComponent* getCollider();

	bool setupData() override;
	JSON::json getJSON() const;
	void draw() override;
};
