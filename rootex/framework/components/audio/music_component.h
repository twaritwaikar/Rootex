#pragma once

#include "audio_component.h"

#include "core/audio/audio_source.h"
#include "core/audio/streaming_audio_buffer.h"
#include "core/event_manager.h"
#include "core/resource_loader.h"

class MusicComponent : public AudioComponent
{
	COMPONENT(MusicComponent, Category::Audio);

	Ref<StreamingAudioSource> m_StreamingAudioSource;
	Ref<StreamingAudioBuffer> m_StreamingAudioBuffer;
	Ref<AudioResourceFile> m_AudioFile;

public:
	MusicComponent(Entity& owner, const JSON::json& data);
	~MusicComponent();

	AudioResourceFile* getAudioFile() const { return m_AudioFile.get(); }
	String getAudioPath() const { return m_AudioFile->getPath().generic_string(); }
	double getPlaybackPosition() const override { return m_StreamingAudioSource ? m_StreamingAudioSource->getPlaybackPosition() : -1.0; }
	void setAudioFile(Ref<AudioResourceFile> audioFile);
	/// Stops; the next play() plays and loops this stretch of the file, in seconds (0, 0: all of it)
	void setSection(double start, double end);

	bool setupData() override;
	JSON::json getJSON() const override;
	void draw() override;
};

DECLARE_COMPONENT(MusicComponent);
