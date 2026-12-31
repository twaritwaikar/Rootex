#include "streaming_audio_buffer.h"

#include "framework/systems/audio_system.h"
#include "resource_files/audio_resource_file.h"

void StreamingAudioBuffer::initializeBuffers()
{
	PANIC(m_AudioFile->getType() != ResourceFile::Type::Audio, "AudioSystem: Trying to load a non-WAV file in a sound buffer");

	AL_CHECK(alGenBuffers(BUFFER_COUNT, m_Buffers));

	ALsizei blockAlign = m_AudioFile->getChannels() * (m_AudioFile->getBitDepth() / 8.0);

	m_BufferSize = m_AudioFile->getAudioDataSize() / BUFFER_COUNT;
	m_BufferSize -= (m_BufferSize % blockAlign);
	if (m_BufferSize == 0) // Too small to be sliced
	{
		m_BufferSize = m_AudioFile->getAudioDataSize() - (m_AudioFile->getAudioDataSize() % blockAlign);
	}

	rewind(false);
}

void StreamingAudioBuffer::rewind(bool isLooping)
{
	ALsizei blockAlign = m_AudioFile->getChannels() * (m_AudioFile->getBitDepth() / 8.0);

	// OpenAL rejects a partial sample frame
	const long long frames = m_AudioFile->getAudioDataSize() / blockAlign;
	long long first = 0, last = frames;
	if (m_SectionEnd > m_SectionStart)
	{
		last = std::min(frames, (long long)std::llround(m_SectionEnd * m_AudioFile->getFrequency()));
		first = std::max(0ll, std::min(last, (long long)std::llround(m_SectionStart * m_AudioFile->getFrequency())));
	}
	m_BufferBegin = m_AudioFile->getAudioData() + first * blockAlign;
	m_BufferEnd = m_AudioFile->getAudioData() + last * blockAlign;
	m_BufferCursor = m_BufferBegin;

	m_BufferQueueLength = loadNewBuffers(MAX_BUFFER_QUEUE_LENGTH, isLooping);
}

void StreamingAudioBuffer::destroyBuffers()
{
	AL_CHECK(alDeleteBuffers(BUFFER_COUNT, m_Buffers));
}

int StreamingAudioBuffer::loadNewBuffers(int count, bool isLooping)
{
	int filled = 0;
	while (filled < count)
	{
		if (m_BufferCursor == m_BufferEnd) // Data has exhausted
		{
			if (isLooping && m_BufferEnd != m_BufferBegin) // Re-queue if looping
			{
				m_BufferCursor = m_BufferBegin;
			}
			else
			{
				break;
			}
		}

		// Only take what you can if data is not left enough to entirely fill the next buffer
		const char* chunkEnd = m_BufferEnd - m_BufferCursor > m_BufferSize ? m_BufferCursor + m_BufferSize : m_BufferEnd;

		AL_CHECK(alBufferData(
		    m_Buffers[filled],
		    m_AudioFile->getFormat(),
		    m_BufferCursor,
		    chunkEnd - m_BufferCursor,
		    m_AudioFile->getFrequency()));

		m_BufferCursor = chunkEnd;
		filled++;
	}

	return filled;
}

StreamingAudioBuffer::StreamingAudioBuffer(Ref<AudioResourceFile> audioFile)
    : AudioBuffer(audioFile)
{
	initializeBuffers();
}

StreamingAudioBuffer::~StreamingAudioBuffer()
{
	destroyBuffers();
}

void StreamingAudioBuffer::setSection(double start, double end)
{
	m_SectionStart = start;
	m_SectionEnd = end;
}

ALuint* StreamingAudioBuffer::getBuffers()
{
	return m_Buffers;
}

int StreamingAudioBuffer::getBufferQueueLength()
{
	return m_BufferQueueLength;
}
