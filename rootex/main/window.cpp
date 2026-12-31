#include "main/window.h"
#include "main/test_window.h"

#include "core/event_manager.h"
#include "core/ui/input_interface.h"
#include "input/input_manager.h"
#include "renderer/rendering_device.h"

#include "editor/editor_events.h"

#include "vendor/ImGUI/imgui.h"
#include "vendor/ImGUI/imgui_impl_dx11.h"
#include "vendor/ImGUI/imgui_impl_win32.h"
#include "Tracy/Tracy.hpp"

void Window::show()
{
	// Test runs set RTX_NO_FOCUS so that the window doesn't take focus or the mouse from the user
	ShowWindow(m_WindowHandle, std::getenv("RTX_NO_FOCUS") ? SW_SHOWNA : SW_SHOW);
}

std::optional<int> Window::processMessages()
{
	ZoneScoped;

	MSG msg;
	while (PeekMessage(&msg, nullptr, 0, 0, PM_REMOVE)) //non-blocking message retrieval
	{
		ZoneNamedN(windowPeek, "Window Msg Peek", true);
		switch (msg.message)
		{
		case WM_QUIT:
			return (int)msg.wParam;
		}
		TranslateMessage(&msg);
		DispatchMessage(&msg);
	}

	// Latched once per frame so that every read within a frame agrees
	s_MouseDelta = s_PendingMouseDelta;
	s_PendingMouseDelta = Vector2();
	UpdateMouseCapture();

	return {};
}

void Window::SetMouseless(bool mouseless)
{
	s_IsMouseless = mouseless;
	ApplyCursor();
}

void Window::SetMouseShown(bool shown)
{
	s_IsMouseShown = shown;
	ApplyCursor();
}

void Window::ApplyCursor()
{
	// the shape otherwise changes only when the mouse next moves
	POINT cursor;
	RECT client;
	if (!s_CaptureWindow || GetForegroundWindow() != s_CaptureWindow || !GetCursorPos(&cursor))
	{
		return;
	}
	ScreenToClient(s_CaptureWindow, &cursor);
	GetClientRect(s_CaptureWindow, &client);
	if (PtInRect(&client, cursor))
	{
		SetCursor(IsMouseBlocked() ? nullptr : LoadCursor(nullptr, IDC_ARROW));
	}
}

void Window::SetMouseCaptured(bool enabled)
{
	s_IsMouseCaptureRequested = enabled;
	UpdateMouseCapture();
}

void Window::UpdateMouseCapture()
{
	if (!s_IsMouseCaptureRequested || GetForegroundWindow() != s_CaptureWindow || IsIconic(s_CaptureWindow))
	{
		ReleaseMouse();
		return;
	}

	if (!s_IsMouseCaptured)
	{
		s_IsMouseCaptured = true;
		s_PendingMouseDelta = Vector2();
		s_MouseDelta = Vector2();
		ShowCursor(FALSE);
	}

	// Redone every time as the window may have moved or been resized
	RECT clientRect;
	GetClientRect(s_CaptureWindow, &clientRect);
	POINT centre = { (clientRect.left + clientRect.right) / 2, (clientRect.top + clientRect.bottom) / 2 };
	ClientToScreen(s_CaptureWindow, &centre);
	RECT clip = { centre.x, centre.y, centre.x + 1, centre.y + 1 };
	SetCursorPos(centre.x, centre.y);
	ClipCursor(&clip);
}

void Window::ReleaseMouse()
{
	// ShowCursor is a counter, so only undo a hide which actually happened
	if (s_IsMouseCaptured)
	{
		s_IsMouseCaptured = false;
		ClipCursor(nullptr);
		ShowCursor(TRUE);
	}
}

void Window::AccumulateRawMouseInput(LPARAM lParam)
{
	RAWINPUT input;
	UINT size = sizeof(input);
	if (GetRawInputData((HRAWINPUT)lParam, RID_INPUT, &input, &size, sizeof(RAWINPUTHEADER)) == (UINT)-1)
	{
		return;
	}

	if (input.header.dwType == RIM_TYPEMOUSE && !(input.data.mouse.usFlags & MOUSE_MOVE_ABSOLUTE))
	{
		s_PendingMouseDelta.x += input.data.mouse.lLastX;
		s_PendingMouseDelta.y += input.data.mouse.lLastY;
	}
}

void Window::TrackHeldInput(UINT msg, WPARAM wParam, LPARAM lParam)
{
	switch (msg)
	{
	case WM_KEYDOWN:
	case WM_SYSKEYDOWN:
		s_HeldKeys[wParam] = lParam;
		break;
	case WM_KEYUP:
	case WM_SYSKEYUP:
		s_HeldKeys.erase(wParam);
		break;
	case WM_LBUTTONDOWN:
	case WM_LBUTTONUP:
		s_HeldButtons[0] = msg == WM_LBUTTONDOWN;
		break;
	case WM_RBUTTONDOWN:
	case WM_RBUTTONUP:
		s_HeldButtons[1] = msg == WM_RBUTTONDOWN;
		break;
	case WM_MBUTTONDOWN:
	case WM_MBUTTONUP:
		s_HeldButtons[2] = msg == WM_MBUTTONDOWN;
		break;
	}
}

void Window::ReleaseHeldInput(HWND window)
{
	if (!s_HeldKeys.empty())
	{
		// Shift releases are told apart by the key state, which would still say held
		BYTE state[256];
		if (GetKeyboardState(state))
		{
			for (int key : { VK_SHIFT, VK_LSHIFT, VK_RSHIFT, VK_CONTROL, VK_LCONTROL, VK_RCONTROL, VK_MENU, VK_LMENU, VK_RMENU })
			{
				state[key] &= ~0x80;
			}
			SetKeyboardState(state);
		}
	}

	// Sent like real releases so that ImGui, the game's UI and its input all see them
	const HashMap<WPARAM, LPARAM> keys = s_HeldKeys;
	for (auto& [key, lParam] : keys)
	{
		SendMessage(window, WM_KEYUP, key, lParam | (1u << 30) | (1u << 31));
	}
	const UINT buttonUps[3] = { WM_LBUTTONUP, WM_RBUTTONUP, WM_MBUTTONUP };
	for (int i = 0; i < 3; i++)
	{
		if (s_HeldButtons[i])
		{
			POINT cursor;
			GetCursorPos(&cursor);
			ScreenToClient(window, &cursor);
			SendMessage(window, buttonUps[i], 0, MAKELPARAM(cursor.x, cursor.y));
		}
	}
}

void Window::applyDefaultViewport()
{
	D3D11_VIEWPORT vp;
	vp.Width = m_Width;
	vp.Height = m_Height;
	vp.MinDepth = 0;
	vp.MaxDepth = 1;
	vp.TopLeftX = 0;
	vp.TopLeftY = 0;

	RenderingDevice::GetSingleton()->setViewport(&vp);
}

void Window::swapBuffers()
{
	ZoneScoped;
	RenderingDevice::GetSingleton()->swapBuffers();
}

void Window::clipCursor(RECT clip)
{
	ClipCursor(&clip);
}

void Window::resetClipCursor()
{
	ClipCursor(nullptr);
}

void Window::showCursor(bool enabled)
{
	ShowCursor(enabled);
}

void Window::clearMain(const Color& color)
{
	RenderingDevice::GetSingleton()->clearMainRT(color.x, color.y, color.z, color.w);
	RenderingDevice::GetSingleton()->clearDSV();
}

void Window::clearOffScreen(const Color& color)
{
	RenderingDevice::GetSingleton()->clearOffScreenRT(color.x, color.y, color.z, color.w);
	RenderingDevice::GetSingleton()->clearDSV();
}

Variant Window::toggleFullscreen(const Event* event)
{
	m_IsFullscreen = !m_IsFullscreen;
	RenderingDevice::GetSingleton()->setScreenState(m_IsFullscreen);
	return true;
}

void Window::setWindowTitle(String title)
{
	SetWindowText(m_WindowHandle, title.c_str());
}

void Window::setWindowSize(const Vector2& newSize)
{
	m_Width = newSize.x;
	m_Height = newSize.y;
}

int Window::getWidth() const
{
	return m_Width;
}

int Window::getHeight() const
{
	return m_Height;
}

int Window::getTitleBarHeight() const
{
	RECT clientRect;
	GetClientRect(m_WindowHandle, &clientRect);
	int clientHeight = clientRect.bottom - clientRect.top;
	return m_Height - clientHeight;
}

extern IMGUI_IMPL_API LRESULT ImGui_ImplWin32_WndProcHandler(HWND hWnd, UINT msg, WPARAM wParam, LPARAM lParam);

LRESULT CALLBACK Window::WindowsProc(HWND windowHandler, UINT msg, WPARAM wParam, LPARAM lParam)
{
	TrackHeldInput(msg, wParam, lParam);

	// Ahead of ImGui, which sets a cursor of its own
	if (msg == WM_SETCURSOR && LOWORD(lParam) == HTCLIENT && IsMouseBlocked())
	{
		SetCursor(nullptr);
		return TRUE;
	}

	if (ImGui_ImplWin32_WndProcHandler(windowHandler, msg, wParam, lParam))
	{
		return true;
	}
	switch (msg)
	{
	case WM_CLOSE:
		EventManager::GetSingleton()->call(RootexEvents::QuitWindowRequest);
		return 0;
	case WM_DESTROY:
		PostQuitMessage(0);
		return 0;
	case WM_SIZE:
	{
		Vector2 size = { (float)LOWORD(lParam), (float)HIWORD(lParam) };
		if (size.x > 0.0f && size.y > 0.0f)
		{
			EventManager::GetSingleton()->call(RootexEvents::WindowResized, size);
		}
	}
	break;
	case WM_INPUT:
		if (s_IsMouseCaptured)
		{
			AccumulateRawMouseInput(lParam);
		}
		break;
	case WM_KILLFOCUS:
		ReleaseMouse();
		ReleaseHeldInput(windowHandler);
		break;
	case WM_ACTIVATE:
		if (LOWORD(wParam) == WA_INACTIVE)
		{
			ReleaseMouse();
			ReleaseHeldInput(windowHandler);
		}
		break;
	case WM_SYSCOMMAND:
		// Alt on its own, as left over from Alt+Tab, would open the window menu: its modal loop stops
		// the game while the cursor is still hidden and clipped
		if ((wParam & 0xFFF0) == SC_KEYMENU)
		{
			return 0;
		}
		break;
	}

	if (s_MessageFilter && s_MessageFilter(msg, wParam, lParam))
	{
		return DefWindowProc(windowHandler, msg, wParam, lParam);
	}

	// Button releases still pass, so that nothing stays pressed
	const bool isButtonUp = msg == WM_LBUTTONUP || msg == WM_RBUTTONUP || msg == WM_MBUTTONUP;
	if (msg >= WM_MOUSEFIRST && msg <= WM_MOUSELAST && !isButtonUp && IsMouseBlocked())
	{
		return DefWindowProc(windowHandler, msg, wParam, lParam);
	}

	InputInterface::GetSingleton()->processWindowsEvent(msg, wParam, lParam);
	InputManager::GetSingleton()->forwardMessage({ windowHandler, msg, wParam, lParam });

	return DefWindowProc(windowHandler, msg, wParam, lParam);
}

Window::Window(int xOffset, int yOffset, int width, int height, const String& title, bool isEditor, bool fullScreen, const String& icon)
    : m_Width(width)
    , m_Height(height)
{
	m_Binder.bind(RootexEvents::QuitWindowRequest, this, &Window::quitWindow);
	m_Binder.bind(RootexEvents::QuitEditorWindow, this, &Window::quitEditorWindow);
	m_Binder.bind(RootexEvents::WindowToggleFullscreen, this, &Window::toggleFullscreen);
	m_Binder.bind(RootexEvents::WindowGetScreenState, this, &Window::getScreenState);
	m_Binder.bind(RootexEvents::WindowResized, this, &Window::windowResized);

	WNDCLASSEX windowClass = { 0 };
	LPCSTR className = title.c_str();
	HINSTANCE hInstance = GetModuleHandle(0);
	HANDLE iconRes = LoadImage(0, icon.c_str(), IMAGE_ICON, 0, 0, LR_DEFAULTSIZE | LR_LOADFROMFILE);
	windowClass.cbSize = sizeof(windowClass);
	windowClass.style = CS_OWNDC;
	windowClass.lpfnWndProc = WindowsProc;
	windowClass.cbWndExtra = 0;
	windowClass.cbClsExtra = 0;
	windowClass.hInstance = hInstance;
	windowClass.hIcon = (HICON)iconRes;
	windowClass.hIconSm = (HICON)iconRes;
	windowClass.hCursor = nullptr;
	windowClass.hbrBackground = nullptr;
	windowClass.lpszClassName = className;
	RegisterClassEx(&windowClass);
	m_IsEditorWindow = isEditor;

	int testX, testY, testWidth, testHeight;
	const bool isTestWindow = GetTestWindowRect(testX, testY, testWidth, testHeight);
	const DWORD maximize = isTestWindow ? 0 : WS_MAXIMIZE;

	m_WindowHandle = CreateWindowEx(
	    0,
	    className,
	    title.c_str(),
	    WS_CAPTION | WS_BORDER | maximize | WS_MINIMIZEBOX | WS_MAXIMIZEBOX | WS_SYSMENU | WS_SIZEBOX,
	    xOffset,
	    yOffset,
	    width,
	    height,
	    nullptr,
	    nullptr,
	    hInstance,
	    nullptr);

	if (isTestWindow)
	{
		PlaceTestWindow(m_WindowHandle, testX, testY, testWidth, testHeight);
		RECT testClient;
		GetClientRect(m_WindowHandle, &testClient);
		m_Width = testClient.right - testClient.left;
		m_Height = testClient.bottom - testClient.top;
	}

	s_CaptureWindow = m_WindowHandle;

	// Generic desktop mouse, delivered as WM_INPUT to whichever window has focus
	RAWINPUTDEVICE rawMouse = { 0x01, 0x02, 0, nullptr };
	if (!RegisterRawInputDevices(&rawMouse, 1, sizeof(rawMouse)))
	{
		WARN("Could not register raw mouse input");
	}

	RECT clientRect;
	GetClientRect(m_WindowHandle, &clientRect);
	int rWidth = clientRect.right - clientRect.left;
	int rHeight = clientRect.bottom - clientRect.top;
	RenderingDevice::GetSingleton()->initialize(m_WindowHandle, rWidth, rHeight);

	applyDefaultViewport();
	m_IsFullscreen = false;
	if (fullScreen)
	{
		EventManager::GetSingleton()->deferredCall(RootexEvents::WindowToggleFullscreen);
	}
}

Variant Window::quitWindow(const Event* event)
{
	if (m_IsEditorWindow)
	{
		EventManager::GetSingleton()->call(EditorEvents::EditorSaveBeforeQuit);
	}
	else
	{
		PostQuitMessage(0);
	}
	return true;
}

Variant Window::quitEditorWindow(const Event* event)
{
	DestroyWindow(getWindowHandle());
	return true;
}

Variant Window::windowResized(const Event* event)
{
	const Vector2& newSize = Extract<Vector2>(event->getData());
	setWindowSize(newSize);
	applyDefaultViewport();
	return true;
}

HWND Window::getWindowHandle()
{
	return m_WindowHandle;
}
