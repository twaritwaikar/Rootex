#pragma once

#include <atomic>
#include <chrono>
#include <mutex>
#include <thread>

#include "common/common.h"
#include "al.h"

class AudioResourceFile;

/// Plays several files of one length (the stems of a track) as one stream, each at its own volume. It is mixed
/// in software, so the layers cannot drift apart by even a sample. What plays is a schedule of segments: from a
/// time on the stream's clock, a stretch of the files at a gain per layer. Between segments it is silent.
/// Each layer also has a live gain (1 unless set) which multiplies its segments' and is eased to, for a mix which
/// changes while a long segment plays. A layer may also be run through one peaking filter (setPeak).
/// The mix is not limited or compressed: keep the master low enough for the loudest sum (see getPeak()).
/// Needs keepAlive() while the game runs, and pauses itself without it (a menu, a hitch).
class LayeredAudio
{
public:
	LayeredAudio();
	~LayeredAudio();
	LayeredAudio(const LayeredAudio&) = delete;

	/// 16 bit stereo WAV files of one sample rate, one per layer
	bool load(const Vector<String>& paths);

	/// Play `length` seconds of the files from `from`, starting at `at` on the stream's clock
	void schedule(double at, double from, double length, const Vector<float>& gains);
	void setMaster(float master);
	/// The live gains to go to, one per layer (missing ones stay as they are). They are eased with the time
	/// constant of setGainTime, or taken at once
	void setGains(const Vector<float>& gains, bool atOnce);
	/// Seconds of the easing's time constant
	void setGainTime(float seconds);
	/// Lifts (or cuts) one layer around `frequency` Hz by `gain` dB with quality `q` (a biquad peaking filter).
	/// A gain of 0 takes the filter off
	void setPeak(int layer, float frequency, float q, float gain);
	/// Holds the stream where it is (a pause menu), and lets it go on from there
	void setHeld(bool held);

	void play();
	void stop();
	void keepAlive();

	/// Seconds of the stream which have been heard
	double getPosition();
	/// Loudest sample mixed so far (1 is full scale), and how many were over it
	float getPeak() const { return m_Peak; }
	int getClipped() const { return m_Clipped; }

	/// Ends every stream; call before the audio device is closed
	static void StopAll();

private:
	static constexpr int BUFFERS = 5;
	static constexpr int BUFFER_FRAMES = 441;

	struct Segment
	{
		long long at;
		long long from;
		long long length;
		Vector<float> gains;
	};

	/// A layer's peaking filter: its coefficients and the two samples it remembers of each channel
	struct Peak
	{
		bool on = false;
		double b0 = 1.0, b1 = 0.0, b2 = 0.0, a1 = 0.0, a2 = 0.0;
		double state[2][2] = {};
	};

	void run();
	void fill(ALuint buffer);
	void halt();

	Vector<Ref<AudioResourceFile>> m_Layers;
	int m_Rate = 44100;
	ALuint m_Source = 0;
	ALuint m_Buffers[BUFFERS] = {};

	std::thread m_Thread;
	std::mutex m_Mutex;
	std::atomic<bool> m_Running { false };
	std::atomic<float> m_Peak { 0.0f };
	std::atomic<int> m_Clipped { 0 };
	std::chrono::steady_clock::time_point m_Alive;
	bool m_Paused = false;

	Vector<Segment> m_Segments;
	/// Live gain of each layer, and what it is easing to
	Vector<float> m_Gains;
	Vector<float> m_Targets;
	float m_GainTime = 0.25f;
	/// This buffer's live gains, layer after layer
	Vector<float> m_Ramps;
	Vector<Peak> m_Peaks;
	std::atomic<bool> m_Held { false };
	float m_Master = 1.0f;
	/// Frames mixed, and frames which have left the queue
	long long m_Rendered = 0;
	long long m_Played = 0;
};
