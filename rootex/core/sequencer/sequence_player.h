#pragma once

#include "sequence.h"

/// Clock of one running sequence. Clips are started, updated and finished through the virtual functions,
/// which may call stop(), resume() and jump() on the player.
class SequencePlayer
{
	struct Scheduled
	{
		int clip;
		double start;
		double duration;
		/// Time of the last update in the current update() call
		double updated = -1.0;
	};

	Ref<const Sequence> m_Sequence;
	Map<String, double> m_Markers;
	/// All clips sorted by start time, then file order
	Vector<Scheduled> m_Timeline;
	/// Running clips in the order in which they started
	Vector<Scheduled> m_Active;
	/// Index in m_Timeline of the next clip to start
	size_t m_Next = 0;
	double m_Time = 0.0;
	/// Time at which the running clips were last updated
	double m_Updated = 0.0;
	/// Incremented by jump()
	unsigned int m_Jumps = 0;
	bool m_Held = false;
	bool m_Done = false;
	bool m_Updating = false;

	void updateActive();
	void complete(const Scheduled& clip);
	void startNext();
	void finishPlayback();

protected:
	/// Returns false to skip the clip
	virtual bool isClipEnabled(const Sequence::Clip& clip) = 0;
	virtual void startClip(int index, const Sequence::Clip& clip, float duration) = 0;
	virtual void updateClip(int index, const Sequence::Clip& clip, float t, float raw) = 0;
	virtual void finishClip(int index, const Sequence::Clip& clip) = 0;
	/// No more functions will be called after this
	virtual void onDone() { }

public:
	SequencePlayer() = default;
	SequencePlayer(const SequencePlayer&) = delete;
	virtual ~SequencePlayer() = default;

	/// Resolves all times. Marker overrides replace the defaults of the same name.
	/// Without a sequence the player is done at once.
	void open(Ref<const Sequence> sequence, const Map<String, float>& overrides);

	/// Returns false once finished
	bool update(float deltaSeconds);
	void stop();
	void resume() { m_Held = false; }
	/// Running clips are finished and clips starting before the new time are not run
	void jump(float seconds);
	void jump(const String& marker);

	bool isHeld() const { return m_Held; }
	bool isDone() const { return m_Done; }
	float getTime() const { return (float)m_Time; }
	const Sequence* getSequence() const { return m_Sequence.get(); }
};
