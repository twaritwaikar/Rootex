#pragma once

#include "resource_file.h"

#include "al.h"
#include "AL/alut.h"

/// Representation of an audio file. Only 8 and 16 bit PCM .wav files are supported.
/// The file stays mapped, and cannot be overwritten, while this exists.
class AudioResourceFile : public ResourceFile
{
	ALenum m_Format;
	float m_Frequency;
	int m_BitDepth;
	int m_Channels;
	float m_Duration;

	/// The file, mapped read only, so that its samples are paged in from disk and take no committed memory
	const char* m_FileView;
	/// The samples, inside the view
	const char* m_DecompressedAudioBuffer;
	ALsizei m_AudioDataSize;

	explicit AudioResourceFile(const FilePath& path);

	friend class ResourceLoader;

	void resetBuffer();

public:
	explicit AudioResourceFile(AudioResourceFile&) = delete;
	explicit AudioResourceFile(AudioResourceFile&&) = delete;
	~AudioResourceFile();

	void reimport() override;

	const char* getAudioData() const { return m_DecompressedAudioBuffer; }
	/// Get size of decompressed audio data.
	ALsizei getAudioDataSize() const { return m_AudioDataSize; }
	/// Returns the same enum value that OpenAL uses.
	ALenum getFormat() const { return m_Format; }
	float getFrequency() const { return m_Frequency; }
	int getBitDepth() const { return m_BitDepth; }
	int getChannels() const { return m_Channels; }
	/// Get the duration of the audio in seconds.
	float getDuration() const { return m_Duration; }
};
