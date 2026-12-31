#include "beat_patterns.h"

#include <cmath>
#include <cstdio>
#include <regex>

#include "script/interpreter.h"

namespace BeatPatterns
{
const char* const PatternsPath = "game/stealth/battle/patterns.lua";

static const char* s_Folder = "game/stealth/battle/";

static bool ReadText(const String& path, String& text)
{
	std::ifstream file(path, std::ios::binary);
	if (!file)
	{
		return false;
	}
	text.assign(std::istreambuf_iterator<char>(file), std::istreambuf_iterator<char>());
	return true;
}

/// Runs a Lua file and gives the table it returns
static bool Run(const String& text, const String& name, sol::table& result, String& error)
{
	sol::state& lua = LuaInterpreter::GetSingleton()->getLuaState();
	auto run = lua.safe_script(text, sol::script_pass_on_error, "@" + name);
	if (!run.valid())
	{
		sol::error problem = run;
		error = problem.what();
		return false;
	}
	sol::object object = run;
	if (object.get_type() != sol::type::table)
	{
		error = name + " does not return a table";
		return false;
	}
	result = object.as<sol::table>();
	return true;
}

static bool RunFile(const String& path, sol::table& result, String& error)
{
	String text;
	if (!ReadText(path, text))
	{
		error = "Could not read " + path;
		return false;
	}
	return Run(text, path, result, error);
}

static Vector<float> Numbers(const sol::optional<sol::table>& table)
{
	Vector<float> out;
	if (table)
	{
		for (size_t i = 1; i <= table->size(); i++)
		{
			out.push_back(table->get_or(i, 0.0f));
		}
	}
	return out;
}

static Vector<String> Strings(const sol::optional<sol::table>& table)
{
	Vector<String> out;
	if (table)
	{
		for (size_t i = 1; i <= table->size(); i++)
		{
			out.push_back(table->get_or(i, String()));
		}
	}
	return out;
}

static const char* s_NotesScript = R"(
local folder = "game/stealth/battle/"
local Rhythm = dofile(folder .. "rhythm.lua")
local BeatClock = dofile(folder .. "beatclock.lua")
local maps = dofile(folder .. "beatmaps.lua")

return function(sheet, isMove, track, startBeat, lead, limit, first, last)
	local out = {}
	if not maps[track] or isMove and not sheet.moves.shown.notes[1] or not isMove and not sheet.attacks.shown.connect[1] then
		return out
	end
	local clock = BeatClock.create(maps)
	clock.map = maps[track]
	local grid = {
		beatAt = function(_, t) return clock:beatAt(t) end,
		timeOf = function(_, beat) return clock:timeOf(beat) end,
		nextHit = function(_, t) return clock:nextHit(t) end,
		drummed = function() return clock:drummed() end,
	}
	local from, offset = clock:timeOf(startBeat), 0
	if last > first then
		offset = first
		clock.map = BeatClock.section(maps[track], first, last)
		from = math.max(0, from - first)
	end
	from = from - lead
	local notes = isMove and Rhythm.notes(grid, "shown", from, lead, limit, sheet)
		or Rhythm.attack(grid, "shown", from, lead, sheet)
	for _, note in ipairs(notes) do
		note.time = note.time + offset
	end
	return notes
end
)";

Vector<Played> GameNotes(const Sheet& sheet, const Pattern& pattern, bool isMove, const String& track, int startBeat,
    float lead, int keyLimit, float start, float end)
{
	Vector<Played> played;
	sol::state& lua = LuaInterpreter::GetSingleton()->getLuaState();
	sol::object function = lua["BeatEditorNotes"];
	if (function.get_type() != sol::type::function)
	{
		return played;
	}
	sol::table keys = lua.create_table();
	for (const String& key : sheet.keys)
	{
		keys.add(key);
	}
	sol::table fold = lua.create_table();
	for (auto& [from, to] : sheet.fold)
	{
		fold[from] = to;
	}
	sol::table notes = lua.create_table();
	for (const Note& note : pattern.notes)
	{
		notes.add(lua.create_table_with("beat", note.beat, "key", note.key));
	}
	sol::table connect = lua.create_table();
	for (float beat : pattern.connect)
	{
		connect.add(beat);
	}
	sol::table shown = lua.create_table_with("notes", notes, "connect", connect);
	sol::table given = lua.create_table_with("keys", keys, "fold", fold, "moves", lua.create_table_with("shown", shown),
	    "attacks", lua.create_table_with("shown", shown));
	auto result = function.as<sol::protected_function>()(given, isMove, track, startBeat, lead, keyLimit, start, end);
	if (!result.valid())
	{
		return played;
	}
	sol::table list = result.get<sol::table>();
	for (size_t i = 1; i <= list.size(); i++)
	{
		sol::table note = list[i];
		played.push_back({ note.get_or("time", 0.0f), note.get_or("key", String()) });
	}
	return played;
}

bool LoadGame(Game& game, String& error)
{
	game = Game();
	sol::table data, maps, rhythm;
	if (!RunFile(String(s_Folder) + "data.lua", data, error) || !RunFile(String(s_Folder) + "beatmaps.lua", maps, error)
	    || !RunFile(String(s_Folder) + "rhythm.lua", rhythm, error))
	{
		return false;
	}
	sol::state& lua = LuaInterpreter::GetSingleton()->getLuaState();
	auto delay = lua.safe_script(s_NotesScript, sol::script_pass_on_error);
	if (delay.valid())
	{
		lua["BeatEditorNotes"] = delay.get<sol::object>();
	}
	game.perfect = rhythm.get_or("PERFECT", game.perfect);
	game.good = rhythm.get_or("GOOD", game.good);
	game.reach = rhythm.get_or("REACH", game.reach);

	sol::table tuning = data["tuning"];
	auto window = [&](const char* name) {
		sol::table from = tuning[name];
		return Window { from.get_or("early", 0.1f), from.get_or("late", 0.1f) };
	};
	game.parry = window("parry");
	game.dodge = window("dodge");

	sol::table skills = data["skills"];
	for (auto& [id, value] : skills)
	{
		sol::table skill = value.as<sol::table>();
		Info& info = game.info[id.as<String>()];
		info.name = skill.get_or("name", id.as<String>());
		info.hits = skill.get_or("hits", 1);
		info.lead = std::max(1.1f, skill.get_or("windup", 1.1f));
	}
	sol::table attacks = data["attacks"];
	for (auto& [id, value] : attacks)
	{
		sol::table attack = value.as<sol::table>();
		Info& info = game.info[id.as<String>()];
		info.name = attack.get_or("name", id.as<String>());
		info.magic = attack.get_or("magic", false);
		const Vector<float> hits = Numbers(attack.get<sol::optional<sol::table>>("hits"));
		info.hits = (int)hits.size();
		info.lead = hits.empty() ? 1.0f : hits.front();
	}

	sol::table enemies = data["enemies"];
	for (auto& [id, value] : enemies)
	{
		sol::table enemy = value.as<sol::table>();
		sol::table phases = enemy["phases"];
		for (auto& [phase, picks] : phases)
		{
			for (auto& [index, pick] : picks.as<sol::table>())
			{
				auto it = game.info.find(pick.as<sol::table>().get_or("id", String()));
				// an attack shared by enemies is told as the first by name, so that it does not move about
				const String enemyId = id.as<String>();
				if (it != game.info.end() && (it->second.enemy.empty() || enemyId > it->second.enemy))
				{
					it->second.enemy = enemyId;
					it->second.enemyName = enemy.get_or("name", enemyId);
					it->second.boss = enemy.get_or("boss", false);
				}
			}
		}
	}

	sol::table chapters = data["chapters"];
	for (size_t i = 1; i <= chapters.size(); i++)
	{
		sol::table chapter = chapters[i];
		for (const String& skill : Strings(chapter.get<sol::optional<sol::table>>("skills")))
		{
			game.info[skill].chapters.push_back((int)i);
		}
		Vector<String> met = Strings(chapter.get<sol::optional<sol::table>>("enemies"));
		met.push_back(chapter.get_or("boss", String()));
		for (auto& [id, info] : game.info)
		{
			if (!info.enemy.empty() && std::find(met.begin(), met.end(), info.enemy) != met.end())
			{
				info.chapters.push_back((int)i);
			}
		}
	}

	for (auto& [path, value] : maps)
	{
		sol::table from = value.as<sol::table>();
		BeatMap& map = game.maps[path.as<String>()];
		map.bpm = from.get_or("bpm", map.bpm);
		map.duration = from.get_or("duration", map.duration);
		map.downbeat = from.get_or("downbeat", 1);
		map.beats = Numbers(from.get<sol::optional<sol::table>>("beats"));
		map.hits = Numbers(from.get<sol::optional<sol::table>>("hits"));
		for (float band : Numbers(from.get<sol::optional<sol::table>>("bands")))
		{
			map.bands.push_back((int)band);
		}
		sol::optional<sol::table> sections = from.get<sol::optional<sol::table>>("sections");
		for (size_t i = 1; sections && i <= sections->size(); i++)
		{
			const Vector<float> section = Numbers(sections->get<sol::optional<sol::table>>(i));
			if (section.size() == 2)
			{
				map.sections.push_back({ section[0], section[1] });
			}
		}
	}
	return true;
}

static Pattern ReadPattern(const sol::table& from)
{
	Pattern pattern;
	sol::optional<sol::table> notes = from.get<sol::optional<sol::table>>("notes");
	if (notes)
	{
		for (size_t i = 1; i <= notes->size(); i++)
		{
			sol::table note = (*notes)[i];
			pattern.notes.push_back({ note.get_or("beat", 0.0f), note.get_or("key", String()) });
		}
	}
	pattern.connect = Numbers(from.get<sol::optional<sol::table>>("connect"));
	return pattern;
}

/// Where the value of "name = {" at this depth of tabs starts and ends (past its closing brace)
static bool FindBlock(const String& text, size_t from, size_t to, int tabs, const String& name, size_t& start, size_t& end)
{
	const String opening = "\n" + String(tabs, '\t') + name + " = {";
	start = text.find(opening, from);
	if (start == String::npos || start >= to)
	{
		return false;
	}
	start++;
	int depth = 0;
	for (size_t i = start + opening.size() - 2; i < to; i++)
	{
		const char c = text[i];
		if (c == '"')
		{
			i = text.find('"', i + 1);
			if (i == String::npos)
			{
				return false;
			}
		}
		else if (c == '-' && i + 1 < to && text[i + 1] == '-')
		{
			i = text.find('\n', i);
			if (i == String::npos)
			{
				return false;
			}
		}
		else if (c == '{')
		{
			depth++;
		}
		else if (c == '}' && --depth == 0)
		{
			end = i + 1;
			if (end < text.size() && text[end] == ',')
			{
				end++;
			}
			return true;
		}
	}
	return false;
}

bool Load(Sheet& sheet, const String& path, String& error)
{
	String text;
	if (!ReadText(path, text))
	{
		error = "Could not read " + path;
		return false;
	}
	text = std::regex_replace(text, std::regex("\r\n"), "\n");
	sol::table from;
	if (!Run(text, path, from, error))
	{
		return false;
	}
	if (from.get_or("version", 0) != 1)
	{
		error = path + " is of a version this editor does not know";
		return false;
	}

	Sheet loaded;
	loaded.keys = Strings(from.get<sol::optional<sol::table>>("keys"));
	sol::optional<sol::table> limits = from.get<sol::optional<sol::table>>("limits");
	if (limits)
	{
		for (size_t i = 1; i <= limits->size(); i++)
		{
			sol::table limit = (*limits)[i];
			loaded.limits.push_back({ limit.get_or("regular", 4), limit.get_or("boss", 4) });
		}
	}
	sol::optional<sol::table> fold = from.get<sol::optional<sol::table>>("fold");
	if (fold)
	{
		for (auto& [key, value] : *fold)
		{
			loaded.fold[key.as<String>()] = value.as<String>();
		}
	}

	for (const char* section : { "moves", "attacks" })
	{
		sol::optional<sol::table> entries = from.get<sol::optional<sol::table>>(section);
		size_t start = 0, end = 0;
		if (!entries || !FindBlock(text, 0, text.size(), 1, section, start, end))
		{
			error = path + " has no " + section;
			return false;
		}
		// in the order of the text, which a Lua table forgets
		Vector<std::pair<size_t, Entry>> ordered;
		for (auto& [key, value] : *entries)
		{
			Entry entry;
			entry.id = key.as<String>();
			entry.isMove = String(section) == "moves";
			sol::table table = value.as<sol::table>();
			entry.base = ReadPattern(table);
			sol::optional<sol::table> tracks = table.get<sol::optional<sol::table>>("tracks");
			if (tracks)
			{
				for (auto& [track, own] : *tracks)
				{
					entry.tracks[track.as<String>()] = ReadPattern(own.as<sol::table>());
				}
			}
			size_t at = 0, until = 0;
			if (!FindBlock(text, start, end, 2, entry.id, at, until))
			{
				error = path + ": '" + entry.id + "' has to be written as \"" + entry.id + " = {\" on its own line";
				return false;
			}
			ordered.push_back({ at, entry });
		}
		std::sort(ordered.begin(), ordered.end(), [](auto& a, auto& b) { return a.first < b.first; });
		for (auto& [at, entry] : ordered)
		{
			loaded.entries.push_back(entry);
		}
	}
	sheet = loaded;
	return true;
}

static String Number(float value)
{
	char buffer[32];
	std::snprintf(buffer, sizeof(buffer), "%g", std::round(value * 1000.0f) / 1000.0f);
	return buffer;
}

static String Connect(const Pattern& pattern)
{
	String out = "connect = {";
	for (size_t i = 0; i < pattern.connect.size(); i++)
	{
		out += (i ? ", " : " ") + Number(pattern.connect[i]);
	}
	return out + " }";
}

/// The notes, a line to each phrase (a rest of more than a beat ends one), and the connects
static String Body(const Pattern& pattern, bool isMove, int tabs)
{
	const String indent(tabs, '\t');
	String out;
	if (isMove)
	{
		out += indent + "notes = {\n";
		for (size_t i = 0; i < pattern.notes.size(); i++)
		{
			const bool newLine = i == 0 || pattern.notes[i].beat - pattern.notes[i - 1].beat > 1.001f;
			out += newLine ? (i ? "\n" : "") + indent + "\t" : String(" ");
			out += "{ beat = " + Number(pattern.notes[i].beat) + ", key = \"" + pattern.notes[i].key + "\" },";
		}
		out += (pattern.notes.empty() ? "" : "\n") + indent + "},\n";
	}
	return out + indent + Connect(pattern) + ",\n";
}

String Serialize(const Entry& entry)
{
	if (!entry.isMove && entry.tracks.empty())
	{
		return "\t\t" + entry.id + " = { " + Connect(entry.base) + " },";
	}
	String out = "\t\t" + entry.id + " = {\n" + Body(entry.base, entry.isMove, 3);
	if (!entry.tracks.empty())
	{
		out += "\t\t\ttracks = {\n";
		for (auto& [track, pattern] : entry.tracks)
		{
			out += "\t\t\t\t[\"" + track + "\"] = {\n" + Body(pattern, entry.isMove, 5) + "\t\t\t\t},\n";
		}
		out += "\t\t\t},\n";
	}
	return out + "\t\t},";
}

bool Save(Sheet& sheet, const String& path, String& error)
{
	// read again, so that what others changed elsewhere in the file is kept
	String text;
	if (!ReadText(path, text))
	{
		error = "Could not read " + path;
		return false;
	}
	const bool crlf = text.find("\r\n") != String::npos;
	text = std::regex_replace(text, std::regex("\r\n"), "\n");

	for (const Entry& entry : sheet.entries)
	{
		if (!entry.dirty)
		{
			continue;
		}
		size_t sectionStart = 0, sectionEnd = 0, start = 0, end = 0;
		if (!FindBlock(text, 0, text.size(), 1, entry.isMove ? "moves" : "attacks", sectionStart, sectionEnd)
		    || !FindBlock(text, sectionStart, sectionEnd, 2, entry.id, start, end))
		{
			error = "Could not find '" + entry.id + "' in " + path;
			return false;
		}
		text.replace(start, end - start, Serialize(entry));
	}

	// never leave a file the game cannot read
	sol::table check;
	if (!Run(text, path, check, error))
	{
		return false;
	}
	if (crlf)
	{
		text = std::regex_replace(text, std::regex("\n"), "\r\n");
	}
	const String temporary = path + ".tmp";
	{
		std::ofstream file(temporary, std::ios::binary);
		file << text;
		if (!file)
		{
			error = "Could not write " + temporary;
			return false;
		}
	}
	std::error_code code;
	std::filesystem::rename(temporary, path, code);
	if (code)
	{
		error = "Could not replace " + path + ": " + code.message();
		return false;
	}
	for (Entry& entry : sheet.entries)
	{
		entry.dirty = false;
	}
	return true;
}

String Allowed(const Sheet& sheet, const String& key, int limit)
{
	for (int i = 0; i < std::min(limit, (int)sheet.keys.size()); i++)
	{
		if (sheet.keys[i] == key)
		{
			return key;
		}
	}
	auto it = sheet.fold.find(key);
	return it != sheet.fold.end() ? it->second : key;
}

Vector<Problem> Validate(const Sheet& sheet, const Entry& entry, const Pattern& pattern, const Info& info)
{
	Vector<Problem> problems;
	auto error = [&](const String& text) { problems.push_back({ true, text }); };
	auto warning = [&](const String& text) { problems.push_back({ false, text }); };
	auto halves = [](float beat) { return beat >= 0.0f && std::abs(beat * 2.0f - std::round(beat * 2.0f)) < 1e-3f; };

	if ((int)pattern.connect.size() != info.hits)
	{
		error(info.name + " lands " + std::to_string(info.hits) + " blow(s): it needs as many "
		    + (entry.isMove ? "connect" : "parry") + " notes, not " + std::to_string(pattern.connect.size()));
	}
	for (float beat : pattern.connect)
	{
		if (!halves(beat))
		{
			error("Beats are whole numbers or halves, from 0: " + Number(beat));
		}
	}
	for (size_t i = 1; i < pattern.connect.size(); i++)
	{
		if (pattern.connect[i] - pattern.connect[i - 1] < 1.999f)
		{
			error("Blows are two beats or more apart: " + Number(pattern.connect[i - 1]) + " and "
			    + Number(pattern.connect[i]));
		}
	}

	if (!entry.isMove)
	{
		if (!pattern.connect.empty() && std::abs(pattern.connect.front()) > 1e-3f)
		{
			error("An attack's first parry is beat 0");
		}
		return problems;
	}

	if (pattern.notes.empty())
	{
		error("A move needs at least one key");
		return problems;
	}
	int crowded = 0, empty = 0;
	for (size_t i = 0; i < pattern.notes.size(); i++)
	{
		const Note& note = pattern.notes[i];
		if (!halves(note.beat))
		{
			error("Beats are whole numbers or halves, from 0: " + Number(note.beat));
		}
		if (std::find(sheet.keys.begin(), sheet.keys.end(), note.key) == sheet.keys.end())
		{
			error("Unknown key \"" + note.key + "\"");
		}
		if (i > 0)
		{
			const float gap = note.beat - pattern.notes[i - 1].beat;
			if (gap < 0.499f)
			{
				error("Two notes at or too near beat " + Number(note.beat) + ": half a beat is the least gap");
			}
			crowded += gap >= 0.499f && gap < 0.999f;
			empty += gap > 2.001f;
		}
	}
	if (!pattern.connect.empty() && pattern.connect.front() - pattern.notes.back().beat < 0.499f)
	{
		error("The connect comes after the last key");
	}
	else if (!pattern.connect.empty() && pattern.connect.front() - pattern.notes.back().beat < 0.999f)
	{
		crowded++;
	}
	if (crowded)
	{
		warning(std::to_string(crowded) + " gap(s) under a beat: the rules tests expect a beat or more");
	}
	if (empty)
	{
		warning(std::to_string(empty) + " rest(s) over two beats: the rules tests expect two at most");
	}
	// the fights which fold a key, a line for each way of folding
	static const Map<String, String> letters = { { "up", "W" }, { "left", "A" }, { "down", "S" }, { "right", "D" } };
	Map<String, String> folds;
	for (int chapter : info.chapters)
	{
		if (chapter < 1 || chapter > (int)sheet.limits.size())
		{
			continue;
		}
		for (bool boss : { false, true })
		{
			const int limit = boss ? sheet.limits[chapter - 1].boss : sheet.limits[chapter - 1].regular;
			Map<String, String> folded;
			for (const Note& note : pattern.notes)
			{
				const String played = Allowed(sheet, note.key, limit);
				if (played != note.key && letters.count(note.key) && letters.count(played))
				{
					folded[letters.at(note.key)] = letters.at(played);
				}
			}
			if (folded.empty())
			{
				continue;
			}
			String how;
			for (auto& [from, to] : folded)
			{
				how += (how.empty() ? "" : ", ") + from + " as " + to;
			}
			String& fights = folds[how];
			fights += (fights.empty() ? "" : ", ") + String("chapter ") + std::to_string(chapter) + (boss ? " boss" : " regular");
		}
	}
	for (auto& [how, fights] : folds)
	{
		warning("Plays " + how + " in: " + fights);
	}
	return problems;
}
}
