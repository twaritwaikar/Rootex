#pragma once

#include "common/common.h"

/// The stealth game's beat patterns (battle/patterns.lua) and what the beat editor needs of the game to
/// show and check them: the moves and attacks of data.lua, the beat maps and the timing windows.
namespace BeatPatterns
{
struct Note
{
	float beat = 0.0f;
	String key;
};

/// A move has notes and connects; an enemy's attack has connects only
struct Pattern
{
	Vector<Note> notes;
	Vector<float> connect;
};

struct Entry
{
	String id;
	bool isMove = false;
	Pattern base;
	/// Patterns which replace the base while a track plays, by the track's path
	Map<String, Pattern> tracks;
	/// Differs from the file
	bool dirty = false;
};

struct Limits
{
	int regular = 4;
	int boss = 4;
};

struct Sheet
{
	/// Moves then attacks, each in the order of the file
	Vector<Entry> entries;
	/// In the order in which fights allow them
	Vector<String> keys;
	Vector<Limits> limits;
	Map<String, String> fold;
};

/// What data.lua says about a move or an attack
struct Info
{
	String name;
	int hits = 1;
	/// Seconds before the first note (move) or the first blow (attack), at least
	float lead = 1.1f;
	bool magic = false;
	/// Chapters (1 up) in which it is met
	Vector<int> chapters;
	/// Attacks: the enemy which uses it, and whether that is a boss
	String enemy;
	String enemyName;
	bool boss = false;
};

struct BeatMap
{
	float bpm = 120.0f;
	float duration = 2.0f;
	int downbeat = 1;
	Vector<float> beats;
	Vector<float> hits;
	Vector<int> bands; /// 1 low (kick), 2 mid (snare), 3 high
	/// The stretches (start, end) a fight which is not a boss's loops one of, in seconds; none: the whole track
	Vector<std::pair<float, float>> sections;
};

struct Window
{
	float early = 0.11f;
	float late = 0.11f;
};

struct Game
{
	Map<String, Info> info;
	Map<String, BeatMap> maps; /// By the track's path
	float perfect = 0.05f;
	float good = 0.11f;
	float reach = 0.2f;
	Window parry;
	Window dodge;
	/// Faster than this (seconds a beat) a pattern's beats are doubled
	float fastest = 0.36f;
};

struct Problem
{
	bool isError;
	String text;
};

extern const char* const PatternsPath;

bool LoadGame(Game& game, String& error);
bool Load(Sheet& sheet, const String& path, String& error);
/// Replaces the text of the changed entries only, so that everything else in the file stays as it was
bool Save(Sheet& sheet, const String& path, String& error);
/// An entry as it is written in the file
String Serialize(const Entry& entry);
Vector<Problem> Validate(const Sheet& sheet, const Entry& entry, const Pattern& pattern, const Info& info);
/// A note where a fight would put it
struct Played
{
	float time; /// Seconds into the track
	String key; /// "parry" for a connect or a blow
};
/// When a fight would ask for the pattern's notes, and with which keys, if it could begin on `startBeat`: on the
/// track's drum hits. Empty on a track without a beat map. Asked of the game's own rules (rhythm.lua), so it
/// needs LoadGame first. With `end` after `start`, only that section of the track plays
Vector<Played> GameNotes(const Sheet& sheet, const Pattern& pattern, bool isMove, const String& track, int startBeat,
    float lead, int keyLimit, float start, float end);
/// The key played for `key` in a fight which allows the first `limit` keys
String Allowed(const Sheet& sheet, const String& key, int limit);
}
