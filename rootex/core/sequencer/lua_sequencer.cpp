#include "lua_sequencer.h"

#include "sequence_player.h"

#include "common/common.h"

/// Handlers live in the Lua registry, so that they die with the Lua state
static const char* HANDLERS_KEY = "RTX.SequencerHandlers";
/// Types which have been reported as unknown
static HashMap<String, bool> s_Unknown;

static sol::object ToLua(sol::state_view lua, const JSON::json& value, const sol::main_table& params)
{
	switch (value.type())
	{
	case JSON::json::value_t::boolean:
		return sol::make_object(lua, value.get<bool>());
	case JSON::json::value_t::number_integer:
	case JSON::json::value_t::number_unsigned:
		return sol::make_object(lua, value.get<long long>());
	case JSON::json::value_t::number_float:
		return sol::make_object(lua, value.get<double>());
	case JSON::json::value_t::string:
	{
		const String text = value.get<String>();
		if (text.size() > 1 && text[0] == '$')
		{
			return params.get<sol::object>(text.substr(1));
		}
		return sol::make_object(lua, text);
	}
	case JSON::json::value_t::array:
	{
		sol::table table = lua.create_table((int)value.size(), 0);
		for (size_t i = 0; i < value.size(); i++)
		{
			table[i + 1] = ToLua(lua, value[i], params);
		}
		return table;
	}
	case JSON::json::value_t::object:
	{
		sol::table table = lua.create_table();
		for (auto&& item : value.items())
		{
			table[item.key()] = ToLua(lua, item.value(), params);
		}
		return table;
	}
	default:
		return sol::make_object(lua, sol::lua_nil);
	}
}

/// Sequence whose clips are run by the handlers registered from Lua
class LuaSequence : public SequencePlayer
{
	struct Instance
	{
		sol::main_table clip;
		/// An update which keeps failing is reported once
		bool failed = false;
	};

	/// ctx, released when done so that ctx may refer back to the sequence
	sol::main_table m_Params;
	HashMap<int, Instance> m_Instances;

	template <typename... Args>
	bool call(const String& type, const char* function, Args&&... args)
	{
		sol::state_view lua(m_Params.lua_state());
		sol::table handlers = lua.registry()[HANDLERS_KEY];
		sol::optional<sol::table> handler = handlers[type];
		if (!handler)
		{
			if (!s_Unknown[type])
			{
				s_Unknown[type] = true;
				WARN("No sequencer handler registered for clip type: " + type);
			}
			return true;
		}

		sol::object callback = (*handler)[function];
		if (callback.get_type() != sol::type::function)
		{
			return true;
		}
		sol::protected_function_result result = callback.as<sol::protected_function>()(std::forward<Args>(args)...);
		if (!result.valid())
		{
			sol::error error = result;
			WARN("Sequencer " + type + "." + function + ": " + error.what());
			return false;
		}
		return true;
	}

protected:
	bool isClipEnabled(const Sequence::Clip& clip) override
	{
		if (clip.when.empty())
		{
			return true;
		}
		const bool negated = clip.when[0] == '!';
		const sol::object value = m_Params.get<sol::object>(negated ? clip.when.substr(1) : clip.when);
		const bool truthy = value.valid() && value.get_type() != sol::type::lua_nil && !(value.is<bool>() && !value.as<bool>());
		return truthy != negated;
	}

	void startClip(int index, const Sequence::Clip& clip, float duration) override
	{
		sol::state_view lua(m_Params.lua_state());
		sol::table table = lua.create_table();
		table["type"] = clip.type;
		table["track"] = clip.track;
		table["params"] = ToLua(lua, clip.params, m_Params);
		table["duration"] = duration;
		table["data"] = lua.create_table();
		m_Instances[index] = { table };
		call(clip.type, "start", m_Params, table);
	}

	void updateClip(int index, const Sequence::Clip& clip, float t, float raw) override
	{
		auto&& found = m_Instances.find(index);
		if (found == m_Instances.end() || found->second.failed)
		{
			return;
		}
		// Copied, since the handler may jump and restart this clip
		const sol::main_table table = found->second.clip;
		if (!call(clip.type, "update", m_Params, table, t, raw))
		{
			auto&& again = m_Instances.find(index);
			if (again != m_Instances.end())
			{
				again->second.failed = true;
			}
		}
	}

	void finishClip(int index, const Sequence::Clip& clip) override
	{
		auto&& found = m_Instances.find(index);
		if (found == m_Instances.end())
		{
			return;
		}
		const sol::main_table table = found->second.clip;
		m_Instances.erase(found);
		call(clip.type, "finish", m_Params, table);
	}

	void onDone() override
	{
		m_Instances.clear();
		m_Params = sol::main_table();
	}

public:
	LuaSequence(const String& path, const sol::table& params)
	    : m_Params(params)
	{
		Map<String, float> overrides;
		for (auto&& [key, value] : params)
		{
			if (key.get_type() == sol::type::string && value.get_type() == sol::type::number)
			{
				overrides[key.as<String>()] = value.as<float>();
			}
		}
		open(Sequence::Get(path), overrides);
		if (isDone())
		{
			onDone();
		}
	}
};

void RegisterSequencerTypes(sol::table& rootex)
{
	sol::state_view lua(rootex.lua_state());
	lua.registry()[HANDLERS_KEY] = lua.create_table();

	sol::usertype<LuaSequence> sequence = rootex.new_usertype<LuaSequence>("SequenceInstance", sol::no_constructor);
	sequence["update"] = [](LuaSequence& self, float deltaSeconds) { return self.update(deltaSeconds); };
	sequence["stop"] = [](LuaSequence& self) { self.stop(); };
	sequence["resume"] = [](LuaSequence& self) { self.resume(); };
	sequence["jump"] = [](LuaSequence& self, const sol::object& to) {
		if (to.get_type() == sol::type::number)
		{
			self.jump(to.as<float>());
		}
		else if (to.get_type() == sol::type::string)
		{
			self.jump(to.as<String>());
		}
		else
		{
			WARN("Sequence jump needs a marker name or a time");
		}
	};
	sequence["isHeld"] = [](LuaSequence& self) { return self.isHeld(); };
	sequence["time"] = [](LuaSequence& self) { return self.getTime(); };
	sequence["isDone"] = [](LuaSequence& self) { return self.isDone(); };

	sol::table sequencer = rootex.create_named("Sequencer");
	sequencer["Register"] = [](const String& type, const sol::table& handler, sol::this_state state) {
		sol::table handlers = sol::state_view(state).registry()[HANDLERS_KEY];
		handlers[type] = handler;
		s_Unknown.erase(type);
	};
	sequencer["Play"] = [](const String& path, sol::optional<sol::table> params, sol::this_state state) {
		return std::make_shared<LuaSequence>(path, params ? *params : sol::state_view(state).create_table());
	};
}
