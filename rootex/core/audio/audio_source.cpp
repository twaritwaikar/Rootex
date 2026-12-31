#include "audio_source.h"

#include "framework/systems/audio_system.h"
#include "static_audio_buffer.h"
#include "streaming_audio_buffer.h"
#include "AL/alext.h"

AudioSource::AudioSource(bool isStreaming)
    : m_IsStreaming(isStreaming)
{
	AL_CHECK(alGenSources(1, &m_SourceID));
}

AudioSource::~AudioSource()
{
	AL_CHECK(alDeleteSources(1, &m_SourceID));
}

void AudioSource::setLooping(bool enabled)
{
	AL_CHECK(alSourcei(m_SourceID, AL_LOOPING, enabled));
}

void AudioSource::queueNewBuffers()
{
	// Empty
}

void AudioSource::play()
{
	AL_CHECK(alSourcePlay(m_SourceID));
}

void AudioSource::pause()
{
	AL_CHECK(alSourcePause(m_SourceID));
}

void AudioSource::stop()
{
	AL_CHECK(alSourceStop(m_SourceID));
}

bool AudioSource::isPlaying() const
{
	ALenum state;
	AL_CHECK(alGetSourcei(m_SourceID, AL_SOURCE_STATE, &state));
	return state == AL_PLAYING;
}

bool AudioSource::isPaused() const
{
	ALenum state;
	AL_CHECK(alGetSourcei(m_SourceID, AL_SOURCE_STATE, &state));
	return state == AL_PAUSED;
}

bool AudioSource::isStopped() const
{
	ALenum state;
	AL_CHECK(alGetSourcei(m_SourceID, AL_SOURCE_STATE, &state));
	return state == AL_STOPPED;
}

bool AudioSource::isLooping() const
{
	ALint looping;
	AL_CHECK(alGetSourcei(m_SourceID, AL_LOOPING, &looping));
	return looping == AL_TRUE;
}

ALuint AudioSource::getSourceID() const
{
	return m_SourceID;
}

void AudioSource::setVelocity(const Vector3& velocity)
{
	AL_CHECK(alSourcefv(m_SourceID, AL_VELOCITY, &velocity.x));
}

void AudioSource::setVolume(float volume)
{
	AL_CHECK(alSourcef(m_SourceID, AL_GAIN, volume));
}

void AudioSource::setPosition(Vector3& position)
{
	AL_CHECK(alSource3f(m_SourceID, AL_POSITION, position.x, position.y, position.z));
}

void AudioSource::setRollOffFactor(ALfloat rolloffFactor)
{
	AL_CHECK(alSourcef(m_SourceID, AL_ROLLOFF_FACTOR, rolloffFactor));
}

void AudioSource::setReferenceDistance(ALfloat referenceDistance)
{
	AL_CHECK(alSourcef(m_SourceID, AL_REFERENCE_DISTANCE, referenceDistance));
}

void AudioSource::setMaxDistance(ALfloat maxDistance)
{
	AL_CHECK(alSourcef(m_SourceID, AL_MAX_DISTANCE, maxDistance));
}

void AudioSource::setModel(AudioSource::AttenuationModel distanceModel)
{
	AL_CHECK(alDistanceModel((ALenum)distanceModel));
}

StaticAudioSource::StaticAudioSource(Ref<StaticAudioBuffer> audio)
    : AudioSource(false)
    , m_StaticAudio(audio)
{
	AL_CHECK(alSourcei(m_SourceID, AL_BUFFER, audio->getBuffer()));
}

StaticAudioSource::~StaticAudioSource()
{
	// Detach before the buffer reference is released, else the buffer can't be deleted
	stop();
	AL_CHECK(alSourcei(m_SourceID, AL_BUFFER, 0));
}

float StaticAudioSource::getElapsedTimeS()
{
	float pos = 0;
	AL_CHECK(alGetSourcef(m_SourceID, AL_SEC_OFFSET, &pos));
	return pos;
}

float StaticAudioSource::getDuration() const
{
	return m_StaticAudio->getAudioFile()->getDuration();
}

StreamingAudioSource::StreamingAudioSource(Ref<StreamingAudioBuffer> audio)
    : AudioSource(true)
    , m_StreamingAudio(audio)
    , m_IsLooping(false)
{
	AL_CHECK(alSourceQueueBuffers(m_SourceID, m_StreamingAudio->getBufferQueueLength(), m_StreamingAudio->getBuffers()));
}

StreamingAudioSource::~StreamingAudioSource()
{
	stop();
	AL_CHECK(alSourcei(m_SourceID, AL_BUFFER, 0));
}

void StreamingAudioSource::setSection(double start, double end)
{
	stop();
	m_StreamingAudio->setSection(start, end);
}

void StreamingAudioSource::play()
{
	m_IsPlayRequested = true;

	if (isPlaying())
	{
		return;
	}

	// Anything but a paused source starts over
	if (!isPaused())
	{
		// Detaching empties the queue, which frees every buffer for refilling
		AL_CHECK(alSourcei(m_SourceID, AL_BUFFER, 0));
		m_StreamingAudio->rewind(isLooping());
		m_PlayedBytes = 0;
		AL_CHECK(alSourceQueueBuffers(m_SourceID, m_StreamingAudio->getBufferQueueLength(), m_StreamingAudio->getBuffers()));
	}

	AudioSource::play();
}

void StreamingAudioSource::pause()
{
	m_IsPlayRequested = false;
	AudioSource::pause();
}

void StreamingAudioSource::stop()
{
	m_IsPlayRequested = false;
	AudioSource::stop();
}

bool StreamingAudioSource::isLooping() const
{
	return m_IsLooping;
}

void StreamingAudioSource::setLooping(bool enabled)
{
	m_IsLooping = enabled;
}

void StreamingAudioSource::queueNewBuffers()
{
	// A stopped or paused source reports processed buffers too
	if (!m_IsPlayRequested)
	{
		return;
	}

	int numUsedUp;
	AL_CHECK(alGetSourcei(m_SourceID, AL_BUFFERS_PROCESSED, &numUsedUp));

	if (numUsedUp > 0)
	{
		ALuint freed[BUFFER_COUNT];
		AL_CHECK(alSourceUnqueueBuffers(m_SourceID, numUsedUp, freed));
		for (int i = 0; i < numUsedUp; i++)
		{
			ALint size = 0;
			AL_CHECK(alGetBufferi(freed[i], AL_SIZE, &size));
			m_PlayedBytes += size;
		}

		// Move the freed IDs to the front by swapping, overwriting would lose the other IDs
		ALuint* buffers = m_StreamingAudio->getBuffers();
		for (int i = 0; i < numUsedUp; i++)
		{
			std::swap(buffers[i], *std::find(buffers + i, buffers + BUFFER_COUNT, freed[i]));
		}

		// Buffers left unfilled stay idle in the array until the next rewind
		const int filled = m_StreamingAudio->loadNewBuffers(numUsedUp, isLooping());
		if (filled > 0)
		{
			AL_CHECK(alSourceQueueBuffers(m_SourceID, filled, m_StreamingAudio->getBuffers()));

			ALint state;
			AL_CHECK(alGetSourcei(m_SourceID, AL_SOURCE_STATE, &state));
			if (state != AL_PLAYING)
			{
				AL_CHECK(alSourcePlay(m_SourceID));
			}
		}
		else
		{
			int numQueued;
			AL_CHECK(alGetSourcei(m_SourceID, AL_BUFFERS_QUEUED, &numQueued));
			if (numQueued == 0) // Played to the end
			{
				m_IsPlayRequested = false;
			}
		}
	}
}

double StreamingAudioSource::getPlaybackPosition() const
{
	AudioResourceFile* file = m_StreamingAudio->getAudioFile();
	const double bytesPerSecond = (double)file->getFrequency() * file->getChannels() * (file->getBitDepth() / 8);
	double offset = 0.0;

	// With the latency of the device taken off, this is what is being heard rather than what is being mixed
	static const auto getSourceDoubles = alIsExtensionPresent("AL_SOFT_source_latency")
	    ? (LPALGETSOURCEDVSOFT)alGetProcAddress("alGetSourcedvSOFT")
	    : nullptr;
	if (getSourceDoubles && isPlaying())
	{
		ALdouble offsetAndLatency[2] = { 0.0, 0.0 };
		getSourceDoubles(m_SourceID, AL_SEC_OFFSET_LATENCY_SOFT, offsetAndLatency);
		offset = offsetAndLatency[0] - offsetAndLatency[1];
	}
	else
	{
		float seconds = 0.0f;
		AL_CHECK(alGetSourcef(m_SourceID, AL_SEC_OFFSET, &seconds));
		offset = seconds;
	}

	return std::max(0.0, m_PlayedBytes / bytesPerSecond + offset);
}

float StreamingAudioSource::getDuration() const
{
	return m_StreamingAudio->getAudioFile()->getDuration();
}
