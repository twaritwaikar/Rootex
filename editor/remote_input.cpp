#include "remote_input.h"

#include <deque>
#include <functional>
#include <sstream>

#include "vendor/ImGUI/imgui.h"

namespace
{
struct State
{
	ImVec2 mouse = { -FLT_MAX, -FLT_MAX };
	bool down = false;
	bool rightDown = false;
	float wheel = 0.0f;
	int key = 0;
	bool ctrl = false;
	bool shift = false;
	String text;
} s_State;

std::deque<std::function<void()>> s_Frames;

void Frame(std::function<void()> change = [] {})
{
	s_Frames.push_back(change);
}

void Move(float x, float y)
{
	Frame([=] { s_State.mouse = { x, y }; });
	Frame();
}

void Click(float x, float y)
{
	Move(x, y);
	Frame([] { s_State.down = true; });
	Frame([] { s_State.down = false; });
	Frame();
}

int KeyCode(const String& name)
{
	static const HashMap<String, int> keys = {
		{ "enter", VK_RETURN }, { "escape", VK_ESCAPE }, { "delete", VK_DELETE }, { "backspace", VK_BACK },
		{ "tab", VK_TAB }, { "home", VK_HOME }, { "end", VK_END }, { "f5", VK_F5 }, { "f6", VK_F6 },
		{ "up", VK_UP }, { "down", VK_DOWN }, { "left", VK_LEFT }, { "right", VK_RIGHT }
	};
	auto it = keys.find(name);
	if (it != keys.end())
	{
		return it->second;
	}
	return name.size() == 1 ? toupper(name[0]) : 0;
}

void Queue(const String& line)
{
	std::istringstream in(line);
	String command;
	in >> command;
	float x = 0.0f, y = 0.0f, x2 = 0.0f, y2 = 0.0f;
	if (command == "move")
	{
		in >> x >> y;
		Move(x, y);
	}
	else if (command == "click")
	{
		in >> x >> y;
		Click(x, y);
	}
	else if (command == "rclick")
	{
		in >> x >> y;
		Move(x, y);
		Frame([] { s_State.rightDown = true; });
		Frame([] { s_State.rightDown = false; });
		Frame();
	}
	else if (command == "dblclick")
	{
		in >> x >> y;
		Click(x, y);
		Click(x, y);
	}
	else if (command == "drag")
	{
		in >> x >> y >> x2 >> y2;
		Move(x, y);
		Frame([] { s_State.down = true; });
		for (int i = 1; i <= 4; i++)
		{
			Frame([=] { s_State.mouse = { x + (x2 - x) * i / 4, y + (y2 - y) * i / 4 }; });
		}
		Frame([] { s_State.down = false; });
		Frame();
	}
	else if (command == "wheel")
	{
		in >> x >> y >> x2;
		Move(x, y);
		Frame([=] { s_State.wheel = x2; });
		Frame();
	}
	else if (command == "key")
	{
		String combo;
		in >> combo;
		const bool ctrl = combo.find("ctrl+") != String::npos;
		const bool shift = combo.find("shift+") != String::npos;
		const size_t plus = combo.rfind('+');
		const int key = KeyCode(plus == String::npos ? combo : combo.substr(plus + 1));
		Frame([=] { s_State.ctrl = ctrl, s_State.shift = shift; });
		Frame([=] { s_State.key = key; });
		Frame([] { s_State.key = 0; });
		Frame([] { s_State.ctrl = false, s_State.shift = false; });
	}
	else if (command == "text")
	{
		const String text = line.size() > 5 ? line.substr(5) : "";
		Frame([=] { s_State.text = text; });
		Frame();
	}
	else if (command == "wait")
	{
		int frames = 0;
		in >> frames;
		for (int i = 0; i < frames; i++)
		{
			Frame();
		}
	}
	else if (!command.empty())
	{
		WARN("Unknown remote input command: " + line);
	}
}
}

void RemoteInput::Apply()
{
	static const char* path = std::getenv("RTX_UI_REMOTE");
	if (!path)
	{
		return;
	}

	static size_t linesDone = 0;
	static size_t acknowledged = 0;
	if (s_Frames.empty())
	{
		if (acknowledged != linesDone)
		{
			std::ofstream(String(path) + ".ack") << linesDone;
			acknowledged = linesDone;
		}
		std::ifstream file(path);
		String line;
		for (size_t i = 0; std::getline(file, line); i++)
		{
			// A line without its newline is still being written
			if (i >= linesDone && !file.eof())
			{
				Queue(line);
				linesDone++;
			}
		}
	}
	if (!s_Frames.empty())
	{
		s_Frames.front()();
		s_Frames.pop_front();
	}

	// Replaces whatever the real devices report
	ImGuiIO& io = ImGui::GetIO();
	io.MousePos = s_State.mouse;
	io.MouseDown[0] = s_State.down;
	io.MouseDown[1] = s_State.rightDown;
	io.MouseWheel = s_State.wheel;
	io.KeyCtrl = s_State.ctrl;
	io.KeyShift = s_State.shift;
	static int heldKey = 0;
	if (heldKey)
	{
		io.KeysDown[heldKey] = false;
	}
	heldKey = s_State.key;
	if (heldKey)
	{
		io.KeysDown[heldKey] = true;
	}
	io.AddInputCharactersUTF8(s_State.text.c_str());
	s_State.text = "";
	s_State.wheel = 0.0f;
}
