#include "beat_editor_dock.h"

#include <cmath>
#include <cstdio>

#include "os/os.h"
#include "Tracy/Tracy.hpp"

using namespace BeatPatterns;

#define MUSIC_DIRECTORY "game/assets/music"
#define COMMITTED_DIRECTORY "game/stealth/audio"
#define SCENE_DIRECTORY "game/stealth/scenes/"
#define FIGHT_SCRIPT "editor/preview/pattern_fight.lua"

/// Lanes of the timeline, top to bottom; the last is the left mouse button
static const int s_ParryLane = 4;
static const char* s_LaneKeys[] = { "up", "left", "down", "right" };
static const char* s_LaneNames[] = { "W", "A", "S", "D" };
static const ImU32 s_LaneColors[] = { IM_COL32(230, 200, 90, 255), IM_COL32(90, 170, 235, 255),
	IM_COL32(235, 110, 90, 255), IM_COL32(140, 210, 110, 255), IM_COL32(215, 215, 225, 255) };
static const char* s_Grades[] = { "-", "miss", "good", "PERFECT" };
static const ImU32 s_GradeColors[]
    = { IM_COL32(150, 150, 150, 255), IM_COL32(235, 90, 80, 255), IM_COL32(230, 200, 90, 255), IM_COL32(110, 230, 140, 255) };

static const float s_LabelWidth = 90.0f;
static const float s_RulerHeight = 34.0f;
static const float s_WaveHeight = 90.0f;
static const float s_HitHeight = 16.0f;
static const float s_LaneHeight = 30.0f;
static const float s_NoteRadius = 11.0f;

static int LaneOfKey(const String& key)
{
	for (int i = 0; i < 4; i++)
	{
		if (key == s_LaneKeys[i])
		{
			return i;
		}
	}
	return 0;
}

static float TickPitch(int lane)
{
	static const float pitches[] = { 1760.0f, 660.0f, 880.0f, 1175.0f, 2600.0f };
	return pitches[lane];
}

BeatEditorDock::BeatEditorDock()
{
	// Lets test runs open the editor without any input
	if (std::getenv("RTX_BEAT_EDITOR"))
	{
		m_BeatEditorDockSettings.m_IsActive = true;
	}
}

void BeatEditorDock::load()
{
	m_IsLoaded = true;
	findTracks();
	reload();
	if (m_IsBroken)
	{
		return;
	}

	// Writes every entry afresh to a copy, which a test compares with the original
	if (const char* copy = std::getenv("RTX_BEAT_ROUNDTRIP"))
	{
		std::filesystem::copy_file(PatternsPath, copy, std::filesystem::copy_options::overwrite_existing);
		Sheet sheet = m_Sheet;
		for (Entry& each : sheet.entries)
		{
			each.dirty = true;
		}
		String error;
		if (!BeatPatterns::Save(sheet, copy, error))
		{
			WARN("Beat editor round trip: " + error);
		}
	}

	int first = 0;
	if (const char* wanted = std::getenv("RTX_BEAT_EDITOR"))
	{
		for (int i = 0; i < (int)m_Sheet.entries.size(); i++)
		{
			if (m_Sheet.entries[i].id == wanted)
			{
				first = i;
			}
		}
	}
	selectEntry(first);
}

void BeatEditorDock::reload(bool keepHistory)
{
	const String selected = m_Sheet.entries.empty() ? "" : entry().id;
	String error;
	Sheet sheet;
	if (!LoadGame(m_Game, error) || !BeatPatterns::Load(sheet, PatternsPath, error))
	{
		m_Message = error;
		m_MessageIsError = true;
		m_IsBroken = m_Sheet.entries.empty();
		return;
	}
	stop();
	m_Sheet = sheet;
	m_IsBroken = false;
	m_Message = "";
	std::error_code code;
	m_FileTime = std::filesystem::last_write_time(PatternsPath, code);
	m_Entry = 0;
	for (int i = 0; i < (int)m_Sheet.entries.size(); i++)
	{
		if (m_Sheet.entries[i].id == selected)
		{
			m_Entry = i;
		}
	}
	m_Selected = Selection();
	if (!keepHistory)
	{
		m_Undo.clear();
		m_Redo.clear();
	}
	if (!m_Track.empty())
	{
		auto it = m_Game.maps.find(m_Track);
		m_Map = it != m_Game.maps.end() ? &it->second : &m_PlainMap;
	}
}

void BeatEditorDock::save()
{
	for (Entry& each : m_Sheet.entries)
	{
		if (!each.dirty)
		{
			continue;
		}
		Vector<const Pattern*> patterns = { &each.base };
		for (auto& [track, own] : each.tracks)
		{
			patterns.push_back(&own);
		}
		for (const Pattern* one : patterns)
		{
			for (const Problem& problem : Validate(m_Sheet, each, *one, m_Game.info[each.id]))
			{
				if (problem.isError)
				{
					m_Message = "Not saved. " + each.id + ": " + problem.text;
					m_MessageIsError = true;
					return;
				}
			}
		}
	}
	String error;
	if (!BeatPatterns::Save(m_Sheet, PatternsPath, error))
	{
		m_Message = error;
		m_MessageIsError = true;
		return;
	}
	for (Vector<Snapshot>* history : { &m_Undo, &m_Redo })
	{
		for (Snapshot& snapshot : *history)
		{
			snapshot.value.dirty = true;
		}
	}
	std::error_code code;
	m_FileTime = std::filesystem::last_write_time(PatternsPath, code);
	m_Message = "Saved. The game reads it at the start of each fight: no restart needed.";
	m_MessageIsError = false;
}

void BeatEditorDock::findTracks()
{
	m_Tracks.clear();
	auto add = [&](const String& directory, const String& prefix) {
		if (!OS::IsExists(directory))
		{
			return;
		}
		Vector<String> found;
		for (auto& file : OS::GetFilesInDirectory(directory))
		{
			const String name = file.filename().generic_string();
			if (file.extension() == ".wav" && name.rfind(prefix, 0) == 0)
			{
				found.push_back(directory + "/" + name);
			}
		}
		std::sort(found.begin(), found.end());
		m_Tracks.insert(m_Tracks.end(), found.begin(), found.end());
	};
	add(MUSIC_DIRECTORY, "");
	add(COMMITTED_DIRECTORY, "music_");
	m_Tracks.push_back("");

	m_PlainMap = BeatMap();
	m_PlainMap.beats = { 0.0f, 0.5f, 1.0f, 1.5f };
}

String BeatEditorDock::defaultTrack() const
{
	const Info& about = m_Game.info.at(m_Sheet.entries[m_Entry].id);
	const bool fourth = !about.chapters.empty() && about.chapters.front() == 4;
	const String wanted = !about.boss ? "battle" : fourth ? "boss_final"
	                                                      : "boss";
	for (const String& name : { wanted, String("battle") })
	{
		const String path = MUSIC_DIRECTORY "/" + name + ".wav";
		if (std::find(m_Tracks.begin(), m_Tracks.end(), path) != m_Tracks.end())
		{
			return path;
		}
	}
	const String committed = COMMITTED_DIRECTORY "/music_victory.wav";
	return std::find(m_Tracks.begin(), m_Tracks.end(), committed) != m_Tracks.end() ? committed : "";
}

void BeatEditorDock::selectEntry(int index)
{
	stop();
	m_Entry = index;
	m_Selected = Selection();
	m_Chapter = 0;
	m_BossFight = false;
	const String track = defaultTrack();
	if (!m_Map || track != m_Track)
	{
		selectTrack(track);
	}
}

void BeatEditorDock::selectTrack(const String& track)
{
	stop();
	m_GameNotes.clear();
	m_Track = track;
	if (!m_Preview.load(track))
	{
		m_Message = "Could not read " + track;
		m_MessageIsError = true;
	}
	auto it = m_Game.maps.find(track);
	m_Map = it != m_Game.maps.end() ? &it->second : &m_PlainMap;
	// a bar's first beat, a little way in
	m_StartBeat = 16 + m_Map->downbeat - 1;
	while (m_StartBeat > 3 && patternTime(12.0f) > m_Preview.getDuration())
	{
		m_StartBeat -= 4;
	}
	// as a fight would play it: a section, unless it is a boss's
	selectSection(!m_Map->sections.empty() && !m_Game.info.at(entry().id).boss ? 1 : 0);
}

std::pair<float, float> BeatEditorDock::section() const
{
	if (!m_Map || m_Section < 1 || m_Section > (int)m_Map->sections.size())
	{
		return { 0.0f, 0.0f };
	}
	return m_Map->sections[m_Section - 1];
}

void BeatEditorDock::selectSection(int index)
{
	stop();
	m_Section = index;
	m_GameNotes.clear();
	const auto [start, end] = section();
	if (end > start)
	{
		m_StartBeat = (int)std::ceil(beatOfTime(start));
	}
	m_Playhead = loopStart();
	m_Scroll = std::max(0.0f, m_Playhead - 0.3f);
}

float BeatEditorDock::loopStart()
{
	const float start = std::max(0.0f, timeOfBeat((float)m_StartBeat - 2 * stride()));
	return std::max(section().first, start);
}

Pattern& BeatEditorDock::pattern()
{
	auto it = entry().tracks.find(m_Track);
	return it != entry().tracks.end() ? it->second : entry().base;
}

int BeatEditorDock::keyLimit() const
{
	if (m_Chapter < 1 || m_Chapter > (int)m_Sheet.limits.size())
	{
		return (int)m_Sheet.keys.size();
	}
	return m_BossFight ? m_Sheet.limits[m_Chapter - 1].boss : m_Sheet.limits[m_Chapter - 1].regular;
}

float BeatEditorDock::timeOfBeat(float beat) const
{
	const Vector<float>& beats = m_Map->beats;
	const int count = (int)beats.size();
	const int round = (int)std::floor(beat / count);
	const float inside = beat - round * count;
	const int i = std::min((int)inside, count - 1);
	const float from = beats[i];
	const float to = i + 1 < count ? beats[i + 1] : m_Map->duration + beats[0];
	return round * m_Map->duration + from + (to - from) * (inside - i);
}

float BeatEditorDock::beatOfTime(float time) const
{
	const Vector<float>& beats = m_Map->beats;
	const int count = (int)beats.size();
	int round = (int)std::floor(time / m_Map->duration);
	float inside = time - round * m_Map->duration;
	if (inside < beats[0])
	{
		round--;
		inside += m_Map->duration;
	}
	const int i = (int)(std::upper_bound(beats.begin(), beats.end(), inside) - beats.begin()) - 1;
	const float from = beats[i];
	const float to = i + 1 < count ? beats[i + 1] : m_Map->duration + beats[0];
	return round * count + i + (inside - from) / (to - from);
}

int BeatEditorDock::stride() const
{
	return timeOfBeat(m_StartBeat + 1.0f) - timeOfBeat((float)m_StartBeat) < m_Game.fastest ? 2 : 1;
}

float BeatEditorDock::lastBeat()
{
	float last = 0.0f;
	for (const Note& note : pattern().notes)
	{
		last = std::max(last, note.beat);
	}
	for (float beat : pattern().connect)
	{
		last = std::max(last, beat);
	}
	return last;
}

float BeatEditorDock::loopEnd()
{
	float end = patternTime(lastBeat() + 2.0f);
	end = m_GameNotes.empty() ? end : std::max(end, m_GameNotes.back().time + 0.8f);
	return section().second > section().first ? std::min(end, section().second) : end;
}

Vector<BeatEditorDock::Target> BeatEditorDock::makeTargets()
{
	Vector<Target> targets;
	// as a fight would: on the drums, with the drums' keys
	for (const Played& note : m_GameNotes)
	{
		const int lane = note.key == "parry" ? s_ParryLane : LaneOfKey(note.key);
		targets.push_back({ note.time, patternBeat(note.time), lane });
	}
	if (!m_GameNotes.empty())
	{
		return targets;
	}
	for (const Note& note : pattern().notes)
	{
		const int lane = LaneOfKey(Allowed(m_Sheet, note.key, keyLimit()));
		targets.push_back({ patternTime(note.beat), note.beat, lane });
	}
	for (float beat : pattern().connect)
	{
		targets.push_back({ patternTime(beat), beat, s_ParryLane });
	}
	std::sort(targets.begin(), targets.end(), [](const Target& a, const Target& b) { return a.time < b.time; });
	return targets;
}

void BeatEditorDock::place()
{
	// held still while a note is dragged, or the notes would move from under the mouse
	if (m_IsDragging)
	{
		return;
	}
	Vector<Played> played;
	if (m_AsGame)
	{
		played = GameNotes(m_Sheet, pattern(), entry().isMove, m_Track, m_StartBeat, info().lead, keyLimit(), section().first, section().second);
	}
	const bool same = std::equal(played.begin(), played.end(), m_GameNotes.begin(), m_GameNotes.end(),
	    [](const Played& a, const Played& b) { return a.time == b.time && a.key == b.key; });
	if (same)
	{
		return;
	}
	m_GameNotes = played;
	if (m_IsPlayingAlong)
	{
		m_Targets = makeTargets();
	}
	refresh();
}

void BeatEditorDock::pushUndo()
{
	m_Undo.push_back({ m_Entry, entry() });
	if (m_Undo.size() > 200)
	{
		m_Undo.erase(m_Undo.begin());
	}
	m_Redo.clear();
}

void BeatEditorDock::undo(Vector<Snapshot>& from, Vector<Snapshot>& to)
{
	if (from.empty())
	{
		return;
	}
	const Snapshot snapshot = from.back();
	from.pop_back();
	if (snapshot.entry != m_Entry)
	{
		selectEntry(snapshot.entry);
	}
	to.push_back({ m_Entry, entry() });
	entry() = snapshot.value;
	m_Selected = Selection();
	refresh();
}

void BeatEditorDock::changed()
{
	entry().dirty = true;
	m_Message = "";
	refresh();
}

/// Puts a note in order of its beat and tells where it went
static int Insert(Vector<Note>& notes, const Note& note)
{
	auto it = std::upper_bound(notes.begin(), notes.end(), note, [](const Note& a, const Note& b) { return a.beat < b.beat; });
	return (int)(notes.insert(it, note) - notes.begin());
}

static int Insert(Vector<float>& beats, float beat)
{
	auto it = std::upper_bound(beats.begin(), beats.end(), beat);
	return (int)(beats.insert(it, beat) - beats.begin());
}

/// The note or connect on a beat, -1 when there is none
static int Find(const Pattern& pattern, bool isConnect, float beat)
{
	const int count = (int)(isConnect ? pattern.connect.size() : pattern.notes.size());
	for (int i = 0; i < count; i++)
	{
		if (std::abs((isConnect ? pattern.connect[i] : pattern.notes[i].beat) - beat) < 0.01f)
		{
			return i;
		}
	}
	return -1;
}

void BeatEditorDock::addNote(int lane, float beat)
{
	const bool isConnect = lane == s_ParryLane;
	if (!isConnect && !entry().isMove)
	{
		return;
	}
	const int there = Find(pattern(), isConnect, beat);
	if (there >= 0)
	{
		m_Selected = { isConnect, there };
		if (!isConnect && pattern().notes[there].key != s_LaneKeys[lane])
		{
			pushUndo();
			pattern().notes[there].key = s_LaneKeys[lane];
			changed();
		}
		return;
	}
	pushUndo();
	const int index = isConnect ? Insert(pattern().connect, beat) : Insert(pattern().notes, { beat, s_LaneKeys[lane] });
	m_Selected = { isConnect, index };
	changed();
}

void BeatEditorDock::moveSelected(int lane, float beat)
{
	// a key and a connect are different things: neither turns into the other
	if (m_Selected.index < 0 || (!m_Selected.isConnect && lane == s_ParryLane))
	{
		return;
	}
	const int there = Find(pattern(), m_Selected.isConnect, beat);
	if (there >= 0 && there != m_Selected.index)
	{
		return;
	}
	const bool sameBeat = there == m_Selected.index;
	if (sameBeat && (m_Selected.isConnect || pattern().notes[m_Selected.index].key == s_LaneKeys[lane]))
	{
		return;
	}
	if (!m_DragMoved)
	{
		pushUndo();
		m_DragMoved = true;
	}
	if (m_Selected.isConnect)
	{
		pattern().connect.erase(pattern().connect.begin() + m_Selected.index);
		m_Selected.index = Insert(pattern().connect, beat);
	}
	else
	{
		pattern().notes.erase(pattern().notes.begin() + m_Selected.index);
		m_Selected.index = Insert(pattern().notes, { beat, s_LaneKeys[lane] });
	}
	changed();
}

void BeatEditorDock::deleteNote(Selection note)
{
	const int count = (int)(note.isConnect ? pattern().connect.size() : pattern().notes.size());
	if (note.index < 0 || note.index >= count)
	{
		return;
	}
	pushUndo();
	if (note.isConnect)
	{
		pattern().connect.erase(pattern().connect.begin() + note.index);
	}
	else
	{
		pattern().notes.erase(pattern().notes.begin() + note.index);
	}
	m_Selected = Selection();
	changed();
}

void BeatEditorDock::play(float from)
{
	Vector<BeatPreview::Tick> ticks;
	if (m_BeatTicks || m_Track.empty())
	{
		for (int beat = (int)std::ceil(beatOfTime(0.0f)); timeOfBeat((float)beat) < m_Preview.getDuration(); beat++)
		{
			const bool downbeat = ((beat - (m_Map->downbeat - 1)) % 4 + 4) % 4 == 0;
			ticks.push_back({ timeOfBeat((float)beat), downbeat ? 440.0f : 330.0f });
		}
	}
	if (m_NoteTicks)
	{
		for (const Target& target : makeTargets())
		{
			ticks.push_back({ target.time, TickPitch(target.lane) });
		}
	}
	if (m_Loop || m_IsPlayingAlong)
	{
		const float start = loopStart(), end = std::min(loopEnd(), m_Preview.getDuration());
		m_Preview.play(from < start || from >= end ? start : from, start, end, ticks, m_MusicVolume, m_TickVolume, m_Speed);
	}
	else
	{
		m_Preview.play(from >= m_Preview.getDuration() - 0.05f ? 0.0f : from, 0.0f, 0.0f, ticks, m_MusicVolume,
		    m_TickVolume, m_Speed);
	}
}

void BeatEditorDock::playAlong()
{
	stop();
	m_IsPlayingAlong = true;
	m_Targets = makeTargets();
	m_LastRound.clear();
	m_StrayPresses = 0;
	play(loopStart());
	m_LastPosition = m_Preview.getPosition();
	ImGui::SetWindowFocus();
}

void BeatEditorDock::stop()
{
	if (m_Preview.isPlaying())
	{
		m_Playhead = m_Preview.getPosition();
		m_Preview.stop();
	}
	m_IsPlayingAlong = false;
}

void BeatEditorDock::refresh()
{
	if (m_Preview.isPlaying())
	{
		play(m_Preview.getPosition());
	}
}

void BeatEditorDock::judge(int lane)
{
	// the press came some time since the last frame, and after the sound which it answers
	const float time = m_Preview.getPosition() - (m_LatencyMs / 1000.0f + ImGui::GetIO().DeltaTime * 0.5f) * m_Speed;
	const bool defending = !entry().isMove;
	Target* aimed = nullptr;
	for (Target& target : m_Targets)
	{
		const float off = std::abs(time - target.time) / m_Speed;
		if (!target.grade && off <= m_Game.reach && (!aimed || off < std::abs(time - aimed->time) / m_Speed))
		{
			aimed = &target;
		}
	}
	if (!aimed || (defending && lane != s_ParryLane))
	{
		m_StrayPresses++;
		return;
	}
	const float off = (time - aimed->time) / m_Speed;
	aimed->off = off * 1000.0f;
	if (defending)
	{
		auto inside = [&](const Window& window) { return off >= -window.early && off <= window.late; };
		aimed->grade = inside(m_Game.parry) ? 3 : inside(m_Game.dodge) ? 2
		                                                               : 1;
	}
	else if (aimed->lane != lane || std::abs(off) > m_Game.good)
	{
		aimed->grade = 1;
	}
	else
	{
		aimed->grade = std::abs(off) <= m_Game.perfect ? 3 : 2;
	}
}

void BeatEditorDock::fightInGame()
{
	save();
	if (m_MessageIsError)
	{
		return;
	}
	const Info& about = info();
	const int chapter = m_Chapter ? m_Chapter : about.chapters.empty() ? 1
	                                                                   : about.chapters.front();
	static const char* scenes[] = { "raid", "study", "ch3_weak_island", "ch4_diamond" };
	const String scene = SCENE_DIRECTORY + String(scenes[std::max(1, std::min(chapter, 4)) - 1]) + ".scene.json";

	String game = "build/game/Release/Game.exe";
	if (!OS::IsExists(game))
	{
		game = "build/game/Debug/Game.exe";
	}
	if (!OS::IsExists(game))
	{
		m_Message = "Build the game first: tools\\testing\\build.ps1 -Target Game";
		m_MessageIsError = true;
		return;
	}
	const bool boss = m_Chapter ? m_BossFight || about.boss : about.boss;
	SetEnvironmentVariableA("RTX_TEST_SCRIPT", FIGHT_SCRIPT);
	SetEnvironmentVariableA("RTX_NO_SAVE", "1");
	SetEnvironmentVariableA("RTX_FIGHT_ATTACK", entry().isMove ? nullptr : entry().id.c_str());
	SetEnvironmentVariableA("RTX_FIGHT_ENEMY", entry().isMove ? nullptr : about.enemy.c_str());
	SetEnvironmentVariableA("RTX_FIGHT_BOSS", boss ? "1" : nullptr);
	SetEnvironmentVariableA("RTX_FIGHT_CHAPTER", std::to_string(chapter).c_str());

	String command = "\"" + OS::GetAbsolutePath(game).string() + "\" " + scene;
	STARTUPINFOA startup = {};
	startup.cb = sizeof(startup);
	PROCESS_INFORMATION process = {};
	const String directory = OS::GetAbsolutePath(".").string();
	const bool started = CreateProcessA(nullptr, command.data(), nullptr, nullptr, FALSE, 0, nullptr, directory.c_str(),
	    &startup, &process);
	for (const char* name : { "RTX_TEST_SCRIPT", "RTX_NO_SAVE", "RTX_FIGHT_ATTACK", "RTX_FIGHT_ENEMY", "RTX_FIGHT_BOSS",
	         "RTX_FIGHT_CHAPTER" })
	{
		SetEnvironmentVariableA(name, nullptr);
	}
	if (!started)
	{
		m_Message = "Could not start " + game;
		m_MessageIsError = true;
		return;
	}
	CloseHandle(process.hThread);
	CloseHandle(process.hProcess);
	m_Message = entry().isMove
	    ? "The game is starting in a fight: pick " + about.name + " from the menu."
	    : "The game is starting in a fight with " + about.enemyName + ", who only uses " + about.name + ".";
}

void BeatEditorDock::drawToolbar()
{
	const Info& about = info();
	auto label = [&](const Entry& each) {
		const Info& of = m_Game.info[each.id];
		return (each.isMove ? "Your move: " + of.name : of.enemyName + ": " + of.name) + (each.dirty ? " *" : "");
	};
	ImGui::SetNextItemWidth(330.0f);
	if (ImGui::BeginCombo("Pattern", label(entry()).c_str(), ImGuiComboFlags_HeightLarge))
	{
		for (int i = 0; i < (int)m_Sheet.entries.size(); i++)
		{
			const Entry& each = m_Sheet.entries[i];
			if (ImGui::Selectable((label(each) + "##" + each.id).c_str(), i == m_Entry))
			{
				selectEntry(i);
			}
		}
		ImGui::EndCombo();
	}
	ImGui::SameLine();
	ImGui::SetNextItemWidth(300.0f);
	auto trackName = [](const String& path) {
		return path.empty() ? String("No music: a click on each beat") : path.substr(path.find_last_of('/') + 1);
	};
	if (ImGui::BeginCombo("Music", trackName(m_Track).c_str(), ImGuiComboFlags_HeightLarge))
	{
		for (const String& track : m_Tracks)
		{
			if (ImGui::Selectable(trackName(track).c_str(), track == m_Track))
			{
				selectTrack(track);
			}
		}
		ImGui::EndCombo();
	}

	if (ImGui::Button("Save (Ctrl+S)"))
	{
		save();
	}
	ImGui::SameLine();
	if (ImGui::Button("Undo"))
	{
		undo(m_Undo, m_Redo);
	}
	ImGui::SameLine();
	if (ImGui::Button("Redo"))
	{
		undo(m_Redo, m_Undo);
	}
	ImGui::SameLine();
	if (ImGui::Button("Discard changes"))
	{
		reload();
	}
	ImGui::SameLine();
	if (ImGui::Button("Save and fight in game"))
	{
		fightInGame();
	}

	ImGui::SameLine();
	ImGui::SetNextItemWidth(220.0f);
	auto fightName = [](int chapter, bool boss) {
		return chapter ? "Chapter " + std::to_string(chapter) + (boss ? " boss" : " regular") : String("All keys, as written");
	};
	if (ImGui::BeginCombo("Heard as", fightName(m_Chapter, m_BossFight).c_str()))
	{
		if (ImGui::Selectable(fightName(0, false).c_str(), m_Chapter == 0))
		{
			m_Chapter = 0;
			refresh();
		}
		for (int chapter : about.chapters)
		{
			for (bool boss : { false, true })
			{
				if (!entry().isMove && boss != about.boss)
				{
					continue;
				}
				if (ImGui::Selectable(fightName(chapter, boss).c_str(), chapter == m_Chapter && boss == m_BossFight))
				{
					m_Chapter = chapter;
					m_BossFight = boss;
					refresh();
				}
			}
		}
		ImGui::EndCombo();
	}

	bool own = entry().tracks.count(m_Track) > 0;
	if (!m_Track.empty() && ImGui::Checkbox("This music has its own version of the pattern", &own))
	{
		pushUndo();
		if (own)
		{
			entry().tracks[m_Track] = entry().base;
		}
		else
		{
			entry().tracks.erase(m_Track);
		}
		m_Selected = Selection();
		changed();
	}
}

void BeatEditorDock::drawTransport()
{
	if (ImGui::Button(m_Preview.isPlaying() && !m_IsPlayingAlong ? "Stop (Space)##play" : "Play (Space)##play"))
	{
		if (m_Preview.isPlaying())
		{
			stop();
		}
		else
		{
			play(m_Playhead);
		}
	}
	ImGui::SameLine();
	if (ImGui::Button(m_IsPlayingAlong ? "Stop playing (Esc)##along" : "Play it##along"))
	{
		if (m_IsPlayingAlong)
		{
			stop();
		}
		else
		{
			playAlong();
		}
	}
	bool again = false;
	ImGui::SameLine();
	again |= ImGui::Checkbox("Loop pattern", &m_Loop);
	ImGui::SameLine();
	again |= ImGui::Checkbox("Tick on notes", &m_NoteTicks);
	ImGui::SameLine();
	again |= ImGui::Checkbox("Tick on beats", &m_BeatTicks);
	ImGui::SameLine();
	ImGui::Checkbox("Follow", &m_FollowPlayhead);
	ImGui::SameLine();
	ImGui::Checkbox("Snap to half beats", &m_SnapHalf);

	ImGui::PushItemWidth(150.0f);
	ImGui::SliderFloat("Music volume", &m_MusicVolume, 0.0f, 1.0f, "%.2f");
	again |= ImGui::IsItemDeactivatedAfterEdit();
	ImGui::SameLine();
	ImGui::SliderFloat("Tick volume", &m_TickVolume, 0.0f, 1.0f, "%.2f");
	again |= ImGui::IsItemDeactivatedAfterEdit();
	ImGui::SameLine();
	ImGui::SliderFloat("Speed", &m_Speed, 0.5f, 1.0f, "%.2fx");
	again |= ImGui::IsItemDeactivatedAfterEdit();
	ImGui::SameLine();
	ImGui::SliderFloat("Your latency (ms)", &m_LatencyMs, -100.0f, 250.0f, "%.0f");

	if (!m_Map->sections.empty())
	{
		const String shown = m_Section ? "Section " + std::to_string(m_Section) : String("Whole track");
		if (ImGui::BeginCombo("Plays", shown.c_str()))
		{
			for (int i = 0; i <= (int)m_Map->sections.size(); i++)
			{
				const String name = i ? "Section " + std::to_string(i) + " (" + std::to_string((int)m_Map->sections[i - 1].first) + " s to "
				        + std::to_string((int)m_Map->sections[i - 1].second) + " s)"
				                      : String("Whole track (bosses)");
				if (ImGui::Selectable(name.c_str(), i == m_Section))
				{
					selectSection(i);
					again = true;
				}
			}
			ImGui::EndCombo();
		}
	}

	const int previous = m_StartBeat;
	ImGui::InputInt("First beat the pattern may start on", &m_StartBeat, 1, 4);
	ImGui::PopItemWidth();
	m_StartBeat = std::max(0, std::min(m_StartBeat, (int)beatOfTime(std::max(0.0f, m_Preview.getDuration() - 1.0f))));
	if (previous != m_StartBeat)
	{
		again = true;
		m_Scroll = std::max(0.0f, loopStart() - 0.3f);
		m_Playhead = loopStart();
		if (m_IsPlayingAlong)
		{
			m_Targets = makeTargets();
		}
	}
	ImGui::Checkbox("Play as a fight would", &m_AsGame);
	if (!m_GameNotes.empty())
	{
		ImGui::SameLine();
		ImGui::Text("(on the drums, the rings: %.2f s to %.2f s)", m_GameNotes.front().time, m_GameNotes.back().time);
	}
	ImGui::Text("%.2f s  |  %.0f BPM%s%s", patternTime(0.0f), 60.0f / (timeOfBeat(m_StartBeat + 1.0f) - timeOfBeat((float)m_StartBeat)),
	    stride() == 2 ? ", fast: every pattern beat is two of the music's" : "",
	    m_Map == &m_PlainMap ? "  |  no beat map: a plain 120 BPM grid" : "");
	if (again)
	{
		refresh();
	}
}

void BeatEditorDock::drawTimeline()
{
	const bool isMove = entry().isMove;
	const int lanes = isMove ? 5 : 1;
	const float height = s_RulerHeight + s_WaveHeight + s_HitHeight + lanes * s_LaneHeight;
	const float width = std::max(300.0f, ImGui::GetContentRegionAvail().x);
	const ImVec2 origin = ImGui::GetCursorScreenPos();
	ImGui::InvisibleButton("Timeline", { width, height }, ImGuiButtonFlags_MouseButtonLeft | ImGuiButtonFlags_MouseButtonRight);
	const bool hovered = ImGui::IsItemHovered();
	const ImGuiIO& io = ImGui::GetIO();
	ImDrawList* draw = ImGui::GetWindowDrawList();

	const float left = origin.x + s_LabelWidth;
	const float right = origin.x + width;
	const float waveTop = origin.y + s_RulerHeight;
	const float hitTop = waveTop + s_WaveHeight;
	const float lanesTop = hitTop + s_HitHeight;
	const float bottom = origin.y + height;
	auto xOf = [&](float time) { return left + (time - m_Scroll) * m_Zoom; };
	auto timeOfX = [&](float x) { return m_Scroll + (x - left) / m_Zoom; };
	auto yOf = [&](int lane) { return lanesTop + (isMove ? lane : 0) * s_LaneHeight + s_LaneHeight * 0.5f; };

	// scroll and zoom
	if (hovered && io.MouseWheel != 0.0f)
	{
		if (io.KeyCtrl)
		{
			const float under = timeOfX(io.MousePos.x);
			m_Zoom = std::max(20.0f, std::min(m_Zoom * (io.MouseWheel > 0.0f ? 1.25f : 0.8f), 600.0f));
			m_Scroll = under - (io.MousePos.x - left) / m_Zoom;
		}
		else
		{
			m_Scroll -= io.MouseWheel * 80.0f / m_Zoom;
			m_FollowPlayhead = false;
		}
	}
	const float visible = (right - left) / m_Zoom;
	const float position = m_Preview.isPlaying() ? m_Preview.getPosition() : m_Playhead;
	if (m_FollowPlayhead && m_Preview.isPlaying() && (position < m_Scroll || position > m_Scroll + visible * 0.9f))
	{
		m_Scroll = position - visible * 0.1f;
	}
	m_Scroll = std::max(0.0f, std::min(m_Scroll, std::max(0.0f, m_Preview.getDuration() - visible * 0.5f)));

	draw->AddRectFilled(origin, { right, bottom }, IM_COL32(18, 18, 22, 255));
	for (int lane = 0; lane < 5; lane++)
	{
		if (!isMove && lane != s_ParryLane)
		{
			continue;
		}
		const float y = yOf(lane);
		draw->AddRectFilled({ left, y - s_LaneHeight * 0.5f + 1 }, { right, y + s_LaneHeight * 0.5f - 1 },
		    lane % 2 ? IM_COL32(32, 32, 40, 255) : IM_COL32(26, 26, 33, 255));
		const char* name = lane == s_ParryLane ? (isMove ? "Connect" : "Parry") : s_LaneNames[lane];
		draw->AddText({ origin.x + 8, y - 9 }, s_LaneColors[lane], name);
	}
	draw->AddText({ origin.x + 8, origin.y + 8 }, IM_COL32(170, 170, 180, 255), "Beat");
	draw->AddText({ origin.x + 8, waveTop + 8 }, IM_COL32(120, 170, 190, 255), "Wave");
	draw->AddText({ origin.x + 8, waveTop + 30 }, IM_COL32(235, 160, 80, 255), "Onsets");
	draw->AddText({ origin.x + 8, hitTop - 1 }, IM_COL32(170, 170, 180, 255), "Drums");

	draw->PushClipRect({ left, origin.y }, { right, bottom }, true);

	// the pattern's own stretch, and the loop round it
	draw->AddRectFilled({ xOf(loopStart()), origin.y }, { xOf(loopEnd()), waveTop }, IM_COL32(50, 80, 70, 110));
	draw->AddRectFilled({ xOf(patternTime(0.0f)), origin.y }, { xOf(patternTime(lastBeat())), waveTop },
	    IM_COL32(70, 140, 110, 140));

	// the sections a fight loops, the chosen one brighter
	for (int i = 0; i < (int)m_Map->sections.size(); i++)
	{
		draw->AddRectFilled({ xOf(m_Map->sections[i].first), waveTop - 4.0f }, { xOf(m_Map->sections[i].second), waveTop },
		    i + 1 == m_Section ? IM_COL32(235, 200, 90, 255) : IM_COL32(235, 200, 90, 90));
	}

	// the waveform, and the rise of loudness over it
	const Vector<float>& peaks = m_Preview.getPeaks();
	const Vector<float>& onsets = m_Preview.getOnsets();
	const float middle = waveTop + s_WaveHeight * 0.5f;
	for (float x = left; x < right; x += 1.0f)
	{
		const size_t from = (size_t)std::max(0.0f, timeOfX(x) / BeatPreview::BlockSeconds);
		const size_t to = std::min(peaks.size(), (size_t)std::max(0.0f, timeOfX(x + 1) / BeatPreview::BlockSeconds) + 1);
		float peak = 0.0f, onset = 0.0f;
		for (size_t i = from; i < to; i++)
		{
			peak = std::max(peak, peaks[i]);
			onset = std::max(onset, onsets[i]);
		}
		const float half = peak * s_WaveHeight * 0.48f;
		draw->AddLine({ x, middle - half }, { x, middle + half }, IM_COL32(70, 110, 130, 255));
		draw->AddLine({ x, hitTop }, { x, hitTop - onset * s_WaveHeight * 0.6f }, IM_COL32(235, 160, 80, 170));
	}

	// the drum hits the game listens to
	for (int round = 0; round * m_Map->duration <= m_Scroll + visible; round++)
	{
		for (size_t i = 0; i < m_Map->hits.size(); i++)
		{
			const float x = xOf(round * m_Map->duration + m_Map->hits[i]);
			if (x < left || x > right)
			{
				continue;
			}
			const int band = i < m_Map->bands.size() ? m_Map->bands[i] : 0;
			draw->AddCircleFilled({ x, hitTop + s_HitHeight * 0.5f }, 4.0f,
			    band == 1 ? s_LaneColors[1] : band == 2 ? s_LaneColors[2]
			                                            : s_LaneColors[3]);
		}
	}

	// the beat grid: bars strong, the pattern's beats numbered
	const float unit = m_SnapHalf ? 0.5f : 1.0f;
	for (float beat = std::floor(patternBeat(m_Scroll)); patternTime(beat) <= m_Scroll + visible; beat += 0.5f)
	{
		const float x = xOf(patternTime(beat));
		const bool whole = std::abs(beat - std::round(beat)) < 0.01f;
		const int trackBeat = firstBeat() + (int)std::round(beat * stride());
		const bool downbeat = whole && ((trackBeat - (m_Map->downbeat - 1)) % 4 + 4) % 4 == 0;
		if (!whole && !m_SnapHalf)
		{
			continue;
		}
		draw->AddLine({ x, waveTop }, { x, bottom },
		    downbeat ? IM_COL32(255, 255, 255, 110) : IM_COL32(255, 255, 255, whole ? 45 : 18), downbeat ? 1.5f : 1.0f);
		if (whole && beat >= 0.0f)
		{
			char number[16];
			std::snprintf(number, sizeof(number), "%d", (int)std::round(beat));
			draw->AddText({ x - 4, origin.y + 14 }, IM_COL32(200, 200, 210, 255), number);
		}
	}

	// notes
	Selection under;
	auto drawNote = [&](bool isConnect, int index, float beat, const String& key) {
		const int lane = isConnect ? s_ParryLane : LaneOfKey(key);
		const ImVec2 centre = { xOf(patternTime(beat)), yOf(lane) };
		const bool isSelected = m_Selected.isConnect == isConnect && m_Selected.index == index;
		draw->AddCircleFilled(centre, s_NoteRadius, s_LaneColors[lane]);
		if (isSelected)
		{
			draw->AddCircle(centre, s_NoteRadius + 3.0f, IM_COL32(255, 255, 255, 255), 0, 2.0f);
		}
		if (!isConnect)
		{
			const String played = Allowed(m_Sheet, key, keyLimit());
			const char* letter = s_LaneNames[LaneOfKey(played)];
			draw->AddText({ centre.x - 5, centre.y - 9 }, IM_COL32(10, 10, 12, 255), letter);
			if (played != key)
			{
				draw->AddCircle(centre, s_NoteRadius, s_LaneColors[LaneOfKey(played)], 0, 3.0f);
			}
		}
		if (hovered && std::abs(io.MousePos.x - centre.x) <= s_NoteRadius && std::abs(io.MousePos.y - centre.y) <= s_NoteRadius)
		{
			under = { isConnect, index };
		}
	};
	for (int i = 0; i < (int)pattern().notes.size(); i++)
	{
		drawNote(false, i, pattern().notes[i].beat, pattern().notes[i].key);
	}
	for (int i = 0; i < (int)pattern().connect.size(); i++)
	{
		drawNote(true, i, pattern().connect[i], "");
	}

	// where a fight would put them: a ring on each drum hit used, in its key's lane
	for (const Played& note : m_GameNotes)
	{
		const int lane = note.key == "parry" ? s_ParryLane : LaneOfKey(note.key);
		draw->AddCircle({ xOf(note.time), yOf(lane) }, s_NoteRadius + 5.0f, s_LaneColors[lane], 0, 2.0f);
	}

	// how the presses went: a bar where the press came, joined to its note
	if (m_IsPlayingAlong || !m_LastRound.empty())
	{
		bool current = false;
		for (const Target& target : m_Targets)
		{
			current |= target.grade != 0;
		}
		for (const Target& target : current ? m_Targets : m_LastRound)
		{
			if (!target.grade)
			{
				continue;
			}
			const float x = xOf(target.time);
			const float pressed = xOf(target.time + target.off / 1000.0f * m_Speed);
			const float y = yOf(target.lane) + s_NoteRadius + 2.0f;
			draw->AddLine({ x, y }, { pressed, y }, s_GradeColors[target.grade], 2.0f);
			draw->AddLine({ pressed, y - 8.0f }, { pressed, y + 2.0f }, s_GradeColors[target.grade], 3.0f);
		}
	}

	const float head = xOf(position);
	draw->AddLine({ head, origin.y }, { head, bottom }, IM_COL32(255, 80, 80, 255), 2.0f);
	draw->PopClipRect();

	// input
	const bool inLanes = hovered && io.MousePos.y >= lanesTop && io.MousePos.x >= left;
	if (m_IsPlayingAlong)
	{
		if (hovered && ImGui::IsMouseClicked(ImGuiMouseButton_Left))
		{
			judge(s_ParryLane);
		}
		return;
	}
	const int lane = isMove ? std::max(0, std::min((int)((io.MousePos.y - lanesTop) / s_LaneHeight), 4)) : s_ParryLane;
	const float beat = std::max(0.0f, std::round(patternBeat(timeOfX(io.MousePos.x)) / unit) * unit);
	if (hovered && ImGui::IsMouseClicked(ImGuiMouseButton_Left))
	{
		if (under.index >= 0)
		{
			m_Selected = under;
			m_IsDragging = true;
			m_DragMoved = false;
		}
		else if (inLanes)
		{
			addNote(lane, beat);
		}
		else if (io.MousePos.x >= left)
		{
			m_IsScrubbing = true;
		}
	}
	if (hovered && ImGui::IsMouseClicked(ImGuiMouseButton_Right) && under.index >= 0)
	{
		deleteNote(under);
	}
	if (m_IsDragging)
	{
		if (!ImGui::IsMouseDown(ImGuiMouseButton_Left))
		{
			m_IsDragging = false;
		}
		else if (ImGui::IsMouseDragging(ImGuiMouseButton_Left, 4.0f))
		{
			moveSelected(lane, beat);
		}
	}
	if (m_IsScrubbing)
	{
		m_Playhead = std::max(0.0f, std::min(timeOfX(io.MousePos.x), m_Preview.getDuration()));
		if (!ImGui::IsMouseDown(ImGuiMouseButton_Left))
		{
			m_IsScrubbing = false;
			// a point outside the loop is meant to be heard: the loop lets go
			if (m_Loop && (m_Playhead < loopStart() || m_Playhead > loopEnd()))
			{
				m_Loop = false;
			}
			if (m_Preview.isPlaying())
			{
				play(m_Playhead);
			}
		}
	}
}

void BeatEditorDock::drawProblems()
{
	if (!m_Message.empty())
	{
		ImGui::PushStyleColor(ImGuiCol_Text, m_MessageIsError ? s_GradeColors[1] : s_GradeColors[3]);
		ImGui::TextWrapped("%s", m_Message.c_str());
		ImGui::PopStyleColor();
	}
	const Vector<Problem> problems = Validate(m_Sheet, entry(), pattern(), info());
	if (problems.empty())
	{
		ImGui::Text("The pattern is within the game's limits.");
	}
	for (const Problem& problem : problems)
	{
		ImGui::PushStyleColor(ImGuiCol_Text, s_GradeColors[problem.isError ? 1 : 2]);
		ImGui::TextWrapped("%s %s", problem.isError ? "Error:" : "Note:", problem.text.c_str());
		ImGui::PopStyleColor();
	}
}

void BeatEditorDock::drawPlayAlong()
{
	const Vector<Target>* shown = &m_Targets;
	bool current = false;
	for (const Target& target : m_Targets)
	{
		current |= target.grade != 0;
	}
	if (!current && !m_LastRound.empty())
	{
		shown = &m_LastRound;
	}
	if (!m_IsPlayingAlong && m_LastRound.empty() && !current)
	{
		return;
	}
	ImGui::Separator();
	if (m_IsPlayingAlong)
	{
		ImGui::Text(entry().isMove ? "Press W A S D on the keys, and click the timeline on the connect."
		                           : "Click the timeline to parry each note.");
	}
	float total = 0.0f;
	int pressed = 0, perfects = 0, hits = 0;
	for (const Target& target : *shown)
	{
		if (target.grade && target.off != 0.0f)
		{
			total += target.off;
			pressed++;
		}
		perfects += target.grade == 3;
		hits += target.grade >= 2;
	}
	ImGui::Text("%d of %d hit, %d perfect, %d stray presses", hits, (int)shown->size(), perfects, m_StrayPresses);
	if (pressed)
	{
		ImGui::SameLine();
		ImGui::Text("| on average %+.0f ms", total / pressed);
		ImGui::SameLine();
		if (ImGui::SmallButton("Take that as my latency"))
		{
			m_LatencyMs = std::max(-100.0f, std::min(m_LatencyMs + total / pressed, 250.0f));
		}
	}
	if (ImGui::BeginTable("Timing", 4, ImGuiTableFlags_Borders | ImGuiTableFlags_SizingFixedFit))
	{
		ImGui::TableSetupColumn("Beat", ImGuiTableColumnFlags_WidthFixed, 60.0f);
		ImGui::TableSetupColumn("Key", ImGuiTableColumnFlags_WidthFixed, 80.0f);
		ImGui::TableSetupColumn("Grade", ImGuiTableColumnFlags_WidthFixed, 100.0f);
		ImGui::TableSetupColumn("Late by (ms)", ImGuiTableColumnFlags_WidthFixed, 130.0f);
		ImGui::TableHeadersRow();
		for (const Target& target : *shown)
		{
			ImGui::TableNextRow();
			ImGui::TableNextColumn();
			ImGui::Text("%g", target.beat);
			ImGui::TableNextColumn();
			ImGui::Text("%s", target.lane == s_ParryLane ? "click" : s_LaneNames[target.lane]);
			ImGui::TableNextColumn();
			ImGui::PushStyleColor(ImGuiCol_Text, s_GradeColors[target.grade]);
			ImGui::Text("%s", s_Grades[target.grade]);
			ImGui::PopStyleColor();
			ImGui::TableNextColumn();
			if (target.grade && target.off != 0.0f)
			{
				ImGui::Text("%+.0f", target.off);
			}
		}
		ImGui::EndTable();
	}
}

void BeatEditorDock::handleKeys()
{
	const ImGuiIO& io = ImGui::GetIO();
	if (!ImGui::IsWindowFocused(ImGuiFocusedFlags_RootAndChildWindows) || io.WantTextInput)
	{
		return;
	}
	if (m_IsPlayingAlong)
	{
		for (int lane = 0; lane < 4; lane++)
		{
			if (ImGui::IsKeyPressed("WASD"[lane], false))
			{
				judge(lane);
			}
		}
		if (ImGui::IsKeyPressed(VK_ESCAPE, false))
		{
			stop();
		}
		return;
	}
	if (ImGui::IsKeyPressed(VK_SPACE, false))
	{
		if (m_Preview.isPlaying())
		{
			stop();
		}
		else
		{
			play(m_Playhead);
		}
	}
	if (io.KeyCtrl)
	{
		if (ImGui::IsKeyPressed('S', false))
		{
			save();
		}
		if (ImGui::IsKeyPressed('Z', false))
		{
			undo(m_Undo, m_Redo);
		}
		if (ImGui::IsKeyPressed('Y', false))
		{
			undo(m_Redo, m_Undo);
		}
		return;
	}
	if (ImGui::IsKeyPressed(VK_DELETE, false))
	{
		deleteNote(m_Selected);
	}
	// re-keys the selected note
	for (int lane = 0; lane < 4; lane++)
	{
		if (ImGui::IsKeyPressed("WASD"[lane], false) && !m_Selected.isConnect && m_Selected.index >= 0
		    && m_Selected.index < (int)pattern().notes.size() && pattern().notes[m_Selected.index].key != s_LaneKeys[lane])
		{
			pushUndo();
			pattern().notes[m_Selected.index].key = s_LaneKeys[lane];
			changed();
		}
	}
}

void BeatEditorDock::draw(float deltaMilliseconds)
{
	ZoneScoped;
	if (!m_BeatEditorDockSettings.m_IsActive)
	{
		stop();
		return;
	}
	ImGui::SetNextWindowSize({ 1150.0f, 720.0f }, ImGuiCond_FirstUseEver);
	ImGui::SetNextWindowPos({ 60.0f, 60.0f }, ImGuiCond_FirstUseEver);
	// keyboard navigation would take Space and the arrows from the editor's own keys
	if (ImGui::Begin("Beat Editor", &m_BeatEditorDockSettings.m_IsActive, ImGuiWindowFlags_NoNavInputs))
	{
		if (!m_IsLoaded)
		{
			load();
		}

		bool anyDirty = false;
		for (const Entry& each : m_Sheet.entries)
		{
			anyDirty |= each.dirty;
		}
		// changed by hand or by another program
		std::error_code code;
		const auto time = std::filesystem::last_write_time(PatternsPath, code);
		if (!code && time != m_FileTime && !anyDirty && !m_IsDragging)
		{
			reload(true);
			m_FileTime = time;
		}

		if (m_IsBroken || m_Sheet.entries.empty())
		{
			ImGui::TextWrapped("%s", m_Message.c_str());
			if (ImGui::Button("Try again"))
			{
				reload();
				if (!m_IsBroken)
				{
					selectEntry(0);
				}
			}
		}
		else
		{
			m_Preview.update(deltaMilliseconds / 1000.0f);
			// each round of the loop is judged afresh
			if (m_IsPlayingAlong && m_Preview.getPosition() < m_LastPosition - 0.5f)
			{
				int judged = 0;
				for (Target& target : m_Targets)
				{
					judged += target.grade != 0;
				}
				if (judged)
				{
					for (Target& target : m_Targets)
					{
						target.grade = target.grade ? target.grade : 1;
					}
					m_LastRound = m_Targets;
					m_StrayPresses = 0;
				}
				m_Targets = makeTargets();
			}
			m_LastPosition = m_Preview.getPosition();
			if (!m_Preview.isPlaying())
			{
				m_IsPlayingAlong = false;
			}

			place();
			handleKeys();
			drawToolbar();
			drawTransport();
			drawTimeline();
			ImGui::PushStyleColor(ImGuiCol_Text, IM_COL32(125, 125, 140, 255));
			ImGui::TextWrapped("Click a lane to add, drag to move or re-key, right click to delete, W A S D re-keys the "
			                   "selected note. Wheel scrolls, Ctrl+wheel zooms, click above the notes to move the playhead.");
			ImGui::PopStyleColor();
			drawProblems();
			drawPlayAlong();
		}
	}
	else
	{
		stop();
	}
	ImGui::End();
}
