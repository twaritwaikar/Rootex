#include "sequence_player.h"

#include "common/common.h"

#include <cmath>

/// Times closer than this are the same instant
static const double TIME_EPSILON = 1e-5;
/// Stops a sequence which keeps jumping backwards in zero time
static const int MAX_STEPS_PER_UPDATE = 10000;

void SequencePlayer::open(Ref<const Sequence> sequence, const Map<String, float>& overrides)
{
	m_Sequence = sequence;
	if (!m_Sequence)
	{
		m_Done = true;
		return;
	}

	for (auto&& [name, seconds] : m_Sequence->getMarkers())
	{
		m_Markers[name] = seconds;
	}
	for (auto&& [name, seconds] : overrides)
	{
		m_Markers[name] = seconds;
	}

	auto resolve = [this](const Sequence::TimeValue& time) {
		if (time.marker.empty())
		{
			return (double)time.seconds;
		}
		auto&& found = m_Markers.find(time.marker);
		if (found == m_Markers.end())
		{
			WARN("Unknown marker in sequence: " + time.marker);
			return 0.0;
		}
		return found->second;
	};
	// Rounding makes equal times compare equal, however they were added up
	auto round = [](double seconds) { return std::round(seconds * 1e6) / 1e6; };

	const Vector<Sequence::Clip>& clips = m_Sequence->getClips();
	for (int i = 0; i < (int)clips.size(); i++)
	{
		const double start = std::max(0.0, resolve(clips[i].at) + clips[i].offset);
		m_Timeline.push_back({ i, round(start), round(std::max(0.0, resolve(clips[i].duration))) });
	}
	std::stable_sort(m_Timeline.begin(), m_Timeline.end(), [](const Scheduled& a, const Scheduled& b) { return a.start < b.start; });
}

void SequencePlayer::updateActive()
{
	m_Updated = m_Time;
	const unsigned int jumps = m_Jumps;
	const Vector<Scheduled> active = m_Active;
	for (auto&& scheduled : active)
	{
		if (m_Done || m_Jumps != jumps)
		{
			return;
		}
		const Sequence::Clip& clip = m_Sequence->getClips()[scheduled.clip];
		// Clips which end now get their last update from complete()
		auto&& running = std::find_if(m_Active.begin(), m_Active.end(), [&](const Scheduled& other) { return other.clip == scheduled.clip; });
		if (running == m_Active.end() || running->updated == m_Time)
		{
			continue;
		}
		const float raw = (float)std::max(0.0, (m_Time - scheduled.start) / scheduled.duration);
		if (scheduled.start + scheduled.duration > m_Time + TIME_EPSILON)
		{
			running->updated = m_Time;
			updateClip(scheduled.clip, clip, Sequence::ApplyEase(clip.ease, raw), raw);
		}
	}
}

void SequencePlayer::complete(const Scheduled& scheduled)
{
	const Sequence::Clip& clip = m_Sequence->getClips()[scheduled.clip];
	updateClip(scheduled.clip, clip, 1.0f, 1.0f);
	if (!m_Done)
	{
		finishClip(scheduled.clip, clip);
	}
}

void SequencePlayer::startNext()
{
	const Scheduled scheduled = m_Timeline[m_Next++];
	const Sequence::Clip& clip = m_Sequence->getClips()[scheduled.clip];
	if (!isClipEnabled(clip) || m_Done)
	{
		return;
	}

	// Set before the handlers run, so that they can resume() right away
	if (clip.hold)
	{
		m_Held = true;
	}

	const unsigned int jumps = m_Jumps;
	startClip(scheduled.clip, clip, (float)scheduled.duration);
	if (m_Done)
	{
		return;
	}
	if (scheduled.duration <= 0.0 || m_Jumps != jumps)
	{
		finishClip(scheduled.clip, clip);
	}
	else
	{
		m_Active.push_back(scheduled);
	}
}

void SequencePlayer::finishPlayback()
{
	m_Done = true;
	m_Held = false;
	m_Active.clear();
	// Handlers may still be on the stack while updating
	if (!m_Updating)
	{
		onDone();
	}
}

bool SequencePlayer::update(float deltaSeconds)
{
	if (m_Done || m_Updating || m_Held)
	{
		return !m_Done;
	}

	m_Updating = true;
	// Running clips are updated on every call, even when no time passes
	for (auto&& scheduled : m_Active)
	{
		scheduled.updated = -1.0;
	}
	double remaining = std::max(0.0f, deltaSeconds);
	int steps = 0;
	while (!m_Done && !m_Held)
	{
		if (++steps > MAX_STEPS_PER_UPDATE)
		{
			WARN("Sequence is jumping in a loop");
			break;
		}

		// The running clip which ends first. Ends come before starts at the same instant.
		int ending = -1;
		double endTime = 0.0;
		for (int i = 0; i < (int)m_Active.size(); i++)
		{
			const double end = m_Active[i].start + m_Active[i].duration;
			if (ending < 0 || end < endTime - TIME_EPSILON || (end < endTime + TIME_EPSILON && m_Active[i].clip < m_Active[ending].clip))
			{
				ending = i;
				endTime = end;
			}
		}
		const bool startPending = m_Next < m_Timeline.size();
		const bool isEnd = ending >= 0 && (!startPending || endTime <= m_Timeline[m_Next].start + TIME_EPSILON);
		if (!isEnd && !startPending)
		{
			break;
		}

		const double eventTime = isEnd ? endTime : m_Timeline[m_Next].start;
		if (eventTime > m_Time + remaining + TIME_EPSILON)
		{
			break;
		}
		if (eventTime > m_Time)
		{
			remaining = std::max(0.0, remaining - (eventTime - m_Time));
			m_Time = eventTime;
		}

		if (isEnd)
		{
			const Scheduled scheduled = m_Active[ending];
			m_Active.erase(m_Active.begin() + ending);
			complete(scheduled);
		}
		else if (m_Time > m_Updated + TIME_EPSILON)
		{
			// Bring running clips up to date before a new clip looks at what they changed
			updateActive();
		}
		else
		{
			startNext();
		}
	}

	if (!m_Done && !m_Held)
	{
		m_Time += remaining;
	}
	if (!m_Done)
	{
		updateActive();
	}

	if (!m_Done && !m_Held && m_Next >= m_Timeline.size() && m_Active.empty())
	{
		auto&& end = m_Markers.find("end");
		if (end == m_Markers.end() || m_Time >= end->second - TIME_EPSILON)
		{
			m_Done = true;
		}
	}
	m_Updating = false;

	if (m_Done)
	{
		finishPlayback();
	}
	return !m_Done;
}

void SequencePlayer::stop()
{
	if (!m_Done)
	{
		finishPlayback();
	}
}

void SequencePlayer::jump(float seconds)
{
	if (m_Done)
	{
		return;
	}

	m_Jumps++;
	m_Held = false;
	m_Time = std::max(0.0f, seconds);
	m_Updated = m_Time;
	m_Next = 0;
	while (m_Next < m_Timeline.size() && m_Timeline[m_Next].start < m_Time - TIME_EPSILON)
	{
		m_Next++;
	}

	Vector<Scheduled> active;
	active.swap(m_Active);
	for (auto&& scheduled : active)
	{
		if (!m_Done)
		{
			complete(scheduled);
		}
	}
}

void SequencePlayer::jump(const String& marker)
{
	auto&& found = m_Markers.find(marker);
	if (found == m_Markers.end())
	{
		WARN("Cannot jump to unknown marker: " + marker);
		return;
	}
	jump((float)found->second);
}
