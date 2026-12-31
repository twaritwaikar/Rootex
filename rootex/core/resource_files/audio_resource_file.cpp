#include "audio_resource_file.h"

#include <windows.h>

#include <algorithm>

AudioResourceFile::AudioResourceFile(const FilePath& path)
    : ResourceFile(Type::Audio, path)
    , m_AudioDataSize(0)
    , m_BitDepth(0)
    , m_Channels(0)
    , m_FileView(nullptr)
    , m_DecompressedAudioBuffer(nullptr)
    , m_Format(0)
    , m_Frequency(0)
{
	reimport();
}

AudioResourceFile::~AudioResourceFile()
{
	resetBuffer();
}

void AudioResourceFile::resetBuffer()
{
	if (m_FileView)
	{
		UnmapViewOfFile(m_FileView);
		m_FileView = nullptr;
	}
	m_DecompressedAudioBuffer = nullptr;
	m_AudioDataSize = 0;
}

/// The whole file, or nullptr. The view alone keeps the file mapped
static const char* MapFile(const String& path, size_t& size)
{
	HANDLE file = CreateFileW(OS::GetAbsolutePath(path).wstring().c_str(), GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, nullptr, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);
	if (file == INVALID_HANDLE_VALUE)
	{
		return nullptr;
	}

	const char* view = nullptr;
	LARGE_INTEGER fileSize = {};
	if (GetFileSizeEx(file, &fileSize))
	{
		if (HANDLE mapping = CreateFileMappingW(file, nullptr, PAGE_READONLY, 0, 0, nullptr))
		{
			view = (const char*)MapViewOfFile(mapping, FILE_MAP_READ, 0, 0, 0);
			CloseHandle(mapping);
		}
	}
	CloseHandle(file);
	size = (size_t)fileSize.QuadPart;
	return view;
}

template <class T>
static T ReadAt(const char* data)
{
	T value;
	memcpy(&value, data, sizeof(T));
	return value;
}

void AudioResourceFile::reimport()
{
	ResourceFile::reimport();

	resetBuffer();
	m_Format = 0;
	m_Frequency = 0;
	m_BitDepth = 0;
	m_Channels = 0;
	m_Duration = 0;

	size_t fileSize = 0;
	m_FileView = MapFile(m_Path.generic_string(), fileSize);
	if (!m_FileView || fileSize < 12 || memcmp(m_FileView, "RIFF", 4) != 0 || memcmp(m_FileView + 8, "WAVE", 4) != 0)
	{
		ERR("Could not read WAV file: " + m_Path.generic_string());
		return;
	}

	// Chunks follow the header, each an id, a size and that many bytes, padded to an even count
	const char* samples = nullptr;
	size_t samplesSize = 0;
	int encoding = 0;
	for (size_t offset = 12; offset + 8 <= fileSize;)
	{
		const char* chunk = m_FileView + offset;
		const size_t chunkSize = std::min<size_t>(ReadAt<unsigned int>(chunk + 4), fileSize - offset - 8);
		if (memcmp(chunk, "fmt ", 4) == 0 && chunkSize >= 16)
		{
			encoding = ReadAt<unsigned short>(chunk + 8);
			m_Channels = ReadAt<unsigned short>(chunk + 10);
			m_Frequency = (float)ReadAt<unsigned int>(chunk + 12);
			m_BitDepth = ReadAt<unsigned short>(chunk + 22);
		}
		else if (memcmp(chunk, "data", 4) == 0)
		{
			samples = chunk + 8;
			samplesSize = chunkSize;
		}
		offset += 8 + chunkSize + (chunkSize & 1);
	}

	const bool isPCM = encoding == 1 || encoding == 0xFFFE;
	if (!samples || !isPCM || (m_Channels != 1 && m_Channels != 2) || (m_BitDepth != 8 && m_BitDepth != 16) || m_Frequency <= 0.0f)
	{
		ERR("Only mono and stereo 8 and 16 bit PCM WAV files are supported: " + m_Path.generic_string());
		return;
	}

	m_DecompressedAudioBuffer = samples;
	m_AudioDataSize = (ALsizei)samplesSize;
	m_Format = m_Channels == 1
	    ? (m_BitDepth == 8 ? AL_FORMAT_MONO8 : AL_FORMAT_MONO16)
	    : (m_BitDepth == 8 ? AL_FORMAT_STEREO8 : AL_FORMAT_STEREO16);
	m_Duration = m_AudioDataSize * 8.0f / (m_Channels * m_BitDepth) / m_Frequency;
}
