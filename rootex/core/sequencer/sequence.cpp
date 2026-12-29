#include "sequence.h"

#include "common/common.h"

float Sequence::ApplyEase(Ease ease, float t)
{
	switch (ease)
	{
	case Ease::Out:
		return 1.0f - (1.0f - t) * (1.0f - t) * (1.0f - t);
	case Ease::Into:
		return t * t * t;
	case Ease::Smooth:
		return t * t * (3.0f - 2.0f * t);
	default:
		return t;
	}
}

Ref<const Sequence> Sequence::Get(const String& path)
{
	struct Entry
	{
		std::filesystem::file_time_type modified;
		Ref<const Sequence> sequence;
	};
	static HashMap<String, Entry> cache;

	std::error_code error;
	const std::filesystem::file_time_type modified = std::filesystem::last_write_time(OS::GetAbsolutePath(path), error);
	auto&& found = cache.find(path);
	if (found != cache.end() && (error || found->second.modified == modified))
	{
		return found->second.sequence;
	}
	if (error)
	{
		WARN("Sequence file not found: " + path);
		return nullptr;
	}

	Entry& entry = cache[path];
	entry.modified = modified;
	Ref<Sequence> sequence = std::make_shared<Sequence>();
	// A broken edit keeps the last version which worked
	if (sequence->load(path))
	{
		entry.sequence = sequence;
	}
	return entry.sequence;
}

static Sequence::TimeValue ReadTime(const JSON::json& clip, const char* key)
{
	Sequence::TimeValue time;
	auto&& found = clip.find(key);
	if (found != clip.end())
	{
		if (found->is_string())
		{
			time.marker = found->get<String>();
		}
		else
		{
			time.seconds = found->get<float>();
		}
	}
	return time;
}

bool Sequence::parse(const JSON::json& data, String& error)
{
	static const HashMap<String, Ease> eases = {
		{ "linear", Ease::Linear }, { "out", Ease::Out }, { "into", Ease::Into }, { "smooth", Ease::Smooth }
	};

	try
	{
		if (!data.is_object())
		{
			error = "the document is not an object";
			return false;
		}
		const int version = data.value("version", 1);
		if (version != 1)
		{
			error = "unsupported version " + std::to_string(version);
			return false;
		}

		Map<String, float> markers;
		const JSON::json markerData = data.value("markers", JSON::json::object());
		for (auto&& marker : markerData.items())
		{
			markers[marker.key()] = marker.value().get<float>();
		}

		Vector<Clip> clips;
		const JSON::json clipData = data.value("clips", JSON::json::array());
		for (auto&& item : clipData)
		{
			Clip clip;
			clip.track = item.value("track", String());
			clip.type = item.value("type", String());
			clip.at = ReadTime(item, "at");
			clip.offset = item.value("offset", 0.0f);
			clip.duration = ReadTime(item, "duration");
			clip.when = item.value("when", String());
			clip.hold = item.value("hold", false);
			clip.params = item.value("params", JSON::json::object());

			const String ease = item.value("ease", String("linear"));
			auto&& found = eases.find(ease);
			if (found == eases.end())
			{
				WARN("Unknown ease \"" + ease + "\", using linear");
			}
			else
			{
				clip.ease = found->second;
			}
			clips.push_back(std::move(clip));
		}

		m_Data = data;
		m_Markers = std::move(markers);
		m_Clips = std::move(clips);
	}
	catch (const std::exception& e)
	{
		error = e.what();
		return false;
	}
	return true;
}

bool Sequence::load(const String& path)
{
	// Read directly, since a missing or half written file must only warn
	InputFileStream file(OS::GetAbsolutePath(path), std::ios::binary);
	if (!file)
	{
		WARN("Could not open sequence: " + path);
		return false;
	}

	String error;
	try
	{
		StringStream contents;
		contents << file.rdbuf();
		if (parse(JSON::json::parse(contents.str()), error))
		{
			return true;
		}
	}
	catch (const std::exception& e)
	{
		error = e.what();
	}
	WARN("Could not load sequence " + path + ": " + error);
	return false;
}

bool Sequence::save(const String& path) const
{
	const String contents = m_Data.dump(1, '\t') + "\n";
	return OS::SaveFile(path, contents.c_str(), contents.size());
}
