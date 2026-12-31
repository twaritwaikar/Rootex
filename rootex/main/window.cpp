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

	applyDisplayRequest();

	// Latched once per frame so that every read within a frame agrees
	s_MouseDelta = s_PendingMouseDelta;
	s_PendingMouseDelta = Vector2();
	s_MouseClick = s_PendingMouseClick;
	s_PendingMouseClick = false;
	UpdateMouseCapture();

	return {};
}

void Window::requestDisplayMode(DisplayMode mode, int width, int height)
{
	if (!m_IsEditorWindow)
	{
		m_DisplayRequest = DisplayRequest { mode, width, height };
	}
}

Vector2 Window::getMonitorSize() const
{
	MONITORINFO monitor = { sizeof(MONITORINFO) };
	GetMonitorInfo(MonitorFromWindow(m_WindowHandle, MONITOR_DEFAULTTONEAREST), &monitor);
	return { (float)(monitor.rcMonitor.right - monitor.rcMonitor.left), (float)(monitor.rcMonitor.bottom - monitor.rcMonitor.top) };
}

Vector<Vector2> Window::getDisplayModes() const
{
	// Asked of Windows rather than DXGI: on laptops the rendering adapter often has no output of its own
	MONITORINFOEX monitor = {};
	monitor.cbSize = sizeof(monitor);
	GetMonitorInfo(MonitorFromWindow(m_WindowHandle, MONITOR_DEFAULTTONEAREST), &monitor);

	Vector<Vector2> sizes;
	DEVMODE mode = {};
	mode.dmSize = sizeof(mode);
	for (DWORD i = 0; EnumDisplaySettings(monitor.szDevice, i, &mode); i++)
	{
		const Vector2 size((float)mode.dmPelsWidth, (float)mode.dmPelsHeight);
		if (std::find(sizes.begin(), sizes.end(), size) == sizes.end())
		{
			sizes.push_back(size);
		}
	}
	std::sort(sizes.begin(), sizes.end(), [](const Vector2& a, const Vector2& b) { return a.x < b.x || (a.x == b.x && a.y < b.y); });
	return sizes;
}

void Window::applyDisplayRequest()
{
	if (!m_DisplayRequest)
	{
		return;
	}
	const DisplayRequest request = *m_DisplayRequest;
	m_DisplayRequest.reset();
	m_DisplayMode = request.mode;
	m_DisplayWidth = request.width;
	m_DisplayHeight = request.height;

	RenderingDevice* device = RenderingDevice::GetSingleton();
	if (device->isExclusiveFullscreen())
	{
		device->setScreenState(false);
	}
	m_IsFullscreen = false;

	MONITORINFO monitor = { sizeof(MONITORINFO) };
	GetMonitorInfo(MonitorFromWindow(m_WindowHandle, MONITOR_DEFAULTTONEAREST), &monitor);
	// Test runs must not take the focus from the user
	const bool noFocus = std::getenv("RTX_NO_FOCUS");
	const UINT flags = SWP_FRAMECHANGED | (noFocus ? SWP_NOACTIVATE : 0);
	const DWORD visible = GetWindowLong(m_WindowHandle, GWL_STYLE) & WS_VISIBLE;
	if (IsZoomed(m_WindowHandle) || IsIconic(m_WindowHandle))
	{
		ShowWindow(m_WindowHandle, noFocus ? SW_SHOWNOACTIVATE : SW_RESTORE);
	}

	if (request.mode == DisplayMode::Windowed)
	{
		const DWORD style = WS_CAPTION | WS_BORDER | WS_MINIMIZEBOX | WS_MAXIMIZEBOX | WS_SYSMENU | WS_SIZEBOX;
		SetWindowLong(m_WindowHandle, GWL_STYLE, style | visible);
		const RECT& work = monitor.rcWork;
		RECT frame = { 0, 0, request.width, request.height };
		AdjustWindowRect(&frame, style, FALSE);
		int width = frame.right - frame.left;
		int height = frame.bottom - frame.top;
		int x = work.left + (work.right - work.left - width) / 2;
		// The title bar stays on the screen even when the window is larger than it
		int y = std::max<int>(work.top, work.top + (work.bottom - work.top - height) / 2);
		if (request.width <= 0 || request.height <= 0)
		{
			x = work.left;
			y = work.top;
			width = work.right - work.left;
			height = work.bottom - work.top;
		}
		SetWindowPos(m_WindowHandle, HWND_NOTOPMOST, x, y, width, height, flags);
		if ((request.width <= 0 || request.height <= 0) && !noFocus)
		{
			ShowWindow(m_WindowHandle, SW_MAXIMIZE);
		}
	}
	else
	{
		const RECT& screen = monitor.rcMonitor;
		SetWindowLong(m_WindowHandle, GWL_STYLE, WS_POPUP | visible);
		SetWindowPos(m_WindowHandle, HWND_TOP, screen.left, screen.top, screen.right - screen.left, screen.bottom - screen.top, flags);
		// Where exclusive fullscreen is refused, the borderless window stands in for it
		if (request.mode == DisplayMode::Fullscreen && device->setScreenState(true))
		{
			m_IsFullscreen = true;
			if (request.width > 0 && request.height > 0)
			{
				device->setFullscreenMode(request.width, request.height);
			}
		}
	}

	// The flip model needs new buffers after a change of screen state, even at an unchanged size
	RECT client;
	GetClientRect(m_WindowHandle, &client);
	if (client.right > 0 && client.bottom > 0)
	{
		EventManager::GetSingleton()->call(RootexEvents::WindowResized, Vector2((float)client.right, (float)client.bottom));
	}
}

void Window::SetMouseless(bool mouseless)
{
	s_IsMouseless = mouseless;
	ApplyCursor();
}

void Window::SetMouseShown(bool shown)
{
	if (s_IsMouseShown == shown)
	{
		return;
	}
	s_IsMouseShown = shown;
	UpdateMouseCapture();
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

void Window::SetMouseConfined(bool enabled)
{
	s_IsMouseConfineRequested = enabled;
	UpdateMouseConfinement();
}

void Window::UpdateMouseConfinement()
{
	// capture clips the cursor to a point of its own
	if (IsTestRun() || s_IsMouseCaptured)
	{
		return;
	}
	if (!s_IsMouseConfineRequested || GetForegroundWindow() != s_CaptureWindow || IsIconic(s_CaptureWindow))
	{
		ReleaseMouseConfinement();
		return;
	}

	// Redone every time as the window may have moved or been resized
	RECT clip;
	GetClientRect(s_CaptureWindow, &clip);
	MapWindowPoints(s_CaptureWindow, nullptr, (POINT*)&clip, 2);
	ClipCursor(&clip);
	s_IsMouseClipped = true;
}

void Window::ReleaseMouseConfinement()
{
	if (s_IsMouseClipped)
	{
		s_IsMouseClipped = false;
		ClipCursor(nullptr);
	}
}

void Window::UpdateMouseCapture()
{
	const bool inFront = IsTestRun() || (GetForegroundWindow() == s_CaptureWindow && !IsIconic(s_CaptureWindow));
	if (!s_IsMouseCaptureRequested || s_IsMouseShown || !inFront)
	{
		ReleaseMouse();
		UpdateMouseConfinement();
		return;
	}

	if (!s_IsMouseCaptured)
	{
		s_IsMouseCaptured = true;
		s_IsMouseClipped = false;
		s_PendingMouseDelta = Vector2();
		s_MouseDelta = Vector2();
		s_PendingMouseClick = false;
		s_MouseClick = false;
		s_CapturedSince = GetTickCount64();
		if (!IsTestRun())
		{
			ShowCursor(FALSE);
		}
	}

	if (IsTestRun())
	{
		return;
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
		if (!IsTestRun())
		{
			ClipCursor(nullptr);
			ShowCursor(TRUE);
		}
	}
}

void Window::InjectMouseDelta(float x, float y)
{
	if (IsTestRun() && s_IsMouseCaptured)
	{
		s_PendingMouseDelta += Vector2(x, y);
	}
}

void Window::InjectMouseClick()
{
	if (IsTestRun() && s_IsMouseCaptured)
	{
		s_PendingMouseClick = true;
	}
}

void Window::InjectMouseMove(int x, int y)
{
	if (IsTestRun())
	{
		s_IsInjectingMouse = true;
		SendMessage(s_CaptureWindow, WM_MOUSEMOVE, 0, MAKELPARAM(x, y));
		s_IsInjectingMouse = false;
	}
}

void Window::InjectMouseButton(int x, int y, bool down)
{
	if (IsTestRun())
	{
		s_IsInjectingMouse = true;
		SendMessage(s_CaptureWindow, down ? WM_LBUTTONDOWN : WM_LBUTTONUP, down ? MK_LBUTTON : 0, MAKELPARAM(x, y));
		s_IsInjectingMouse = false;
	}
}

void Window::InjectMouseWheel(int notches)
{
	if (IsTestRun())
	{
		s_IsInjectingMouse = true;
		SendMessage(s_CaptureWindow, WM_MOUSEWHEEL, MAKEWPARAM(0, -notches * WHEEL_DELTA), 0);
		s_IsInjectingMouse = false;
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
	// The user's mouse, passing over a test run's window, is not part of the test
	if (msg >= WM_MOUSEFIRST && msg <= WM_MOUSELAST && !s_IsInjectingMouse && IsTestRun())
	{
		return DefWindowProc(windowHandler, msg, wParam, lParam);
	}

	TrackHeldInput(msg, wParam, lParam);

	// Ahead of ImGui, which sets a cursor of its own
	if (msg == WM_SETCURSOR && LOWORD(lParam) == HTCLIENT && IsMouseBlocked())
	{
		SetCursor(nullptr);
		return TRUE;
	}

	// Read ahead of the blocking below: a captured mouse is the game's, whose cursor stays hidden
	if (msg == WM_LBUTTONDOWN && s_IsMouseCaptured && !IsTestRun() && GetTickCount64() - s_CapturedSince > 150)
	{
		s_PendingMouseClick = true;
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
		if (s_IsMouseCaptured && !IsTestRun())
		{
			AccumulateRawMouseInput(lParam);
		}
		break;
	case WM_MOUSEACTIVATE:
		// The click which brings the window back does nothing else
		if (s_IsMouseless && LOWORD(lParam) == HTCLIENT)
		{
			return MA_ACTIVATEANDEAT;
		}
		break;
	case WM_KILLFOCUS:
		ReleaseMouse();
		ReleaseMouseConfinement();
		ReleaseHeldInput(windowHandler);
		break;
	case WM_ACTIVATE:
		if (LOWORD(wParam) == WA_INACTIVE)
		{
			ReleaseMouse();
			ReleaseMouseConfinement();
			ReleaseHeldInput(windowHandler);
		}
		break;
	case WM_ACTIVATEAPP:
		if (wParam && s_Instance && s_Instance->m_DisplayMode == DisplayMode::Fullscreen)
		{
			s_Instance->requestDisplayMode(DisplayMode::Fullscreen, s_Instance->m_DisplayWidth, s_Instance->m_DisplayHeight);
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
	s_Instance = this;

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
