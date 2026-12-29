#pragma once

#include "common/common.h"

#include "vendor/ImGUI/imgui.h"

/// Timeline editor for *.seq.json files. Works directly on the JSON, so that unknown keys survive a save.
class SequencerDock
{
public:
	struct SequencerDockSettings
	{
		bool m_IsActive = false;
	};

private:
	enum class PendingAction
	{
		None,
		New,
		Open,
		Reload
	};

	SequencerDockSettings m_SequencerDockSettings;

	JSON::json m_Document;
	String m_Path;
	String m_Error;
	bool m_HasDocument = false;
	bool m_IsDirty = false;
	std::filesystem::file_time_type m_FileTime;

	int m_Selected = -1;
	float m_Zoom = 400.0f; // Pixels per second
	float m_Playhead = 0.0f;

	// Start of the current drag
	float m_DragStart = 0.0f;
	float m_DragValue = 0.0f;

	String m_ParamsText;
	String m_ParamsError;
	int m_ParamsClip = -1;

	PendingAction m_PendingAction = PendingAction::None;
	String m_PendingPath;
	String m_SaveAsPath;
	Vector<String> m_FoundFiles;

	/// Parameters of each known clip type, as an example to start from
	Map<String, JSON::json> m_ClipTypes;
	/// Copied clip, which can be pasted into another sequence
	JSON::json m_Clipboard;

	// Playing the game in the editor
	Vector<String> m_Scenes;
	int m_Scene = 0;
	int m_Beat = 0;
	bool m_AutoFight = true;
	sol::protected_function m_PreviewUpdate;

	void findClipTypes();
	void copyClip();
	void pasteClip();
	void play();
	void stop();
	void updatePreview(float deltaMilliseconds);
	void drawPlayBar();

	void newDocument();
	bool open(const String& path);
	bool save(const String& path);
	/// Asks before throwing away unsaved changes
	void request(PendingAction action, const String& path = "");
	void perform(PendingAction action, const String& path);
	void reloadIfChangedOnDisk();

	void markDirty() { m_IsDirty = true; }
	void select(int index);
	/// Opens the file before or after this one in its folder
	void openNeighbour(int direction);
	void addClip(const String& track, float at);
	void duplicateClip();
	void deleteClip();
	void renameMarker(const String& oldName, const String& newName);

	JSON::json& clips();
	JSON::json& markers();
	float markerValue(const String& name, bool* found = nullptr);
	/// Value of a key which holds either seconds or a marker name
	float timeValue(const JSON::json& clip, const char* key, bool* found = nullptr);
	float startTime(const JSON::json& clip);
	float duration(const JSON::json& clip);
	float timelineLength();

	void drawToolbar();
	void drawPopups();
	void drawTimeline(const ImVec2& size);
	void drawInspector();
	void drawClipInspector();
	void drawMarkerList();
	void drawActiveClips();
	bool drawTimeField(const char* label, const char* key);

public:
	SequencerDock();
	SequencerDock(SequencerDock&) = delete;
	~SequencerDock() = default;

	void draw(float deltaMilliseconds);

	SequencerDockSettings& getSettings() { return m_SequencerDockSettings; }
};
