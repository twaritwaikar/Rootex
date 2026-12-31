#pragma once

/// Number of equal slices that an audio buffer is cut down into.
#define BUFFER_COUNT 50
/// Maximum number of buffers queued at once.
#define MAX_BUFFER_QUEUE_LENGTH BUFFER_COUNT / 25

#include "audio_buffer.h"
#include "framework/systems/audio_system.h"

/// An audio buffer that is streamed to the audio card instead of sent entirely at once. Allows faster startup for large audio files.
class StreamingAudioBuffer : public AudioBuffer
{
	ALuint m_Buffers[BUFFER_COUNT];
	ALsizei m_BufferSize;

	const char* m_BufferCursor;
	int m_BufferQueueLength;
	const char* m_BufferEnd;
	/// The stretch of the file which is played, in seconds; all of it when the end is not after the start
	double m_SectionStart = 0.0;
	double m_SectionEnd = 0.0;
	/// Where a pass of the stretch starts
	const char* m_BufferBegin;

	void initializeBuffers() override;
	void destroyBuffers() override;

public:
	StreamingAudioBuffer(Ref<AudioResourceFile> audioFile);
	~StreamingAudioBuffer();

	/// Fill the first count buffers, returns how many got data (fewer when non-looping data runs out).
	int loadNewBuffers(int count, bool isLooping);
	/// Go back to the start and fill the initial buffers. None of the buffers may be queued on a source.
	void rewind(bool isLooping);

	/// Plays, and loops, only this stretch of the file from the next rewind() on
	void setSection(double start, double end);
	double getSectionStart() const { return m_SectionStart; }
	double getSectionEnd() const { return m_SectionEnd; }

	ALuint* getBuffers();
	int getBufferQueueLength();
};
