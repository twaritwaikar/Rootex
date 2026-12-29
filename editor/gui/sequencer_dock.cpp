#include "sequencer_dock.h"

#include <cmath>
#include <regex>

#include "editor/editor_system.h"
#include "editor/gui/toolbar_dock.h"

#include "vendor/ImGUI/imgui_internal.h"
#include "vendor/ImGUI/imgui_stdlib.h"
#include "Tracy/Tracy.hpp"

#define SEQUENCE_EXTENSION ".seq.json"

static const float s_LabelWidth = 130.0f;
static const float s_RulerHeight = 44.0f;
static const float s_RowHeight = 26.0f;
static const float s_MinClipWidth = 12.0f;
static const float s_EdgeWidth = 7.0f;

#define PREVIEW_SCRIPT "editor/preview/sequence_preview.lua"
#define SCENE_DIRECTORY "game/stealth/scenes"
/// Optional {"type": {example params}} file, on top of what the sequences and scripts already use
#define CLIP_CATALOG "editor/preview/clip_types.json"

/// "sequence" hands the open file to the game, which goes straight to it
static const char* s_Beats[] = { "sequence", "card", "explore", "strike", "fight", "boss", "dialogue", "ending" };

static bool EndsWith(const String& text, const String& suffix)
{
	return text.size() >= suffix.size() && text.compare(text.size() - suffix.size(), suffix.size(), suffix) == 0;
}

static String GetString(const JSON::json& object, const char* key, const String& fallback = "")
{
	auto it = object.find(key);
	return it != object.end() && it->is_string() ? it->get<String>() : fallback;
}

static float GetNumber(const JSON::json& object, const char* key, float fallback = 0.0f)
{
	auto it = object.find(key);
	return it != object.end() && it->is_number() ? it->get<float>() : fallback;
}

static bool GetBool(const JSON::json& object, const char* key)
{
	auto it = object.find(key);
	return it != object.end() && it->is_boolean() && it->get<bool>();
}

/// Rounded to milliseconds so that the file stays readable
static double Rounded(float seconds)
{
	return std::round((double)seconds * 1000.0) / 1000.0;
}

/// Optional keys are left out rather than written with their default value
static void SetOrErase(JSON::json& object, const char* key, const String& value)
{
	if (value.empty())
	{
		object.erase(key);
	}
	else
	{
		object[key] = value;
	}
}

static ImU32 ColorForType(const String& type, bool selected)
{
	float hue = (std::hash<String>()(type) % 360) / 360.0f;
	return ImColor::HSV(hue, 0.55f, selected ? 0.85f : 0.55f);
}

SequencerDock::SequencerDock()
{
	findClipTypes();
	if (OS::IsExists(SCENE_DIRECTORY))
	{
		for (auto& file : OS::GetFilesInDirectory(SCENE_DIRECTORY))
		{
			if (EndsWith(file.generic_string(), ".scene.json"))
			{
				m_Scenes.push_back(file.generic_string());
			}
		}
	}
	for (int i = 0; i < (int)m_Scenes.size(); i++)
	{
		if (EndsWith(m_Scenes[i], "/raid.scene.json"))
		{
			m_Scene = i;
		}
	}

	// Lets test runs open a sequence without any input. RTX_SEQUENCE_SAVE writes it out again.
	if (const char* path = std::getenv("RTX_SEQUENCE"))
	{
		m_SequencerDockSettings.m_IsActive = true;
		if (open(path))
		{
			select(clips().empty() ? -1 : 0);
			m_Playhead = m_Selected >= 0 ? startTime(clips()[m_Selected]) : 0.0f;
			if (const char* copy = std::getenv("RTX_SEQUENCE_SAVE"))
			{
				const String original = m_Path;
				const auto originalTime = m_FileTime;
				save(copy);
				m_Path = original;
				m_FileTime = originalTime;
			}
		}
	}
}

JSON::json& SequencerDock::clips()
{
	JSON::json& value = m_Document["clips"];
	if (!value.is_array())
	{
		value = JSON::json::array();
	}
	return value;
}

JSON::json& SequencerDock::markers()
{
	JSON::json& value = m_Document["markers"];
	if (!value.is_object())
	{
		value = JSON::json::object();
	}
	return value;
}

float SequencerDock::markerValue(const String& name, bool* found)
{
	auto it = markers().find(name);
	bool exists = it != markers().end() && it->is_number();
	if (found)
	{
		*found = exists;
	}
	return exists ? it->get<float>() : 0.0f;
}

float SequencerDock::timeValue(const JSON::json& clip, const char* key, bool* found)
{
	if (found)
	{
		*found = true;
	}
	auto it = clip.find(key);
	if (it != clip.end() && it->is_string())
	{
		return markerValue(it->get<String>(), found);
	}
	return GetNumber(clip, key);
}

float SequencerDock::startTime(const JSON::json& clip)
{
	return std::max(0.0f, timeValue(clip, "at") + GetNumber(clip, "offset"));
}

float SequencerDock::duration(const JSON::json& clip)
{
	return std::max(0.0f, timeValue(clip, "duration"));
}

float SequencerDock::timelineLength()
{
	float length = m_Playhead;
	for (auto& marker : markers().items())
	{
		if (marker.value().is_number())
		{
			length = std::max(length, marker.value().get<float>());
		}
	}
	for (auto& clip : clips())
	{
		length = std::max(length, startTime(clip) + duration(clip));
	}
	return length;
}

void SequencerDock::newDocument()
{
	m_Document = { { "version", 1 }, { "markers", { { "end", 1.0 } } }, { "clips", JSON::json::array() } };
	m_Path = "";
	m_Error = "";
	m_HasDocument = true;
	m_IsDirty = false;
	m_Playhead = 0.0f;
	select(-1);
}

bool SequencerDock::open(const String& path)
{
	const String relativePath = OS::GetRootRelativePath(OS::GetAbsolutePath(path).generic_string()).generic_string();
	JSON::json document;
	try
	{
		std::ifstream file(OS::GetAbsolutePath(relativePath));
		if (!file)
		{
			m_Error = "Could not open " + relativePath;
			WARN(m_Error);
			return false;
		}
		file >> document;
	}
	catch (const std::exception& e)
	{
		m_Error = "Invalid JSON in " + relativePath + ": " + e.what();
		WARN(m_Error);
		return false;
	}

	bool clipsValid = document.is_object() && (!document.count("clips") || document["clips"].is_array());
	if (clipsValid && document.count("clips"))
	{
		for (auto& clip : document["clips"])
		{
			clipsValid &= clip.is_object();
		}
	}
	// Refused rather than repaired, so that a save can never drop parts of the file
	if (!clipsValid || (document.count("markers") && !document["markers"].is_object()))
	{
		m_Error = "Not a sequence file: " + relativePath;
		WARN(m_Error);
		return false;
	}

	m_Document = std::move(document);
	m_Path = relativePath;
	m_Error = "";
	m_HasDocument = true;
	m_IsDirty = false;
	std::error_code error;
	m_FileTime = std::filesystem::last_write_time(OS::GetAbsolutePath(m_Path), error);
	select(-1);
	PRINT("Opened sequence: " + m_Path);
	return true;
}

bool SequencerDock::save(const String& path)
{
	const FilePath absolutePath = OS::GetAbsolutePath(path);
	std::error_code error;
	std::filesystem::create_directories(absolutePath.parent_path(), error);

	std::ofstream file(absolutePath, std::ios::binary);
	try
	{
		file << m_Document.dump(4) << "\n";
	}
	catch (const std::exception& e)
	{
		WARN("Could not serialise sequence: " + e.what());
		return false;
	}
	file.close();
	if (!file)
	{
		m_Error = "Could not save " + path;
		WARN(m_Error);
		return false;
	}

	m_Path = path;
	m_Error = "";
	m_IsDirty = false;
	m_FileTime = std::filesystem::last_write_time(absolutePath, error);
	PRINT("Saved sequence: " + path);
	return true;
}

void SequencerDock::reloadIfChangedOnDisk()
{
	if (m_Path.empty() || m_IsDirty || ImGui::IsAnyItemActive())
	{
		return;
	}
	std::error_code error;
	auto time = std::filesystem::last_write_time(OS::GetAbsolutePath(m_Path), error);
	if (!error && time != m_FileTime)
	{
		const int selected = m_Selected;
		m_FileTime = time;
		if (open(m_Path) && selected < (int)clips().size())
		{
			select(selected);
		}
	}
}

void SequencerDock::request(PendingAction action, const String& path)
{
	if (m_IsDirty)
	{
		m_PendingAction = action;
		m_PendingPath = path;
	}
	else
	{
		perform(action, path);
	}
}

void SequencerDock::perform(PendingAction action, const String& path)
{
	switch (action)
	{
	case PendingAction::New:
		newDocument();
		break;
	case PendingAction::Open:
	case PendingAction::Reload:
		open(path);
		break;
	default:
		break;
	}
}

void SequencerDock::openNeighbour(int direction)
{
	Vector<String> files;
	for (auto& file : OS::GetFilesInDirectory(OS::GetParentPath(m_Path).generic_string()))
	{
		if (EndsWith(file.generic_string(), SEQUENCE_EXTENSION))
		{
			files.push_back(file.generic_string());
		}
	}
	std::sort(files.begin(), files.end());
	auto it = std::find(files.begin(), files.end(), m_Path);
	if (it != files.end())
	{
		const int count = (int)files.size();
		request(PendingAction::Open, files[((int)(it - files.begin()) + direction + count) % count]);
	}
}

void SequencerDock::select(int index)
{
	m_Selected = index;
	m_ParamsClip = -1;
}

void SequencerDock::addClip(const String& track, float at)
{
	clips().push_back({ { "track", track }, { "type", "new" }, { "at", Rounded(at) }, { "duration", 0.25 }, { "params", JSON::json::object() } });
	select((int)clips().size() - 1);
	markDirty();
}

void SequencerDock::duplicateClip()
{
	if (m_Selected < 0)
	{
		return;
	}
	// Placed right after the original since the array order breaks ties
	JSON::json copy = clips()[m_Selected];
	clips().insert(clips().begin() + m_Selected + 1, copy);
	select(m_Selected + 1);
	markDirty();
}

void SequencerDock::deleteClip()
{
	if (m_Selected < 0)
	{
		return;
	}
	clips().erase(clips().begin() + m_Selected);
	select(-1);
	markDirty();
}

void SequencerDock::renameMarker(const String& oldName, const String& newName)
{
	if (newName.empty() || markers().count(newName))
	{
		return;
	}
	markers()[newName] = markers()[oldName];
	markers().erase(oldName);
	for (auto& clip : clips())
	{
		for (const char* key : { "at", "duration" })
		{
			if (GetString(clip, key) == oldName)
			{
				clip[key] = newName;
			}
		}
	}
	markDirty();
}

void SequencerDock::findClipTypes()
{
	m_ClipTypes.clear();
	auto read = [](const String& path) {
		std::ifstream file(OS::GetAbsolutePath(path));
		return file ? JSON::json::parse(file, nullptr, false) : JSON::json();
	};
	auto add = [&](const String& type, const JSON::json& params) {
		if (type.empty())
		{
			return;
		}
		JSON::json& known = m_ClipTypes.emplace(type, JSON::json::object()).first->second;
		if (params.is_object())
		{
			for (auto& param : params.items())
			{
				if (!known.count(param.key()))
				{
					known[param.key()] = param.value();
				}
			}
		}
	};

	const JSON::json catalog = read(CLIP_CATALOG);
	if (catalog.is_object())
	{
		for (auto& type : catalog.items())
		{
			add(type.key(), type.value());
		}
	}
	const std::regex registration("Sequencer\\.Register\\s*\\(\\s*[\"']([\\w.]+)[\"']");
	for (auto& path : OS::GetAllFilesInDirectory("game/stealth/"))
	{
		const String name = path.generic_string();
		if (EndsWith(name, SEQUENCE_EXTENSION))
		{
			const JSON::json sequence = read(name);
			if (sequence.is_object() && sequence.count("clips") && sequence["clips"].is_array())
			{
				for (auto& clip : sequence["clips"])
				{
					if (clip.is_object())
					{
						add(GetString(clip, "type"), clip.value("params", JSON::json()));
					}
				}
			}
		}
		else if (EndsWith(name, ".lua"))
		{
			std::ifstream file(OS::GetAbsolutePath(name));
			const String source((std::istreambuf_iterator<char>(file)), std::istreambuf_iterator<char>());
			for (std::sregex_iterator it(source.begin(), source.end(), registration), end; it != end; ++it)
			{
				add((*it)[1].str(), JSON::json());
			}
		}
	}
}

void SequencerDock::copyClip()
{
	if (m_Selected >= 0)
	{
		m_Clipboard = clips()[m_Selected];
	}
}

void SequencerDock::pasteClip()
{
	if (!m_Clipboard.is_object())
	{
		return;
	}
	JSON::json clip = m_Clipboard;
	// A clip bound to a marker keeps its timing, any other lands on the playhead
	auto at = clip.find("at");
	if (at == clip.end() || !at->is_string())
	{
		clip["at"] = Rounded(m_Playhead - GetNumber(clip, "offset"));
	}
	clips().push_back(clip);
	select((int)clips().size() - 1);
	markDirty();
}

void SequencerDock::play()
{
	if (m_Scenes.empty())
	{
		m_Error = "No scenes in " SCENE_DIRECTORY;
		return;
	}
	// The game reads the file, so it has to be on disk
	if (m_HasDocument && m_IsDirty && !m_Path.empty())
	{
		save(m_Path);
	}

	String sequence;
	if (m_Beat == 0)
	{
		if (!m_HasDocument || m_Path.empty())
		{
			m_Error = "Open or save a sequence first, or choose another beat";
			return;
		}
		sequence = m_Path;
		// Story files belong to one chapter, which their name ends with
		for (int i = 0; i < (int)m_Scenes.size(); i++)
		{
			const String fileName = OS::GetFileStem(m_Scenes[i]); // the whole file name
			const String chapter = fileName.substr(0, fileName.find('.'));
			if (EndsWith(m_Path, "_" + chapter + SEQUENCE_EXTENSION))
			{
				m_Scene = i;
			}
		}
	}
	// Read by the game's scripts, and removed when empty
	_putenv_s("RTX_SEQUENCE", sequence.c_str());

	sol::state& lua = LuaInterpreter::GetSingleton()->getLuaState();
	// The director of the run being replaced must not be driven
	lua["RaidDirector"] = sol::lua_nil;
	lua["RaidProgress"] = sol::lua_nil;
	sol::environment environment(lua, sol::create, lua.globals());
	environment["PREVIEW"] = lua.create_table_with("beat", s_Beats[m_Beat], "auto", m_AutoFight, "sequence", m_Path);
	m_PreviewUpdate = sol::protected_function();
	sol::protected_function_result result = lua.safe_script_file(OS::GetAbsolutePath(PREVIEW_SCRIPT).generic_string(), environment, sol::script_pass_on_error);
	if (result.valid())
	{
		m_PreviewUpdate = environment["update"];
	}
	else
	{
		sol::error error = result;
		WARN("Preview script failed: " + String(error.what()));
	}
	EditorSystem::GetSingleton()->getToolbar().startPlaying(m_Scenes[m_Scene]);
}

void SequencerDock::stop()
{
	m_PreviewUpdate = sol::protected_function();
	_putenv_s("RTX_SEQUENCE", "");
	EditorSystem::GetSingleton()->getToolbar().stopPlaying();
}

void SequencerDock::updatePreview(float deltaMilliseconds)
{
	if (!m_PreviewUpdate.valid())
	{
		return;
	}
	if (!EditorSystem::GetSingleton()->getToolbar().getSettings().m_InEditorPlaying)
	{
		m_PreviewUpdate = sol::protected_function();
		return;
	}
	sol::protected_function_result result = m_PreviewUpdate(deltaMilliseconds);
	if (!result.valid())
	{
		sol::error error = result;
		WARN("Preview script stopped: " + String(error.what()));
		m_PreviewUpdate = sol::protected_function();
	}
}

void SequencerDock::drawPlayBar()
{
	const bool playing = EditorSystem::GetSingleton()->getToolbar().getSettings().m_InEditorPlaying;
	if (ImGui::Button(playing ? "Restart (F5)###Play" : "Play (F5)###Play"))
	{
		play();
	}
	ImGui::SameLine();
	if (ImGui::Button("Stop (F6)"))
	{
		stop();
	}
	ImGui::SameLine();
	ImGui::SetNextItemWidth(130.0f);
	ImGui::Combo("beat", &m_Beat, s_Beats, IM_ARRAYSIZE(s_Beats));
	ImGui::SameLine();
	ImGui::SetNextItemWidth(220.0f);
	if (ImGui::BeginCombo("chapter", m_Scenes.empty() ? "" : OS::GetFileStem(OS::GetFileStem(m_Scenes[m_Scene])).c_str()))
	{
		for (int i = 0; i < (int)m_Scenes.size(); i++)
		{
			if (ImGui::Selectable(m_Scenes[i].c_str(), i == m_Scene))
			{
				m_Scene = i;
			}
		}
		ImGui::EndCombo();
	}
	ImGui::SameLine();
	ImGui::Checkbox("auto fight", &m_AutoFight);
}

void SequencerDock::draw(float deltaMilliseconds)
{
	ZoneScoped;
	// Keeps going while the dock is closed
	updatePreview(deltaMilliseconds);
	if (!m_SequencerDockSettings.m_IsActive)
	{
		return;
	}

	const ImVec2 display = ImGui::GetIO().DisplaySize;
	ImGui::SetNextWindowSize({ display.x, display.y * 0.38f }, ImGuiCond_FirstUseEver);
	ImGui::SetNextWindowPos({ 0.0f, display.y * 0.62f }, ImGuiCond_FirstUseEver);
	if (ImGui::Begin("Sequencer", &m_SequencerDockSettings.m_IsActive, m_IsDirty ? ImGuiWindowFlags_UnsavedDocument : 0))
	{
		if (m_HasDocument)
		{
			reloadIfChangedOnDisk();
		}

		drawToolbar();
		drawPlayBar();
		drawPopups();
		if (ImGui::IsKeyPressed(VK_F5, false))
		{
			play();
		}
		if (ImGui::IsKeyPressed(VK_F6, false))
		{
			stop();
		}
		ImGui::Separator();

		if (m_HasDocument)
		{
			if (ImGui::IsWindowFocused(ImGuiFocusedFlags_RootAndChildWindows))
			{
				const ImGuiIO& io = ImGui::GetIO();
				if (io.KeyCtrl && ImGui::IsKeyPressed('S', false) && !m_Path.empty())
				{
					save(m_Path);
				}
				if (!io.WantTextInput)
				{
					if (io.KeyCtrl && ImGui::IsKeyPressed('C', false))
					{
						copyClip();
					}
					if (io.KeyCtrl && ImGui::IsKeyPressed('V', false))
					{
						pasteClip();
					}
					if (io.KeyCtrl && ImGui::IsKeyPressed('D', false))
					{
						duplicateClip();
					}
					if (ImGui::IsKeyPressed(ImGui::GetKeyIndex(ImGuiKey_Delete), false))
					{
						deleteClip();
					}
				}
			}

			const float inspectorWidth = std::min(380.0f, ImGui::GetContentRegionAvail().x * 0.4f);
			ImGui::BeginGroup();
			const ImVec2 available = ImGui::GetContentRegionAvail();
			drawTimeline({ available.x - inspectorWidth - ImGui::GetStyle().ItemSpacing.x, available.y });
			ImGui::EndGroup();
			ImGui::SameLine();
			if (ImGui::BeginChild("##SequencerInspector", { 0.0f, 0.0f }, true))
			{
				drawInspector();
			}
			ImGui::EndChild();
		}
		else
		{
			ImGui::TextUnformatted("Create a new sequence or open a " SEQUENCE_EXTENSION " file.");
		}
	}
	ImGui::End();
}

void SequencerDock::drawToolbar()
{
	if (ImGui::Button("New"))
	{
		request(PendingAction::New);
	}
	ImGui::SameLine();
	if (ImGui::Button("Open"))
	{
		m_FoundFiles.clear();
		for (auto& file : OS::GetAllFilesInDirectory("game/"))
		{
			const String path = file.generic_string();
			const size_t length = strlen(SEQUENCE_EXTENSION);
			if (path.size() > length && path.compare(path.size() - length, length, SEQUENCE_EXTENSION) == 0)
			{
				m_FoundFiles.push_back(path);
			}
		}
		ImGui::OpenPopup("Open Sequence");
	}
	if (ImGui::BeginPopup("Open Sequence"))
	{
		if (m_FoundFiles.empty())
		{
			ImGui::TextUnformatted("No sequences found in game/");
		}
		for (auto& file : m_FoundFiles)
		{
			if (ImGui::Selectable(file.c_str()))
			{
				request(PendingAction::Open, file);
			}
		}
		ImGui::Separator();
		if (ImGui::Selectable("Browse..."))
		{
			if (Optional<String> result = OS::SelectFile("Sequence(*.seq.json)\0*.seq.json\0", "game\\"))
			{
				request(PendingAction::Open, *result);
			}
		}
		ImGui::EndPopup();
	}

	if (!m_HasDocument)
	{
		if (!m_Error.empty())
		{
			ImGui::TextColored({ 1.0f, 0.5f, 0.4f, 1.0f }, "%s", m_Error.c_str());
		}
		return;
	}

	ImGui::SameLine();
	for (int direction : { -1, 1 })
	{
		if (ImGui::Button(direction < 0 ? "<" : ">") && !m_Path.empty())
		{
			openNeighbour(direction);
		}
		ImGui::SameLine();
	}
	bool saveAs = false;
	if (ImGui::Button("Save"))
	{
		if (m_Path.empty())
		{
			saveAs = true;
		}
		else
		{
			save(m_Path);
		}
	}
	ImGui::SameLine();
	if (ImGui::Button("Save As") || saveAs)
	{
		m_SaveAsPath = m_Path.empty() ? "game/stealth/sequences/untitled" SEQUENCE_EXTENSION : m_Path;
		ImGui::OpenPopup("Save Sequence As");
	}
	if (ImGui::BeginPopup("Save Sequence As"))
	{
		ImGui::SetNextItemWidth(460.0f);
		bool entered = ImGui::InputText("##Path", &m_SaveAsPath, ImGuiInputTextFlags_EnterReturnsTrue);
		if (OS::IsExists(m_SaveAsPath) && m_SaveAsPath != m_Path)
		{
			ImGui::TextUnformatted("This file exists and will be overwritten.");
		}
		if ((ImGui::Button("Save##As") || entered) && !m_SaveAsPath.empty())
		{
			save(m_SaveAsPath);
			ImGui::CloseCurrentPopup();
		}
		ImGui::EndPopup();
	}
	if (!m_Path.empty())
	{
		ImGui::SameLine();
		if (ImGui::Button("Reload"))
		{
			request(PendingAction::Reload, m_Path);
		}
	}

	ImGui::SameLine();
	if (ImGui::Button("Add Clip"))
	{
		String track = "track";
		if (m_Selected >= 0)
		{
			track = GetString(clips()[m_Selected], "track", track);
		}
		else if (!clips().empty())
		{
			track = GetString(clips()[0], "track", track);
		}
		addClip(track, m_Playhead);
	}
	ImGui::SameLine();
	if (ImGui::Button("Duplicate"))
	{
		duplicateClip();
	}
	ImGui::SameLine();
	if (ImGui::Button("Delete"))
	{
		deleteClip();
	}
	ImGui::SameLine();
	ImGui::SetNextItemWidth(140.0f);
	ImGui::SliderFloat("Zoom", &m_Zoom, 40.0f, 1600.0f, "%.0f px/s", ImGuiSliderFlags_Logarithmic);

	ImGui::SameLine();
	ImGui::TextUnformatted(m_Path.empty() ? "(not saved yet)" : m_Path.c_str());
	if (!m_Error.empty())
	{
		ImGui::TextColored({ 1.0f, 0.5f, 0.4f, 1.0f }, "%s", m_Error.c_str());
	}
}

void SequencerDock::drawPopups()
{
	if (m_PendingAction != PendingAction::None && !ImGui::IsPopupOpen("Discard Changes"))
	{
		ImGui::OpenPopup("Discard Changes");
	}
	if (ImGui::BeginPopupModal("Discard Changes", nullptr, ImGuiWindowFlags_AlwaysAutoResize))
	{
		ImGui::TextUnformatted("The sequence has unsaved changes.");
		if (ImGui::Button("Discard"))
		{
			const PendingAction action = m_PendingAction;
			m_PendingAction = PendingAction::None;
			ImGui::CloseCurrentPopup();
			perform(action, m_PendingPath);
		}
		ImGui::SameLine();
		if (ImGui::Button("Cancel"))
		{
			m_PendingAction = PendingAction::None;
			ImGui::CloseCurrentPopup();
		}
		ImGui::EndPopup();
	}
}

void SequencerDock::drawTimeline(const ImVec2& size)
{
	if (!ImGui::BeginChild("##Timeline", size, true, ImGuiWindowFlags_HorizontalScrollbar | ImGuiWindowFlags_NoScrollWithMouse))
	{
		ImGui::EndChild();
		return;
	}

	ImGuiIO& io = ImGui::GetIO();
	const ImVec2 windowPos = ImGui::GetWindowPos();
	const ImVec2 windowSize = ImGui::GetWindowSize();
	const ImVec2 origin = ImGui::GetCursorScreenPos(); // Moves with the scroll
	const ImVec2 visible = ImGui::GetContentRegionAvail();
	const float left = windowPos.x + 1.0f;
	const float top = windowPos.y + 1.0f;
	const float zeroX = origin.x + s_LabelWidth; // Screen position of time 0
	auto toX = [&](float time) { return zeroX + time * m_Zoom; };
	// Instant clips have no length to show, so they are made wide enough for their name
	auto clipWidth = [&](const JSON::json& clip) {
		const float length = duration(clip);
		return length > 0.0f ? std::max(s_MinClipWidth, length * m_Zoom) : ImGui::CalcTextSize(GetString(clip, "type", "?").c_str()).x + 12.0f;
	};

	// Group clips into lanes per track, and into rows within a lane so that none hides another
	Vector<String> tracks;
	Vector<Vector<float>> rowEnds;
	Vector<Pair<int, int>> placement; // Lane and row of every clip
	for (auto& clip : clips())
	{
		const String track = GetString(clip, "track");
		int lane = (int)(std::find(tracks.begin(), tracks.end(), track) - tracks.begin());
		if (lane == (int)tracks.size())
		{
			tracks.push_back(track);
			rowEnds.push_back({});
		}
		placement.push_back({ lane, 0 });
	}
	Vector<int> order(clips().size());
	for (int i = 0; i < (int)order.size(); i++)
	{
		order[i] = i;
	}
	std::stable_sort(order.begin(), order.end(), [&](int a, int b) { return startTime(clips()[a]) < startTime(clips()[b]); });
	for (int i : order)
	{
		auto& ends = rowEnds[placement[i].first];
		const float start = startTime(clips()[i]);
		const float end = start + clipWidth(clips()[i]) / m_Zoom;
		int row = 0;
		while (row < (int)ends.size() && ends[row] > start + 0.0001f)
		{
			row++;
		}
		if (row == (int)ends.size())
		{
			ends.push_back(end);
		}
		ends[row] = end;
		placement[i].second = row;
	}
	Vector<float> laneTops;
	float height = s_RulerHeight;
	for (auto& ends : rowEnds)
	{
		laneTops.push_back(height);
		height += ends.size() * s_RowHeight + 4.0f;
	}

	const float contentWidth = std::max(visible.x, s_LabelWidth + (timelineLength() + 1.0f) * m_Zoom);
	ImDrawList* drawList = ImGui::GetWindowDrawList();
	const float bottom = windowPos.y + windowSize.y;
	const float right = windowPos.x + windowSize.x;

	const bool hovered = ImGui::IsWindowHovered(ImGuiHoveredFlags_AllowWhenBlockedByActiveItem);
	if (hovered && io.MouseWheel != 0.0f && !io.KeyCtrl)
	{
		if (io.KeyShift)
		{
			ImGui::SetScrollY(ImGui::GetScrollY() - io.MouseWheel * s_RowHeight * 2.0f);
		}
		else
		{
			// Zoom about the time under the mouse
			const float time = (io.MousePos.x - zeroX) / m_Zoom;
			const float zoom = std::min(1600.0f, std::max(40.0f, m_Zoom * (io.MouseWheel > 0.0f ? 1.15f : 1.0f / 1.15f)));
			ImGui::SetScrollX(std::max(0.0f, ImGui::GetScrollX() + time * (zoom - m_Zoom)));
			m_Zoom = zoom;
		}
	}
	if (hovered && ImGui::IsMouseDragging(ImGuiMouseButton_Middle))
	{
		ImGui::SetScrollX(ImGui::GetScrollX() - io.MouseDelta.x);
		ImGui::SetScrollY(ImGui::GetScrollY() - io.MouseDelta.y);
	}

	// Items submitted first win the mouse, so the pinned header and labels come before the clips.
	// Marker handles sit in the lower half of the header, the upper half scrubs the playhead.
	ImGui::PushID("Markers");
	Vector<String> names;
	for (auto& marker : markers().items())
	{
		if (marker.value().is_number())
		{
			names.push_back(marker.key());
		}
	}
	for (auto& name : names)
	{
		const float x = toX(markerValue(name));
		if (x < left + s_LabelWidth - 1.0f)
		{
			continue;
		}
		ImGui::PushID(name.c_str());
		ImGui::SetCursorScreenPos({ x - 5.0f, top + s_RulerHeight * 0.5f });
		ImGui::InvisibleButton("##Marker", { std::max(10.0f, ImGui::CalcTextSize(name.c_str()).x + 8.0f), s_RulerHeight * 0.5f });
		if (ImGui::IsItemActivated())
		{
			m_DragValue = markerValue(name);
		}
		if (ImGui::IsItemActive() && ImGui::IsMouseDragging(ImGuiMouseButton_Left, 2.0f))
		{
			const float time = std::max(0.0f, m_DragValue + ImGui::GetMouseDragDelta(ImGuiMouseButton_Left, 0.0f).x / m_Zoom);
			markers()[name] = Rounded(std::round(time * 100.0f) / 100.0f);
			markDirty();
		}
		if (ImGui::IsItemHovered())
		{
			ImGui::SetMouseCursor(ImGuiMouseCursor_ResizeEW);
			ImGui::SetTooltip("%s = %.3f s", name.c_str(), markerValue(name));
		}
		ImGui::PopID();
	}
	ImGui::PopID();

	ImGui::SetCursorScreenPos({ left + s_LabelWidth, top });
	ImGui::InvisibleButton("##Ruler", { std::max(1.0f, windowSize.x - s_LabelWidth), s_RulerHeight });
	if (ImGui::IsItemActive())
	{
		m_Playhead = std::max(0.0f, (io.MousePos.x - zeroX) / m_Zoom);
	}
	ImGui::SetCursorScreenPos({ left, top });
	ImGui::InvisibleButton("##Labels", { s_LabelWidth, std::max(1.0f, windowSize.y) });

	// Lanes
	for (int lane = 0; lane < (int)tracks.size(); lane++)
	{
		const float y = origin.y + laneTops[lane];
		const float laneHeight = rowEnds[lane].size() * s_RowHeight;
		if (lane % 2 == 0)
		{
			drawList->AddRectFilled({ left, y - 2.0f }, { right, y + laneHeight + 2.0f }, IM_COL32(255, 255, 255, 10));
		}
	}

	// Time grid
	float step = 10.0f;
	for (float candidate : { 0.05f, 0.1f, 0.25f, 0.5f, 1.0f, 2.0f, 5.0f })
	{
		if (candidate * m_Zoom >= 60.0f)
		{
			step = candidate;
			break;
		}
	}
	for (int i = (int)std::max(0.0f, (left + s_LabelWidth - zeroX) / m_Zoom / step); toX(i * step) < right; i++)
	{
		if (toX(i * step) >= left + s_LabelWidth)
		{
			drawList->AddLine({ toX(i * step), top + s_RulerHeight }, { toX(i * step), bottom }, IM_COL32(255, 255, 255, 22));
		}
	}

	// Clips
	for (int i = 0; i < (int)clips().size(); i++)
	{
		JSON::json& clip = clips()[i];
		const float start = startTime(clip);
		const float length = duration(clip);
		const float x = toX(start);
		const float width = clipWidth(clip);
		const float y = origin.y + laneTops[placement[i].first] + placement[i].second * s_RowHeight;
		const ImVec2 min(x, y + 1.0f);
		const ImVec2 max(x + width, y + s_RowHeight - 1.0f);

		ImGui::PushID(i);

		// Right edge sets the duration
		ImGui::SetCursorScreenPos({ max.x - s_EdgeWidth * 0.5f, min.y });
		ImGui::InvisibleButton("##Edge", { s_EdgeWidth, max.y - min.y });
		if (ImGui::IsItemActivated())
		{
			select(i);
			m_DragValue = length;
		}
		if (ImGui::IsItemActive() && ImGui::IsMouseDragging(ImGuiMouseButton_Left, 2.0f))
		{
			const float dragged = std::max(0.0f, m_DragValue + ImGui::GetMouseDragDelta(ImGuiMouseButton_Left, 0.0f).x / m_Zoom);
			clip["duration"] = Rounded(std::round(dragged * 100.0f) / 100.0f);
			markDirty();
		}
		if (ImGui::IsItemHovered() || ImGui::IsItemActive())
		{
			ImGui::SetMouseCursor(ImGuiMouseCursor_ResizeEW);
		}

		ImGui::SetCursorScreenPos(min);
		ImGui::InvisibleButton("##Clip", { width, max.y - min.y });
		if (ImGui::IsItemActivated())
		{
			select(i);
			m_DragStart = start;
		}
		if (ImGui::IsItemActive() && ImGui::IsMouseDragging(ImGuiMouseButton_Left, 3.0f))
		{
			const float dragged = m_DragStart + ImGui::GetMouseDragDelta(ImGuiMouseButton_Left, 0.0f).x / m_Zoom;
			const float time = std::max(0.0f, std::round(dragged * 100.0f) / 100.0f);
			// A clip bound to a marker stays bound, only its offset moves
			auto at = clip.find("at");
			if (at != clip.end() && at->is_string())
			{
				clip["offset"] = Rounded(time - markerValue(at->get<String>()));
			}
			else
			{
				clip["at"] = Rounded(time - GetNumber(clip, "offset"));
			}
			markDirty();
		}
		const bool active = m_Playhead >= start && m_Playhead < start + std::max(length, 0.02f);
		if (ImGui::IsItemHovered())
		{
			ImGui::SetTooltip("%s\n%.3f s, lasts %.3f s", GetString(clip, "type").c_str(), start, length);
		}
		ImGui::PopID();

		const bool selected = m_Selected == i;
		const String type = GetString(clip, "type", "?");
		drawList->AddRectFilled(min, max, ColorForType(type, selected), length > 0.0f ? 4.0f : 0.0f);
		if (selected || active)
		{
			drawList->AddRect(min, max, selected ? IM_COL32(255, 255, 255, 255) : IM_COL32(255, 220, 80, 255), length > 0.0f ? 4.0f : 0.0f, ImDrawCornerFlags_All, selected ? 2.0f : 1.5f);
		}
		if (GetBool(clip, "hold"))
		{
			drawList->AddRectFilled(min, { min.x + 4.0f, max.y }, IM_COL32(255, 80, 80, 255));
		}
		drawList->PushClipRect(min, max, true);
		drawList->AddText({ min.x + 6.0f, min.y + 3.0f }, IM_COL32(255, 255, 255, 235), type.c_str());
		drawList->PopClipRect();
	}

	// Pinned labels
	drawList->AddRectFilled({ left, top }, { left + s_LabelWidth - 1.0f, bottom }, IM_COL32(24, 24, 31, 255));
	for (int lane = 0; lane < (int)tracks.size(); lane++)
	{
		const float y = origin.y + laneTops[lane];
		drawList->PushClipRect({ left, top + s_RulerHeight }, { left + s_LabelWidth - 6.0f, bottom }, true);
		drawList->AddText({ left + 6.0f, y + 4.0f }, ImGui::GetColorU32(ImGuiCol_Text), tracks[lane].c_str());
		drawList->PopClipRect();
	}

	// Pinned ruler
	drawList->AddRectFilled({ left + s_LabelWidth - 1.0f, top }, { right, top + s_RulerHeight }, IM_COL32(32, 32, 40, 255));
	drawList->PushClipRect({ left + s_LabelWidth - 1.0f, top }, { right, bottom }, true);
	for (int i = (int)std::max(0.0f, (left + s_LabelWidth - zeroX) / m_Zoom / step) - 1; toX(i * step) < right; i++)
	{
		if (i < 0)
		{
			continue;
		}
		char text[16];
		snprintf(text, sizeof(text), "%.2f", i * step);
		drawList->AddLine({ toX(i * step), top }, { toX(i * step), top + 8.0f }, IM_COL32(200, 200, 210, 160));
		drawList->AddText({ toX(i * step) + 4.0f, top + 2.0f }, IM_COL32(200, 200, 210, 200), text);
	}
	for (auto& name : names)
	{
		const float x = toX(markerValue(name));
		drawList->AddLine({ x, top + s_RulerHeight * 0.5f }, { x, bottom }, IM_COL32(90, 200, 255, 150));
		drawList->AddRectFilled({ x, top + s_RulerHeight * 0.5f }, { x + ImGui::CalcTextSize(name.c_str()).x + 8.0f, top + s_RulerHeight - 1.0f }, IM_COL32(30, 90, 130, 220), 3.0f);
		drawList->AddText({ x + 4.0f, top + s_RulerHeight * 0.5f + 1.0f }, IM_COL32_WHITE, name.c_str());
	}
	drawList->AddLine({ toX(m_Playhead), top }, { toX(m_Playhead), bottom }, IM_COL32(255, 90, 70, 255), 2.0f);
	drawList->AddTriangleFilled({ toX(m_Playhead) - 6.0f, top }, { toX(m_Playhead) + 6.0f, top }, { toX(m_Playhead), top + 9.0f }, IM_COL32(255, 90, 70, 255));
	drawList->PopClipRect();

	// Scrollable area. The pinned items follow the scroll, so they must not count towards it.
	ImGui::GetCurrentWindow()->DC.CursorMaxPos = origin;
	ImGui::SetCursorScreenPos(origin);
	ImGui::Dummy({ contentWidth, height });
	ImGui::EndChild();
}

void SequencerDock::drawInspector()
{
	drawActiveClips();
	if (ImGui::CollapsingHeader("Clip", ImGuiTreeNodeFlags_DefaultOpen))
	{
		drawClipInspector();
	}
	if (ImGui::CollapsingHeader("Markers", ImGuiTreeNodeFlags_DefaultOpen))
	{
		drawMarkerList();
	}
}

void SequencerDock::drawActiveClips()
{
	ImGui::Text("Playhead %.3f s", m_Playhead);
	int count = 0;
	for (int i = 0; i < (int)clips().size(); i++)
	{
		const JSON::json& clip = clips()[i];
		const float start = startTime(clip);
		const float length = duration(clip);
		// Instant clips count as active just after they fire
		if (m_Playhead < start || m_Playhead >= start + std::max(length, 0.02f))
		{
			continue;
		}
		char text[256];
		const float progress = length > 0.0f ? (m_Playhead - start) / length * 100.0f : 100.0f;
		snprintf(text, sizeof(text), "%s: %s  %.0f%%##Active%d", GetString(clip, "track").c_str(), GetString(clip, "type").c_str(), progress, i);
		if (ImGui::Selectable(text, m_Selected == i))
		{
			select(i);
		}
		count++;
	}
	if (count == 0)
	{
		ImGui::TextUnformatted("No active clips");
	}
}

bool SequencerDock::drawTimeField(const char* label, const char* key)
{
	JSON::json& clip = clips()[m_Selected];
	auto it = clip.find(key);
	String text;
	if (it != clip.end())
	{
		text = it->is_string() ? it->get<String>() : it->dump();
	}

	if (!ImGui::InputText(label, &text))
	{
		return false;
	}
	// A number, otherwise the name of a marker
	char* end = nullptr;
	const float number = std::strtof(text.c_str(), &end);
	if (text.empty())
	{
		clip.erase(key);
	}
	else if (end == text.c_str() + text.size() && std::isfinite(number))
	{
		clip[key] = Rounded(number);
	}
	else
	{
		clip[key] = text;
	}
	return true;
}

void SequencerDock::drawClipInspector()
{
	if (m_Selected < 0 || m_Selected >= (int)clips().size())
	{
		ImGui::TextUnformatted("Select a clip on the timeline");
		return;
	}
	JSON::json& clip = clips()[m_Selected];

	ImGui::PushID(m_Selected);
	ImGui::PushItemWidth(-80.0f);

	String track = GetString(clip, "track");
	if (ImGui::InputText("track", &track))
	{
		clip["track"] = track;
		markDirty();
	}
	String type = GetString(clip, "type");
	ImGui::PushItemWidth(-110.0f);
	if (ImGui::InputText("##Type", &type))
	{
		clip["type"] = type;
		markDirty();
	}
	ImGui::PopItemWidth();
	ImGui::SameLine(0.0f, 2.0f);
	if (ImGui::BeginCombo("type", "", ImGuiComboFlags_NoPreview | ImGuiComboFlags_HeightLargest))
	{
		if (ImGui::IsWindowAppearing())
		{
			findClipTypes();
		}
		for (auto& [name, params] : m_ClipTypes)
		{
			if (ImGui::Selectable(name.c_str(), name == type))
			{
				clip["type"] = name;
				// Start from the example when there is nothing to lose
				if (!params.empty() && (!clip.count("params") || clip["params"].empty()))
				{
					clip["params"] = params;
					m_ParamsClip = -1;
				}
				markDirty();
			}
			if (ImGui::IsItemHovered())
			{
				ImGui::SetTooltip("%s", params.dump(2).c_str());
			}
		}
		ImGui::EndCombo();
	}
	if (drawTimeField("at", "at"))
	{
		markDirty();
	}
	float offset = GetNumber(clip, "offset");
	if (ImGui::DragFloat("offset", &offset, 0.005f, 0.0f, 0.0f, "%.3f s"))
	{
		clip["offset"] = Rounded(offset);
		markDirty();
	}
	if (drawTimeField("duration", "duration"))
	{
		markDirty();
	}
	for (const char* key : { "at", "duration" })
	{
		bool found = true;
		timeValue(clip, key, &found);
		if (!found)
		{
			ImGui::TextColored({ 1.0f, 0.7f, 0.3f, 1.0f }, "%s: no marker \"%s\", using 0", key, GetString(clip, key).c_str());
		}
	}
	ImGui::Text("Runs from %.3f s to %.3f s", startTime(clip), startTime(clip) + duration(clip));

	const String ease = GetString(clip, "ease");
	if (ImGui::BeginCombo("ease", ease.empty() ? "(linear)" : ease.c_str()))
	{
		for (const char* option : { "", "linear", "out", "into", "smooth" })
		{
			if (ImGui::Selectable(*option ? option : "(default)", ease == option))
			{
				SetOrErase(clip, "ease", option);
				markDirty();
			}
		}
		ImGui::EndCombo();
	}
	String when = GetString(clip, "when");
	if (ImGui::InputText("when", &when))
	{
		SetOrErase(clip, "when", when);
		markDirty();
	}
	bool hold = GetBool(clip, "hold");
	if (ImGui::Checkbox("hold", &hold))
	{
		if (hold)
		{
			clip["hold"] = true;
		}
		else
		{
			clip.erase("hold");
		}
		markDirty();
	}

	ImGui::PopItemWidth();

	if (m_ParamsClip != m_Selected || (m_ParamsError.empty() && ImGui::GetActiveID() != ImGui::GetID("##Params")))
	{
		m_ParamsClip = m_Selected;
		m_ParamsError = "";
		m_ParamsText = clip.count("params") ? clip["params"].dump(2) : "{}";
	}
	ImGui::TextUnformatted("params (JSON)");
	if (ImGui::InputTextMultiline("##Params", &m_ParamsText, { -1.0f, ImGui::GetTextLineHeight() * 10.0f }, ImGuiInputTextFlags_AllowTabInput))
	{
		JSON::json params = JSON::json::parse(m_ParamsText, nullptr, false);
		if (params.is_object())
		{
			m_ParamsError = "";
			if (params.empty())
			{
				clip.erase("params");
			}
			else
			{
				clip["params"] = params;
			}
			markDirty();
		}
		else
		{
			m_ParamsError = "Not a JSON object yet, params unchanged";
		}
	}
	if (!m_ParamsError.empty())
	{
		ImGui::TextColored({ 1.0f, 0.5f, 0.4f, 1.0f }, "%s", m_ParamsError.c_str());
	}

	for (auto& item : clip.items())
	{
		bool known = false;
		for (const char* key : { "track", "type", "at", "offset", "duration", "ease", "when", "hold", "params" })
		{
			known |= item.key() == key;
		}
		if (!known)
		{
			ImGui::TextWrapped("%s: %s (kept as is)", item.key().c_str(), item.value().dump().c_str());
		}
	}
	ImGui::PopID();
}

void SequencerDock::drawMarkerList()
{
	Vector<String> names;
	for (auto& marker : markers().items())
	{
		names.push_back(marker.key());
	}

	ImGui::PushID("MarkerList");
	for (int i = 0; i < (int)names.size(); i++)
	{
		const String& name = names[i];
		ImGui::PushID(name.c_str());
		String newName = name;
		ImGui::SetNextItemWidth(130.0f);
		// Renamed on Enter, as clips referring to the marker are updated too
		const bool renamed = ImGui::InputText("##Name", &newName, ImGuiInputTextFlags_EnterReturnsTrue);
		ImGui::SameLine();
		float value = markerValue(name);
		ImGui::SetNextItemWidth(100.0f);
		if (ImGui::DragFloat("##Value", &value, 0.005f, 0.0f, 3600.0f, "%.3f s"))
		{
			markers()[name] = Rounded(value);
			markDirty();
		}
		ImGui::SameLine();
		const bool removed = ImGui::Button("X");
		ImGui::PopID();

		if (removed)
		{
			markers().erase(name);
			markDirty();
		}
		else if (renamed && newName != name)
		{
			renameMarker(name, newName);
		}
	}
	if (ImGui::Button("Add Marker"))
	{
		String name = "marker";
		for (int i = 2; markers().count(name); i++)
		{
			name = "marker" + std::to_string(i);
		}
		markers()[name] = Rounded(m_Playhead);
		markDirty();
	}
	ImGui::PopID();
}
