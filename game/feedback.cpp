#include "feedback.h"

#include "app/application.h"
#include "core/renderer/rendering_device.h"
#include "framework/scene.h"
#include "framework/scene_loader.h"
#include "main/window.h"
#include "script/interpreter.h"

#include "vendor/DirectXTK/Inc/ScreenGrab.h"
#include "vendor/OpenALSoft/include/AL/alc.h"
#include "vendor/OpenALSoft/include/AL/alext.h"

#include "imgui.h"
#include "imgui_impl_dx11.h"
#include "imgui_impl_win32.h"

#include <wincodec.h>
#include <filesystem>
#include <fstream>
#include <set>

#define OPEN_KEY VK_F9

static Feedback* s_Feedback = nullptr;
/// Keys and buttons go to the note only while it is open. Releases always pass, so that nothing held
/// when it opened stays held in the game
static bool FilterMessage(UINT msg, WPARAM wParam, LPARAM lParam)
{
	/// Keys pressed for the note: their auto repeat must not reach the game after it closes
	static std::set<WPARAM> swallowed;
	const bool isRepeat = lParam & (1 << 30);
	switch (msg)
	{
	case WM_KEYDOWN:
	case WM_SYSKEYDOWN:
		if (wParam == OPEN_KEY && !isRepeat && !s_Feedback->isOpen())
		{
			s_Feedback->requestOpen();
			swallowed.insert(wParam);
			return true;
		}
		if (s_Feedback->isOpen())
		{
			swallowed.insert(wParam);
			return true;
		}
		return isRepeat && swallowed.count(wParam);
	case WM_KEYUP:
	case WM_SYSKEYUP:
		swallowed.erase(wParam);
		return false;
	case WM_CHAR:
	case WM_LBUTTONDOWN:
	case WM_RBUTTONDOWN:
	case WM_MBUTTONDOWN:
	case WM_LBUTTONDBLCLK:
	case WM_MOUSEMOVE:
	case WM_MOUSEWHEEL:
		return s_Feedback->isOpen();
	}
	return false;
}

/// Sound stops with the picture and carries on from the same place
static void PauseAudio(bool paused)
{
	ALCcontext* context = alcGetCurrentContext();
	if (!context)
	{
		return;
	}
	ALCdevice* device = alcGetContextsDevice(context);
	const char* name = paused ? "alcDevicePauseSOFT" : "alcDeviceResumeSOFT";
	if (auto function = (LPALCDEVICEPAUSESOFT)alcGetProcAddress(device, name))
	{
		function(device);
	}
}

void Feedback::initialize()
{
	s_Feedback = this;
	Window::SetMessageFilter(FilterMessage);

	m_Scale = std::max(0.6f, Application::GetSingleton()->getWindow()->getHeight() / 900.0f);
	ImGuiIO& io = ImGui::GetIO();
	const char* font = "game/stealth/ui/fonts/Teko-SemiBold.ttf";
	m_Font = io.Fonts->AddFontFromFileTTF(font, 30.0f * m_Scale);
	m_TitleFont = io.Fonts->AddFontFromFileTTF(font, 50.0f * m_Scale);
	m_TextFont = io.Fonts->AddFontFromFileTTF(font, 18.0f * m_Scale);

	auto loadTexture = [](const char* path) {
		std::ifstream file(path, std::ios::binary);
		String data((std::istreambuf_iterator<char>(file)), std::istreambuf_iterator<char>());
		return data.empty() ? nullptr : RenderingDevice::GetSingleton()->createTexture(data.data(), data.size());
	};
	m_PanelTexture = loadTexture("game/stealth/ui/img/tex_panel.png");
	m_ChainTexture = loadTexture("game/stealth/ui/img/chain.png");

	sol::table hook = LuaInterpreter::GetSingleton()->getLuaState().create_named_table("Feedback");
	hook["open"] = [this]() { requestOpen(); };
	hook["isOpen"] = [this]() { return isOpen(); };
	hook["crop"] = [this](int x, int y, int width, int height) { m_Crop = { x, y, x + width, y + height }; };
	hook["text"] = [this](const String& text) {
		strncpy_s(m_Text, text.c_str(), _TRUNCATE);
		m_SoftBreaks.clear();
		m_Wrapped = m_Text;
	};
	hook["save"] = [this]() {
		if (!m_IsOpen)
		{
			return String();
		}
		String folder = save();
		close();
		return folder;
	};
	hook["cancel"] = [this]() {
		if (m_IsOpen)
		{
			close();
		}
	};
}

bool Feedback::capture()
{
	RenderingDevice* rendering = RenderingDevice::GetSingleton();
	rendering->setMainRT();
	Microsoft::WRL::ComPtr<ID3D11RenderTargetView> target;
	rendering->getContext()->OMGetRenderTargets(1, target.GetAddressOf(), nullptr);
	if (!target)
	{
		return false;
	}
	Microsoft::WRL::ComPtr<ID3D11Resource> resource;
	target->GetResource(resource.GetAddressOf());
	Microsoft::WRL::ComPtr<ID3D11Texture2D> backBuffer;
	if (FAILED(resource.As(&backBuffer)))
	{
		return false;
	}

	D3D11_TEXTURE2D_DESC desc;
	backBuffer->GetDesc(&desc);
	desc.Usage = D3D11_USAGE_DEFAULT;
	desc.BindFlags = D3D11_BIND_SHADER_RESOURCE;
	desc.CPUAccessFlags = 0;
	desc.MiscFlags = 0;
	if (FAILED(rendering->getDevice()->CreateTexture2D(&desc, nullptr, m_Frame.ReleaseAndGetAddressOf())))
	{
		return false;
	}
	rendering->getContext()->CopyResource(m_Frame.Get(), backBuffer.Get());
	m_FrameSize = { (LONG)desc.Width, (LONG)desc.Height };
	return SUCCEEDED(rendering->getDevice()->CreateShaderResourceView(m_Frame.Get(), nullptr, m_FrameView.ReleaseAndGetAddressOf()));
}

void Feedback::wrap(ImGuiInputTextCallbackData* data)
{
	const String typed(data->Buf, data->BufTextLen);

	// Where the soft breaks are now, going by what stayed the same at either end
	const int oldLength = (int)m_Wrapped.size();
	const int newLength = (int)typed.size();
	const int shortest = std::min(oldLength, newLength);
	int start = 0;
	while (start < shortest && m_Wrapped[start] == typed[start])
	{
		start++;
	}
	int end = 0;
	while (end < shortest - start && m_Wrapped[oldLength - 1 - end] == typed[newLength - 1 - end])
	{
		end++;
	}
	Vector<int> breaks;
	for (int at : m_SoftBreaks)
	{
		if (at < start)
		{
			breaks.push_back(at);
		}
		else if (at >= oldLength - end)
		{
			breaks.push_back(at + newLength - oldLength);
		}
		// Backspace or Delete over a soft break alone means the character beside it
		else if (newLength == oldLength - 1)
		{
			const int target = ImGui::IsKeyDown(ImGui::GetKeyIndex(ImGuiKey_Delete)) ? data->CursorPos : data->CursorPos - 1;
			if (target >= 0 && target < data->BufTextLen)
			{
				data->DeleteChars(target, 1);
				for (int& earlier : breaks)
				{
					earlier -= earlier > target;
				}
			}
		}
	}
	for (int i = (int)breaks.size() - 1; i >= 0; i--)
	{
		if (breaks[i] < data->BufTextLen && data->Buf[breaks[i]] == '\n')
		{
			data->DeleteChars(breaks[i], 1);
		}
	}

	// Greedy wrap: break after the last space which fits, or inside a word too long for a line
	m_SoftBreaks.clear();
	int line = 0;
	int space = -1;
	for (int i = 0; i < data->BufTextLen;)
	{
		const unsigned char c = data->Buf[i];
		if (c == '\n')
		{
			line = ++i;
			space = -1;
			continue;
		}
		const int next = i + (c < 0x80 ? 1 : c < 0xE0 ? 2
		                         : c < 0xF0           ? 3
		                                              : 4);
		if (c != ' ' && i > line && ImGui::CalcTextSize(data->Buf + line, data->Buf + next).x > m_WrapWidth)
		{
			const int at = space >= line ? space + 1 : i;
			data->InsertChars(at, "\n");
			// Full buffer
			if (data->Buf[at] != '\n')
			{
				break;
			}
			m_SoftBreaks.push_back(at);
			line = i = at + 1;
			space = -1;
			continue;
		}
		if (c == ' ')
		{
			space = i;
		}
		i = next;
	}
	m_Wrapped.assign(data->Buf, data->BufTextLen);
}

String Feedback::note() const
{
	String text = m_Text;
	for (int i = (int)m_SoftBreaks.size() - 1; i >= 0; i--)
	{
		if (m_SoftBreaks[i] < (int)text.size() && text[m_SoftBreaks[i]] == '\n')
		{
			text.erase(m_SoftBreaks[i], 1);
		}
	}
	return text;
}

void Feedback::update()
{
	if (m_IsOpen)
	{
		draw();
		return;
	}
	if (!m_IsOpenRequested)
	{
		return;
	}
	m_IsOpenRequested = false;
	// The frame just drawn has nothing of the note on it yet
	if (!capture())
	{
		WARN("Could not take a screenshot for feedback");
		return;
	}

	m_State = "- scenes:";
	for (auto& scene : SceneLoader::GetSingleton()->getRootScene()->getChildren())
	{
		m_State += " " + scene->getFullName();
	}
	m_State += "\n";
	sol::protected_function describe = LuaInterpreter::GetSingleton()->getLuaState()["FeedbackState"];
	if (describe.valid())
	{
		sol::protected_function_result result = describe();
		if (result.valid())
		{
			m_State += result.get<String>();
		}
	}

	m_IsOpen = true;
	m_IsDragging = false;
	m_Frames = 0;
	m_Count++;
	m_Crop = {};
	m_Text[0] = 0;
	m_SoftBreaks.clear();
	m_Wrapped.clear();
	m_WasMouseShown = Window::IsMouseShown();
	m_WasMouseConfined = Window::IsMouseConfined();
	Window::SetMouseShown(true);
	Window::SetMouseConfined(false);
	PauseAudio(true);
	// ImGui holds on to what was typed while it wasn't drawing
	ImGui::GetIO().ClearInputCharacters();
}

void Feedback::close()
{
	m_IsOpen = false;
	m_Frame.Reset();
	m_FrameView.Reset();
	ImGui::GetIO().ClearInputCharacters();
	Window::SetMouseShown(m_WasMouseShown);
	Window::SetMouseConfined(m_WasMouseConfined);
	PauseAudio(false);
}

void Feedback::draw()
{
	RenderingDevice::GetSingleton()->setMainRT();
	ImGui_ImplDX11_NewFrame();
	ImGui_ImplWin32_NewFrame();
	ImGui::NewFrame();

	ImGuiIO& io = ImGui::GetIO();
	const float s = m_Scale;
	const ImVec2 display = io.DisplaySize;
	const ImVec2 toScreen(display.x / m_FrameSize.x, display.y / m_FrameSize.y);
	const ImU32 sand = IM_COL32(201, 169, 122, 255);

	auto framePoint = [&](const ImVec2& point) {
		return POINT { (LONG)std::min(std::max(point.x / toScreen.x, 0.0f), (float)m_FrameSize.x),
			(LONG)std::min(std::max(point.y / toScreen.y, 0.0f), (float)m_FrameSize.y) };
	};
	if (ImGui::IsMouseClicked(0) && !io.WantCaptureMouse && m_Frames > 1)
	{
		m_IsDragging = true;
		m_DragStart = framePoint(io.MousePos);
	}
	if (m_IsDragging)
	{
		const POINT end = framePoint(io.MousePos);
		m_Crop = { std::min(m_DragStart.x, end.x), std::min(m_DragStart.y, end.y), std::max(m_DragStart.x, end.x), std::max(m_DragStart.y, end.y) };
		if (!ImGui::IsMouseDown(0))
		{
			m_IsDragging = false;
			// A click, not a drag: back to the whole frame
			if (m_Crop.right - m_Crop.left < 8 || m_Crop.bottom - m_Crop.top < 8)
			{
				m_Crop = {};
			}
		}
	}

	ImDrawList* back = ImGui::GetBackgroundDrawList();
	back->AddImage(m_FrameView.Get(), ImVec2(0, 0), display);
	if (m_Crop.right > m_Crop.left && m_Crop.bottom > m_Crop.top)
	{
		const ImVec2 a(m_Crop.left * toScreen.x, m_Crop.top * toScreen.y);
		const ImVec2 b(m_Crop.right * toScreen.x, m_Crop.bottom * toScreen.y);
		const ImU32 shade = IM_COL32(3, 3, 4, 170);
		back->AddRectFilled(ImVec2(0, 0), ImVec2(display.x, a.y), shade);
		back->AddRectFilled(ImVec2(0, b.y), display, shade);
		back->AddRectFilled(ImVec2(0, a.y), ImVec2(a.x, b.y), shade);
		back->AddRectFilled(ImVec2(b.x, a.y), ImVec2(display.x, b.y), shade);
		back->AddRect(a, b, sand, 0.0f, ImDrawCornerFlags_All, 2.0f * s);
	}

	ImGui::PushFont(m_Font);
	ImGui::PushStyleVar(ImGuiStyleVar_WindowRounding, 0.0f);
	ImGui::PushStyleVar(ImGuiStyleVar_WindowBorderSize, 2.0f);
	ImGui::PushStyleVar(ImGuiStyleVar_WindowPadding, ImVec2(22 * s, 16 * s));
	ImGui::PushStyleVar(ImGuiStyleVar_FramePadding, ImVec2(12 * s, 5 * s));
	ImGui::PushStyleColor(ImGuiCol_WindowBg, IM_COL32(12, 11, 13, 246));
	ImGui::PushStyleColor(ImGuiCol_Border, IM_COL32(100, 90, 92, 255));
	ImGui::PushStyleColor(ImGuiCol_Text, IM_COL32(236, 230, 218, 255));
	ImGui::PushStyleColor(ImGuiCol_FrameBg, IM_COL32(38, 34, 38, 255));
	ImGui::PushStyleColor(ImGuiCol_Button, IM_COL32(38, 34, 38, 255));
	ImGui::PushStyleColor(ImGuiCol_ButtonHovered, IM_COL32(100, 90, 92, 255));
	ImGui::PushStyleColor(ImGuiCol_ButtonActive, IM_COL32(201, 169, 122, 255));

	const float width = 620 * s;
	ImGui::SetNextWindowPos(ImVec2(display.x - 24 * s, display.y - 24 * s), ImGuiCond_Appearing, ImVec2(1, 1));
	ImGui::SetNextWindowSize(ImVec2(width, 0));
	bool isSaving = false;
	bool isCancelled = false;
	ImGui::Begin("##feedback", nullptr, ImGuiWindowFlags_NoTitleBar | ImGuiWindowFlags_NoResize | ImGuiWindowFlags_NoScrollbar | ImGuiWindowFlags_NoSavedSettings);
	{
		ImDrawList* panel = ImGui::GetWindowDrawList();
		const ImVec2 corner = ImGui::GetWindowPos();
		const ImVec2 size = ImGui::GetWindowSize();
		if (m_PanelTexture)
		{
			panel->AddImage(m_PanelTexture.Get(), corner, ImVec2(corner.x + size.x, corner.y + size.y));
		}
		if (m_ChainTexture)
		{
			panel->AddImage(m_ChainTexture.Get(), ImVec2(corner.x + size.x - 250 * s, corner.y + 12 * s), ImVec2(corner.x + size.x - 16 * s, corner.y + 44 * s));
		}

		ImGui::PushFont(m_TitleFont);
		ImGui::TextUnformatted("// FEEDBACK");
		ImGui::PopFont();
		ImGui::TextColored(ImColor(157, 149, 141), "Drag on the picture to crop. This panel can be moved.");

		if (m_Frames < 2)
		{
			ImGui::SetKeyboardFocusHere();
		}
		ImGui::PushID(m_Count);
		ImGui::PushFont(m_TextFont);
		const ImVec2 box(ImGui::GetContentRegionAvail().x, 170 * s);
		const ImGuiStyle& style = ImGui::GetStyle();
		// Room for the scrollbar and the cursor
		m_WrapWidth = box.x - 2 * style.FramePadding.x - style.ScrollbarSize - 4 * s;
		auto wrapText = [](ImGuiInputTextCallbackData* data) {
			((Feedback*)data->UserData)->wrap(data);
			return 0;
		};
		ImGui::InputTextMultiline("##text", m_Text, sizeof(m_Text), box, ImGuiInputTextFlags_CallbackAlways, wrapText, this);
		ImGui::PopFont();
		ImGui::PopID();

		isSaving = ImGui::Button("Save  (Ctrl+Enter)");
		ImGui::SameLine();
		isCancelled = ImGui::Button("Cancel  (Esc)");
		if (m_Crop.right > m_Crop.left)
		{
			ImGui::SameLine();
			if (ImGui::Button("Whole frame"))
			{
				m_Crop = {};
			}
		}
	}
	ImGui::End();
	ImGui::PopStyleColor(7);
	ImGui::PopStyleVar(4);
	ImGui::PopFont();

	isSaving |= io.KeyCtrl && ImGui::IsKeyPressed(ImGui::GetKeyIndex(ImGuiKey_Enter), false);
	// On release, so that the game never sees Esc held
	isCancelled |= ImGui::IsKeyReleased(ImGui::GetKeyIndex(ImGuiKey_Escape));

	ImGui::Render();
	ImGui_ImplDX11_RenderDrawData(ImGui::GetDrawData());
	m_Frames++;

	if (isSaving)
	{
		save();
		close();
	}
	else if (isCancelled)
	{
		close();
	}
}

String Feedback::save()
{
	SYSTEMTIME now;
	GetLocalTime(&now);
	char stamp[32];
	sprintf_s(stamp, "%04d-%02d-%02d_%02d-%02d-%02d", now.wYear, now.wMonth, now.wDay, now.wHour, now.wMinute, now.wSecond);

	std::error_code error;
	std::filesystem::create_directories("feedback", error);
	String folder = String("feedback/") + stamp;
	for (int i = 2; !std::filesystem::create_directory(folder, error) && !error; i++)
	{
		folder = String("feedback/") + stamp + "_" + std::to_string(i);
	}
	if (error)
	{
		WARN("Could not create " + folder + ": " + error.message());
		return "";
	}

	RenderingDevice* rendering = RenderingDevice::GetSingleton();
	Microsoft::WRL::ComPtr<ID3D11Texture2D> image = m_Frame;
	RECT crop = { std::max(m_Crop.left, 0L), std::max(m_Crop.top, 0L), std::min(m_Crop.right, m_FrameSize.x), std::min(m_Crop.bottom, m_FrameSize.y) };
	const bool isCropped = crop.right > crop.left && crop.bottom > crop.top;
	if (isCropped)
	{
		D3D11_TEXTURE2D_DESC desc;
		m_Frame->GetDesc(&desc);
		desc.Width = crop.right - crop.left;
		desc.Height = crop.bottom - crop.top;
		if (SUCCEEDED(rendering->getDevice()->CreateTexture2D(&desc, nullptr, image.ReleaseAndGetAddressOf())))
		{
			const D3D11_BOX box = { (UINT)crop.left, (UINT)crop.top, 0, (UINT)crop.right, (UINT)crop.bottom, 1 };
			rendering->getContext()->CopySubresourceRegion(image.Get(), 0, 0, 0, 0, m_Frame.Get(), 0, &box);
		}
	}
	// Without alpha, which would make parts of the picture see-through
	const std::wstring path = std::filesystem::path(folder + "/screenshot.png").wstring();
	if (!image || FAILED(DirectX::SaveWICTextureToFile(rendering->getContext(), image.Get(), GUID_ContainerFormatPng, path.c_str(), &GUID_WICPixelFormat24bppBGR)))
	{
		WARN("Could not save the screenshot to " + folder);
	}

	std::ofstream file(folder + "/feedback.md", std::ios::binary);
	file << "# Feedback " << stamp << "\n\n"
	     << note() << "\n\n"
	     << "![screenshot](screenshot.png)\n\n"
	     << "## Game\n\n"
	     << m_State
	     << "- frame: " << m_FrameSize.x << "x" << m_FrameSize.y << "\n"
	     << "- crop: ";
	if (isCropped)
	{
		file << "x " << crop.left << ", y " << crop.top << ", width " << crop.right - crop.left << ", height " << crop.bottom - crop.top << "\n";
	}
	else
	{
		file << "none, whole frame\n";
	}
	if (!file)
	{
		WARN("Could not write " + folder + "/feedback.md");
		return "";
	}
	PRINT("Feedback saved to " + folder);
	return folder;
}
