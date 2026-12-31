#pragma once

#include <cstdlib>
#include <optional>
#include <windows.h>
#include "core/event_manager.h"

#include "common/common.h"

enum class DisplayMode
{
	Windowed,
	/// A window without a frame which covers the monitor
	Borderless,
	/// Takes over the monitor and may change its resolution
	Fullscreen
};

/// Handles window creation.
class Window
{
	EventBinder<Window> m_Binder;

	// Static because WindowsProc is, and messages arrive before the instance is reachable
	static inline HWND s_CaptureWindow = nullptr;
	static inline Window* s_Instance = nullptr;
	static inline bool s_IsMouseCaptureRequested = false;
	static inline bool s_IsMouseCaptured = false;
	static inline Vector2 s_PendingMouseDelta;
	static inline Vector2 s_MouseDelta;
	static inline bool s_PendingMouseClick = false;
	static inline bool s_MouseClick = false;
	static inline ULONGLONG s_CapturedSince = 0;
	static inline bool s_IsMouseless = false;
	static inline bool s_IsMouseShown = false;
	static inline bool s_IsMouseConfineRequested = false;
	static inline bool s_IsMouseClipped = false;
	static inline bool s_IsInjectingMouse = false;

	static bool IsMouseBlocked() { return s_IsMouseless && !s_IsMouseShown; }
	/// A test run (RTX_NO_FOCUS): it must leave the user's mouse alone
	static bool IsTestRun() { return std::getenv("RTX_NO_FOCUS"); }
	static void ApplyCursor();
	static void UpdateMouseCapture();
	static void UpdateMouseConfinement();
	static void ReleaseMouse();
	static void ReleaseMouseConfinement();
	static void AccumulateRawMouseInput(LPARAM lParam);

	/// Keys and mouse buttons which went down here and have not come up yet. Keys keep the lParam of the press
	static inline HashMap<WPARAM, LPARAM> s_HeldKeys;
	static inline bool s_HeldButtons[3] = {};

	static void TrackHeldInput(UINT msg, WPARAM wParam, LPARAM lParam);
	/// Releases whatever is held, as the releases go to another window once focus is lost
	static void ReleaseHeldInput(HWND window);

protected:
	int m_Width;
	int m_Height;
	bool m_IsEditorWindow;
	bool m_IsFullscreen;

	struct DisplayRequest
	{
		DisplayMode mode;
		int width;
		int height;
	};
	std::optional<DisplayRequest> m_DisplayRequest;
	DisplayMode m_DisplayMode = DisplayMode::Windowed;
	int m_DisplayWidth = 0;
	int m_DisplayHeight = 0;
	void applyDisplayRequest();

	WNDCLASSEX m_WindowClass = { 0 };
	LPCSTR m_ClassName;
	HINSTANCE m_AppInstance;
	HWND m_WindowHandle;

	/// Wraps DefWindowProc function.
	static LRESULT CALLBACK WindowsProc(HWND windowHandler, UINT msg, WPARAM wParam, LPARAM lParam);
	Variant quitWindow(const Event* event);
	Variant quitEditorWindow(const Event* event);
	Variant windowResized(const Event* event);

public:
	/// Returns true to keep a message from the game's UI and input
	typedef bool (*MessageFilter)(UINT msg, WPARAM wParam, LPARAM lParam);

private:
	static inline MessageFilter s_MessageFilter = nullptr;

public:
	static void SetMessageFilter(MessageFilter filter) { s_MessageFilter = filter; }
	static bool IsMouseCaptureRequested() { return s_IsMouseCaptureRequested; }
	/// For a game which says itself when there is a pointer: no cursor over the window, and no mouse
	/// messages for the UI and input, except while SetMouseShown asks for them. A click which gives the
	/// window its focus back is then swallowed. The cursor is never locked or clipped by this:
	/// SetMouseCaptured and SetMouseConfined do that.
	static void SetMouseless(bool mouseless);
	static bool IsMouseless() { return s_IsMouseless; }
	static void SetMouseShown(bool shown);
	static bool IsMouseShown() { return s_IsMouseShown; }
	/// Keeps a visible cursor inside the client area while the window is in the foreground. In a test run
	/// the cursor is left alone and only the request is kept.
	static void SetMouseConfined(bool enabled);
	static bool IsMouseConfined() { return s_IsMouseConfineRequested; }

	Window(int xOffset, int yOffset, int width, int height, const String& title, bool isEditor, bool fullScreen, const String& icon);
	Window(const Window&) = delete;
	Window& operator=(const Window&) = delete;
	~Window() = default;

	/// Hide the cursor and lock it to the client area centre while the window is in the foreground, and
	/// SetMouseShown doesn't ask for it. In a test run the cursor is left alone and only injected movement counts.
	static void SetMouseCaptured(bool enabled);
	static bool IsMouseCaptured() { return s_IsMouseCaptured; }
	/// Raw mouse movement of the current frame, zero when the mouse is not captured.
	static Vector2 GetMouseDelta() { return s_IsMouseCaptured ? s_MouseDelta : Vector2(); }
	/// Stands in for the mouse in a test run: counts as movement in the next frame, if captured
	static void InjectMouseDelta(float x, float y);
	/// The left button went down in the current frame while the mouse was captured. A click just as the
	/// mouse is taken, such as the one which gives the window its focus back, doesn't count
	static bool WasMouseClicked() { return s_IsMouseCaptured && s_MouseClick; }
	/// Stands in for a left click in a test run: seen in the next frame, if captured
	static void InjectMouseClick();
	/// Stand in for the pointer in a test run, which ignores the real one: goes through the same handling as
	/// a real message. x, y are client pixels.
	static void InjectMouseMove(int x, int y);
	static void InjectMouseButton(int x, int y, bool down);
	/// Turns the wheel in a test run; down is positive
	static void InjectMouseWheel(int notches);

	void show();
	std::optional<int> processMessages();

	void swapBuffers();

	void applyDefaultViewport();
	/// Clips or blocks the cursor beyond the specified rectangle.
	void clipCursor(RECT clip);
	/// Reset cursor clips and allow free cursor movement.
	void resetClipCursor();
	void showCursor(bool enabled);
	void clearMain(const Color& color);
	void clearOffScreen(const Color& color);

	/// Takes effect before the next frame, on the monitor which shows the window. A windowed size of 0 is a
	/// maximised window; borderless ignores the size. The editor's window is left alone
	void requestDisplayMode(DisplayMode mode, int width, int height);
	/// Size of the monitor which shows the window
	Vector2 getMonitorSize() const;
	/// Distinct sizes of the modes of that monitor, smallest first
	Vector<Vector2> getDisplayModes() const;

	Variant toggleFullscreen(const Event* event);
	Variant getScreenState(const Event* event) { return m_IsFullscreen; };

	int getWidth() const;
	int getHeight() const;
	int getTitleBarHeight() const;
	HWND getWindowHandle();

	void setWindowTitle(String title);
	void setWindowSize(const Vector2& newSize);
};
