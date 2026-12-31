#pragma once

#include "common/common.h"
#include "beat_patterns.h"
#include "beat_preview.h"

#include "vendor/ImGUI/imgui.h"

/// Editor for the stealth game's beat patterns (battle/patterns.lua) over the music they are played to:
/// notes are placed on the beat grid, heard as ticks and played along to.
class BeatEditorDock
{
public:
	struct BeatEditorDockSettings
	{
		bool m_IsActive = false;
	};

private:
	/// A note of the open pattern: a key of the wind-up, or one of the connects or parries
	struct Selection
	{
		bool isConnect = false;
		int index = -1;
	};

	/// A note as it is played along to
	struct Target
	{
		float time; /// Seconds into the track
		float beat;
		int lane;
		int grade = 0; /// 0 not judged, 1 missed, 2 good, 3 perfect
		float off = 0.0f; /// Milliseconds late of the last judged press
	};

	struct Snapshot
	{
		int entry;
		BeatPatterns::Entry value;
	};

	BeatEditorDockSettings m_BeatEditorDockSettings;

	BeatPatterns::Game m_Game;
	BeatPatterns::Sheet m_Sheet;
	bool m_IsLoaded = false;
	bool m_IsBroken = false;
	std::filesystem::file_time_type m_FileTime;
	String m_Message;
	bool m_MessageIsError = false;

	int m_Entry = 0;
	Vector<String> m_Tracks; /// An empty one is silence
	String m_Track;
	const BeatPatterns::BeatMap* m_Map = nullptr;
	BeatPatterns::BeatMap m_PlainMap;
	BeatPreview m_Preview;

	/// The fight whose key limit the pattern is heard and played with: chapter 0 is as written
	int m_Chapter = 0;
	bool m_BossFight = false;

	int m_Section = 0; /// Which of the track's sections plays, from 1; 0 the whole track
	int m_StartBeat = 16; /// The first beat of the track on which the pattern's beat 0 may fall
	/// Shows a move where a fight would start it, which may be a little after m_StartBeat
	bool m_AsGame = true;
	/// Where a fight would put the notes, on the drums; empty when not shown so
	Vector<BeatPatterns::Played> m_GameNotes;
	float m_Playhead = 0.0f;
	float m_Zoom = 110.0f; /// Pixels per second
	float m_Scroll = 0.0f; /// Seconds at the left edge
	bool m_FollowPlayhead = true;
	bool m_SnapHalf = false;

	bool m_Loop = true;
	bool m_NoteTicks = true;
	bool m_BeatTicks = false;
	float m_MusicVolume = 0.7f;
	float m_TickVolume = 0.6f;
	float m_Speed = 1.0f;
	float m_LatencyMs = 0.0f;

	Selection m_Selected;
	bool m_IsDragging = false;
	bool m_DragMoved = false;
	bool m_IsScrubbing = false;

	Vector<Snapshot> m_Undo;
	Vector<Snapshot> m_Redo;

	bool m_IsPlayingAlong = false;
	Vector<Target> m_Targets;
	Vector<Target> m_LastRound;
	float m_LastPosition = 0.0f;
	int m_StrayPresses = 0;

	void load();
	void reload(bool keepHistory = false);
	void save();
	void findTracks();
	void selectEntry(int index);
	void selectTrack(const String& track);
	String defaultTrack() const;

	BeatPatterns::Entry& entry() { return m_Sheet.entries[m_Entry]; }
	const BeatPatterns::Info& info() { return m_Game.info[entry().id]; }
	/// The pattern being edited: the entry's own for this track, else its base
	BeatPatterns::Pattern& pattern();
	int keyLimit() const;

	/// The track's beats, going on round its loop
	float timeOfBeat(float beat) const;
	float beatOfTime(float time) const;
	/// Track beats to a beat of the pattern
	int stride() const;
	int firstBeat() const { return m_StartBeat; }
	float patternTime(float beat) const { return timeOfBeat(firstBeat() + beat * stride()); }
	float patternBeat(float time) const { return (beatOfTime(time) - firstBeat()) / stride(); }
	float lastBeat();
	float loopStart();
	float loopEnd();
	/// The chosen section's (start, end); (0, 0) for the whole track
	std::pair<float, float> section() const;
	/// Takes a section, and moves the pattern to its start
	void selectSection(int index);
	Vector<Target> makeTargets();

	/// Works out m_GameNotes anew, and plays on with them if they changed
	void place();
	void pushUndo();
	void undo(Vector<Snapshot>& from, Vector<Snapshot>& to);
	void changed();
	void addNote(int lane, float beat);
	void moveSelected(int lane, float beat);
	void deleteNote(Selection note);

	void play(float from);
	void playAlong();
	void stop();
	/// Plays on from where it is, after the ticks changed
	void refresh();
	void judge(int lane);
	void fightInGame();

	void drawToolbar();
	void drawTransport();
	void drawTimeline();
	void drawProblems();
	void drawPlayAlong();
	void handleKeys();

public:
	BeatEditorDock();
	BeatEditorDock(BeatEditorDock&) = delete;
	~BeatEditorDock() = default;

	void draw(float deltaMilliseconds);

	BeatEditorDockSettings& getSettings() { return m_BeatEditorDockSettings; }
};
