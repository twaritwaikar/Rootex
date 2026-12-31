#include "beat_preview.h"

#include <cmath>

#include "core/resource_loader.h"
#include "core/resource_files/audio_resource_file.h"

static const float s_Tau = 6.2831853f;
static const float s_TickSeconds = 0.05f;

BeatPreview::~BeatPreview()
{
	stop();
	if (m_Source)
	{
		alDeleteSources(1, &m_Source);
		alDeleteBuffers(1, &m_Buffer);
	}
}

bool BeatPreview::load(const String& path, float silentSeconds)
{
	stop();
	m_Position = 0.0;
	Ref<AudioResourceFile> file = path.empty() ? nullptr : ResourceLoader::CreateAudioResourceFile(path);
	if (!file || !file->getAudioData() || (file->getBitDepth() != 8 && file->getBitDepth() != 16))
	{
		m_Channels = 1;
		m_Rate = 44100;
		m_Samples.assign((size_t)(silentSeconds * m_Rate), 0);
		analyse();
		return path.empty();
	}

	m_Channels = file->getChannels();
	m_Rate = (int)file->getFrequency();
	if (file->getBitDepth() == 16)
	{
		const short* data = (const short*)file->getAudioData();
		m_Samples.assign(data, data + file->getAudioDataSize() / 2);
	}
	else
	{
		const unsigned char* data = (const unsigned char*)file->getAudioData();
		m_Samples.resize(file->getAudioDataSize());
		for (size_t i = 0; i < m_Samples.size(); i++)
		{
			m_Samples[i] = (short)((data[i] - 128) * 256);
		}
	}
	analyse();
	return true;
}

void BeatPreview::analyse()
{
	const size_t block = (size_t)(BlockSeconds * m_Rate) * m_Channels;
	const size_t count = m_Samples.size() / block;
	m_Peaks.assign(count, 0.0f);
	m_Onsets.assign(count, 0.0f);
	float before = 0.0f;
	float highest = 0.0f;
	for (size_t i = 0; i < count; i++)
	{
		float peak = 0.0f, energy = 0.0f;
		for (size_t j = i * block; j < (i + 1) * block; j++)
		{
			const float value = std::abs(m_Samples[j] / 32768.0f);
			peak = std::max(peak, value);
			energy += value * value;
		}
		energy = std::sqrt(energy / block);
		m_Peaks[i] = peak;
		m_Onsets[i] = std::max(0.0f, energy - before);
		highest = std::max(highest, m_Onsets[i]);
		before = energy;
	}
	for (float& onset : m_Onsets)
	{
		onset = highest > 0.0f ? onset / highest : 0.0f;
	}
}

void BeatPreview::play(float from, float loopStart, float loopEnd, const Vector<Tick>& ticks, float musicVolume,
    float tickVolume, float speed)
{
	stop();
	if (!m_Source)
	{
		alGenSources(1, &m_Source);
		alGenBuffers(1, &m_Buffer);
		alSourcei(m_Source, AL_SOURCE_RELATIVE, AL_TRUE);
	}
	m_Looping = loopEnd > loopStart;
	const float duration = getDuration();
	m_SegmentStart = std::max(0.0f, std::min(m_Looping ? loopStart : from, duration));
	const float end = std::max(m_SegmentStart, std::min(m_Looping ? loopEnd : duration, duration));
	const size_t first = (size_t)(m_SegmentStart * m_Rate);
	const size_t frames = (size_t)((end - m_SegmentStart) * m_Rate);
	if (frames == 0)
	{
		return;
	}
	m_SegmentLength = (float)frames / m_Rate;

	Vector<short> segment(frames * m_Channels);
	const size_t available = std::min(segment.size(), m_Samples.size() - first * m_Channels);
	for (size_t i = 0; i < available; i++)
	{
		segment[i] = (short)(m_Samples[first * m_Channels + i] * musicVolume);
	}
	const size_t tickFrames = (size_t)(s_TickSeconds * m_Rate);
	for (const Tick& tick : ticks)
	{
		const long long at = (long long)((tick.time - m_SegmentStart) * m_Rate);
		if (at < 0 || at >= (long long)frames)
		{
			continue;
		}
		for (size_t i = 0; i < tickFrames && at + i < frames; i++)
		{
			const float t = (float)i / m_Rate;
			// A click to mark the instant, then a tone which tells the key
			const float click = i < 60 ? (i % 2 ? 0.6f : -0.6f) : 0.0f;
			const float value = (std::sin(s_Tau * tick.pitch * t) * std::exp(-t * 90.0f) + click) * tickVolume;
			for (int channel = 0; channel < m_Channels; channel++)
			{
				short& sample = segment[(at + i) * m_Channels + channel];
				sample = (short)std::max(-32768.0f, std::min(32767.0f, sample + value * 26000.0f));
			}
		}
	}

	alBufferData(m_Buffer, m_Channels == 2 ? AL_FORMAT_STEREO16 : AL_FORMAT_MONO16, segment.data(),
	    (ALsizei)(segment.size() * sizeof(short)), m_Rate);
	m_Speed = speed;
	const float offset = std::max(0.0f, std::min(from - m_SegmentStart, m_SegmentLength - 0.01f));
	alSourcei(m_Source, AL_BUFFER, m_Buffer);
	alSourcei(m_Source, AL_LOOPING, m_Looping ? AL_TRUE : AL_FALSE);
	alSourcef(m_Source, AL_PITCH, speed);
	alSourcef(m_Source, AL_SEC_OFFSET, offset);
	alSourcePlay(m_Source);
	m_Position = m_SegmentStart + offset;
	m_Playing = true;
}

void BeatPreview::stop()
{
	if (m_Source && m_Playing)
	{
		alSourceStop(m_Source);
		alSourcei(m_Source, AL_BUFFER, 0);
	}
	m_Playing = false;
}

void BeatPreview::update(float deltaSeconds)
{
	if (!m_Playing)
	{
		return;
	}
	ALint state = 0;
	alGetSourcei(m_Source, AL_SOURCE_STATE, &state);
	if (state != AL_PLAYING)
	{
		m_Playing = false;
		return;
	}
	float offset = 0.0f;
	alGetSourcef(m_Source, AL_SEC_OFFSET, &offset);
	const double reported = m_SegmentStart + offset;
	double position = m_Position + std::min(deltaSeconds, 0.1f) * m_Speed;
	if (m_Looping && position >= m_SegmentStart + m_SegmentLength)
	{
		position -= m_SegmentLength;
	}
	const double error = reported - position;
	m_Position = std::abs(error) > 0.08 ? reported : position + error * 0.08;
}
