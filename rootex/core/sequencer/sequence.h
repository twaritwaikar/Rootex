#pragma once

#include "common/types.h"

/// Data of a *.seq.json file: markers and clips on a timeline. See docs/engine/sequencer.rst
class Sequence
{
public:
	enum class Ease
	{
		Linear,
		Out, ///< 1 - (1 - t)^3
		Into, ///< t^3
		Smooth ///< Smoothstep
	};

	/// A number of seconds, or the name of a marker
	struct TimeValue
	{
		float seconds = 0.0f;
		String marker;
	};

	struct Clip
	{
		String track;
		String type;
		TimeValue at;
		float offset = 0.0f;
		TimeValue duration;
		Ease ease = Ease::Linear;
		String when; ///< Param name, optionally starting with '!'. Empty means always
		bool hold = false;
		JSON::json params;
	};

private:
	/// The whole document, kept so that unknown keys survive a save
	JSON::json m_Data;
	Map<String, float> m_Markers;
	Vector<Clip> m_Clips;

public:
	static float ApplyEase(Ease ease, float t);

	/// Cached load of a root relative path, read again when the file has been modified.
	/// Returns nothing if the file has never loaded correctly.
	static Ref<const Sequence> Get(const String& path);

	bool parse(const JSON::json& data, String& error);
	bool load(const String& path);
	bool save(const String& path) const;

	const JSON::json& getData() const { return m_Data; }
	const Map<String, float>& getMarkers() const { return m_Markers; }
	const Vector<Clip>& getClips() const { return m_Clips; }
};
