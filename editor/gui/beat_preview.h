#pragma once

#include "common/common.h"

#include "al.h"

/// Playback of one track for the beat editor: from any point, over a loop, with a tick on each note.
/// The ticks are mixed into the samples that are played, so they never drift from the music.
class BeatPreview
{
public:
	struct Tick
	{
		float time; /// Seconds into the track
		float pitch; /// Hz
	};

	/// Peak of the samples and rise of loudness, one value per BlockSeconds
	static constexpr float BlockSeconds = 0.005f;

private:
	Vector<short> m_Samples; // Interleaved
	int m_Channels = 1;
	int m_Rate = 44100;

	Vector<float> m_Peaks;
	Vector<float> m_Onsets;

	ALuint m_Source = 0;
	ALuint m_Buffer = 0;

	float m_SegmentStart = 0.0f;
	float m_SegmentLength = 0.0f;
	bool m_Looping = false;
	bool m_Playing = false;
	float m_Speed = 1.0f;
	/// Position smoothed over the steps in which the sound device reports it
	double m_Position = 0.0;

	void analyse();

public:
	BeatPreview() = default;
	BeatPreview(BeatPreview&) = delete;
	~BeatPreview();

	/// An empty path gives silence of the given length
	bool load(const String& path, float silentSeconds = 120.0f);
	float getDuration() const { return (float)m_Samples.size() / m_Channels / m_Rate; }
	const Vector<float>& getPeaks() const { return m_Peaks; }
	const Vector<float>& getOnsets() const { return m_Onsets; }

	/// Plays from a time. With loopEnd > loopStart it goes round between them, else to the end of the track
	void play(float from, float loopStart, float loopEnd, const Vector<Tick>& ticks, float musicVolume,
	    float tickVolume, float speed);
	void stop();
	/// Call once a frame while playing
	void update(float deltaSeconds);
	bool isPlaying() const { return m_Playing; }
	/// Seconds into the track
	float getPosition() const { return (float)m_Position; }
	float getSegmentLength() const { return m_SegmentLength; }
};
