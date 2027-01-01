#include "layered_audio.h"

#include "core/resource_loader.h"
#include "core/resource_files/audio_resource_file.h"
#include "framework/systems/audio_system.h"
#include "os/os.h"

#include "AL/alext.h"

/// Without keepAlive() for this long the stream holds
static constexpr std::chrono::milliseconds HOLD_AFTER(400);
/// Seconds a segment takes to come in and go out, so that no join clicks
static constexpr double EDGE = 0.005;

static Vector<LayeredAudio*>& Live()
{
	// never freed: the Lua state's streams may be destroyed after the statics of this file
	static Vector<LayeredAudio*>* live = new Vector<LayeredAudio*>();
	return *live;
}

LayeredAudio::LayeredAudio()
{
	Live().push_back(this);
}

LayeredAudio::~LayeredAudio()
{
	halt();
	Live().erase(std::remove(Live().begin(), Live().end(), this), Live().end());
}

void LayeredAudio::StopAll()
{
	for (LayeredAudio* stream : Live())
	{
		stream->halt();
	}
}

bool LayeredAudio::load(const Vector<String>& paths)
{
	halt();
	m_Layers.clear();
	m_Gains.clear();
	m_Targets.clear();
	m_Peaks.clear();
	m_Held = false;
	for (const String& path : paths)
	{
		if (!OS::IsExists(path))
		{
			WARN("LayeredAudio: no file " + path);
			m_Layers.clear();
			return false;
		}
		Ref<AudioResourceFile> file = ResourceLoader::CreateAudioResourceFile(path);
		if (!file->getAudioData() || file->getFormat() != AL_FORMAT_STEREO16
		    || (!m_Layers.empty() && file->getFrequency() != m_Layers.front()->getFrequency()))
		{
			WARN("LayeredAudio: layers must be 16 bit stereo at one sample rate: " + path);
			m_Layers.clear();
			return false;
		}
		m_Layers.push_back(file);
	}
	if (m_Layers.empty())
	{
		return false;
	}
	m_Rate = (int)m_Layers.front()->getFrequency();
	m_Gains.assign(m_Layers.size(), 1.0f);
	m_Targets.assign(m_Layers.size(), 1.0f);
	m_Peaks.assign(m_Layers.size(), Peak());
	return true;
}

void LayeredAudio::schedule(double at, double from, double length, const Vector<float>& gains)
{
	// Times become frames by their ends, so that segments which abut in seconds abut in samples
	Segment segment;
	segment.at = std::llround(at * m_Rate);
	segment.from = std::llround(from * m_Rate);
	segment.length = std::llround((at + length) * m_Rate) - segment.at;
	segment.gains = gains;
	segment.gains.resize(m_Layers.size(), 0.0f);

	std::lock_guard<std::mutex> lock(m_Mutex);
	m_Segments.push_back(segment);
}

void LayeredAudio::setMaster(float master)
{
	std::lock_guard<std::mutex> lock(m_Mutex);
	m_Master = std::max(master, 0.0f);
}

void LayeredAudio::setGains(const Vector<float>& gains, bool atOnce)
{
	std::lock_guard<std::mutex> lock(m_Mutex);
	for (int layer = 0; layer < (int)std::min(gains.size(), m_Targets.size()); layer++)
	{
		m_Targets[layer] = std::max(gains[layer], 0.0f);
		if (atOnce)
		{
			m_Gains[layer] = m_Targets[layer];
		}
	}
}

void LayeredAudio::setGainTime(float seconds)
{
	std::lock_guard<std::mutex> lock(m_Mutex);
	m_GainTime = std::max(seconds, 0.001f);
}

void LayeredAudio::setPeak(int layer, float frequency, float q, float gain)
{
	std::lock_guard<std::mutex> lock(m_Mutex);
	if (layer < 0 || layer >= (int)m_Peaks.size())
	{
		return;
	}
	Peak& peak = m_Peaks[layer];
	if (gain == 0.0f || frequency <= 0.0f || frequency >= m_Rate / 2.0f || q <= 0.0f)
	{
		peak = Peak();
		return;
	}
	const double amplitude = std::pow(10.0, gain / 40.0);
	const double omega = 2.0 * 3.14159265358979323846 * frequency / m_Rate;
	const double alpha = std::sin(omega) / (2.0 * q);
	const double a0 = 1.0 + alpha / amplitude;
	peak.on = true;
	peak.b0 = (1.0 + alpha * amplitude) / a0;
	peak.b1 = -2.0 * std::cos(omega) / a0;
	peak.b2 = (1.0 - alpha * amplitude) / a0;
	peak.a1 = peak.b1;
	peak.a2 = (1.0 - alpha / amplitude) / a0;
}

void LayeredAudio::setHeld(bool held)
{
	m_Held = held;
}

void LayeredAudio::play()
{
	if (m_Layers.empty() || m_Running)
	{
		return;
	}
	AL_CHECK(alGenSources(1, &m_Source));
	AL_CHECK(alGenBuffers(BUFFERS, m_Buffers));
	// not placed in the world
	AL_CHECK(alSourcei(m_Source, AL_SOURCE_RELATIVE, AL_TRUE));
	AL_CHECK(alSourcef(m_Source, AL_ROLLOFF_FACTOR, 0.0f));
	if (alIsExtensionPresent("AL_SOFT_direct_channels"))
	{
		AL_CHECK(alSourcei(m_Source, AL_DIRECT_CHANNELS_SOFT, AL_TRUE));
	}
	m_Rendered = m_Played = 0;
	m_Paused = false;
	m_Alive = std::chrono::steady_clock::now();
	for (ALuint buffer : m_Buffers)
	{
		fill(buffer);
	}
	AL_CHECK(alSourceQueueBuffers(m_Source, BUFFERS, m_Buffers));
	AL_CHECK(alSourcePlay(m_Source));
	m_Running = true;
	m_Thread = std::thread(&LayeredAudio::run, this);
}

void LayeredAudio::stop()
{
	halt();
	m_Segments.clear();
}

void LayeredAudio::halt()
{
	m_Running = false;
	if (m_Thread.joinable())
	{
		m_Thread.join();
	}
	if (m_Source)
	{
		AL_CHECK(alSourceStop(m_Source));
		AL_CHECK(alSourcei(m_Source, AL_BUFFER, 0));
		AL_CHECK(alDeleteSources(1, &m_Source));
		AL_CHECK(alDeleteBuffers(BUFFERS, m_Buffers));
		m_Source = 0;
	}
}

void LayeredAudio::keepAlive()
{
	std::lock_guard<std::mutex> lock(m_Mutex);
	m_Alive = std::chrono::steady_clock::now();
}

double LayeredAudio::getPosition()
{
	std::lock_guard<std::mutex> lock(m_Mutex);
	if (!m_Source)
	{
		return 0.0;
	}
	static const auto getSourceDoubles = alIsExtensionPresent("AL_SOFT_source_latency")
	    ? (LPALGETSOURCEDVSOFT)alGetProcAddress("alGetSourcedvSOFT")
	    : nullptr;
	double offset = 0.0;
	ALint state = 0;
	AL_CHECK(alGetSourcei(m_Source, AL_SOURCE_STATE, &state));
	if (getSourceDoubles && state == AL_PLAYING)
	{
		ALdouble offsetAndLatency[2] = { 0.0, 0.0 };
		getSourceDoubles(m_Source, AL_SEC_OFFSET_LATENCY_SOFT, offsetAndLatency);
		offset = offsetAndLatency[0] - offsetAndLatency[1];
	}
	else
	{
		float seconds = 0.0f;
		AL_CHECK(alGetSourcef(m_Source, AL_SEC_OFFSET, &seconds));
		offset = seconds;
	}
	return std::max(0.0, (double)m_Played / m_Rate + offset);
}

void LayeredAudio::run()
{
	while (m_Running)
	{
		{
			std::lock_guard<std::mutex> lock(m_Mutex);
			const bool hold = m_Held || std::chrono::steady_clock::now() - m_Alive > HOLD_AFTER;
			if (hold != m_Paused)
			{
				m_Paused = hold;
				if (hold)
				{
					AL_CHECK(alSourcePause(m_Source));
				}
				else
				{
					AL_CHECK(alSourcePlay(m_Source));
				}
			}
			if (!m_Paused)
			{
				ALint processed = 0;
				AL_CHECK(alGetSourcei(m_Source, AL_BUFFERS_PROCESSED, &processed));
				for (; processed > 0; processed--)
				{
					ALuint buffer = 0;
					AL_CHECK(alSourceUnqueueBuffers(m_Source, 1, &buffer));
					m_Played += BUFFER_FRAMES;
					fill(buffer);
					AL_CHECK(alSourceQueueBuffers(m_Source, 1, &buffer));
				}
				// ran dry: the clock is in frames, so it loses nothing by starting again
				ALint state = 0;
				AL_CHECK(alGetSourcei(m_Source, AL_SOURCE_STATE, &state));
				if (state != AL_PLAYING)
				{
					AL_CHECK(alSourcePlay(m_Source));
				}
			}
		}
		std::this_thread::sleep_for(std::chrono::milliseconds(3));
	}
}

void LayeredAudio::fill(ALuint buffer)
{
	float mix[BUFFER_FRAMES * 2] = {};
	const long long first = m_Rendered;
	const long long edge = std::llround(EDGE * m_Rate);

	// the live gain of each layer over this buffer
	const float step = std::exp(-1.0f / (m_GainTime * m_Rate));
	m_Ramps.resize(m_Layers.size() * BUFFER_FRAMES);
	for (int layer = 0; layer < (int)m_Layers.size(); layer++)
	{
		float gain = m_Gains[layer];
		const float target = m_Targets[layer];
		for (int frame = 0; frame < BUFFER_FRAMES; frame++)
		{
			m_Ramps[layer * BUFFER_FRAMES + frame] = gain;
			gain = target + (gain - target) * step;
		}
		// settled, so that it stays exactly there
		m_Gains[layer] = std::abs(gain - target) < 1e-4f ? target : gain;
	}

	// a filtered layer is gathered on its own first, so that the filter hears only that layer
	Vector<float> filtered;
	for (int layer = 0; layer < (int)m_Layers.size(); layer++)
	{
		if (m_Peaks[layer].on)
		{
			filtered.resize(m_Layers.size() * BUFFER_FRAMES * 2, 0.0f);
			break;
		}
	}

	for (const Segment& segment : m_Segments)
	{
		const long long begin = std::max(first, segment.at);
		const long long end = std::min(first + BUFFER_FRAMES, segment.at + segment.length);
		if (begin >= end)
		{
			continue;
		}
		for (int layer = 0; layer < (int)m_Layers.size(); layer++)
		{
			const short* samples = (const short*)m_Layers[layer]->getAudioData();
			const long long frames = m_Layers[layer]->getAudioDataSize() / 4;
			const float gain = segment.gains[layer];
			if (gain == 0.0f)
			{
				continue;
			}
			const float* live = &m_Ramps[layer * BUFFER_FRAMES];
			float* into = m_Peaks[layer].on ? &filtered[layer * BUFFER_FRAMES * 2] : mix;
			for (long long frame = begin; frame < end; frame++)
			{
				const long long inside = frame - segment.at;
				const long long source = segment.from + inside;
				if (source < 0 || source >= frames)
				{
					continue;
				}
				const long long toEnd = segment.length - inside;
				const float fade = std::min(1.0f, (float)std::min(inside, toEnd) / edge);
				const float scale = gain * live[frame - first] * fade / 32768.0f;
				const int out = (int)(frame - first) * 2;
				into[out] += samples[source * 2] * scale;
				into[out + 1] += samples[source * 2 + 1] * scale;
			}
		}
	}

	// over every buffer, silent ones too, so that the filter rings out
	for (int layer = 0; layer < (int)m_Layers.size(); layer++)
	{
		Peak& filter = m_Peaks[layer];
		if (!filter.on)
		{
			continue;
		}
		const float* in = &filtered[layer * BUFFER_FRAMES * 2];
		for (int i = 0; i < BUFFER_FRAMES * 2; i++)
		{
			// transposed direct form II
			double* z = filter.state[i % 2];
			const double x = in[i];
			const double y = filter.b0 * x + z[0];
			z[0] = filter.b1 * x - filter.a1 * y + z[1];
			z[1] = filter.b2 * x - filter.a2 * y;
			mix[i] += (float)y;
		}
	}

	short out[BUFFER_FRAMES * 2];
	float peak = m_Peak;
	int clipped = 0;
	for (int i = 0; i < BUFFER_FRAMES * 2; i++)
	{
		const float value = mix[i] * m_Master;
		peak = std::max(peak, std::abs(value));
		clipped += std::abs(value) > 1.0f;
		out[i] = (short)std::lround(std::clamp(value, -1.0f, 1.0f) * 32767.0f);
	}
	m_Peak = peak;
	m_Clipped += clipped;
	m_Rendered += BUFFER_FRAMES;

	m_Segments.erase(std::remove_if(m_Segments.begin(), m_Segments.end(),
	                     [this](const Segment& segment) { return segment.at + segment.length <= m_Rendered; }),
	    m_Segments.end());

	AL_CHECK(alBufferData(buffer, AL_FORMAT_STEREO16, out, sizeof(out), m_Rate));
}
