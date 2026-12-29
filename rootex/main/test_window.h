#pragma once

#include <windows.h>
#include <cstdio>
#include <cstdlib>

/// Test runs set RTX_WINDOW=x,y,w,h (physical pixels) to choose where windows appear.
inline bool GetTestWindowRect(int& x, int& y, int& width, int& height)
{
	const char* value = std::getenv("RTX_WINDOW");
	return value && std::sscanf(value, "%d,%d,%d,%d", &x, &y, &width, &height) == 4 && width > 0 && height > 0;
}

/// Moves a still hidden window in physical pixels, without changing the DPI awareness of the window itself.
inline void PlaceTestWindow(HWND window, int x, int y, int width, int height, UINT flags = 0)
{
	// Looked up at runtime since the engine targets an older Windows version. -4 is per monitor aware.
	typedef HANDLE(WINAPI * SetAwareness)(HANDLE);
	SetAwareness setAwareness = (SetAwareness)GetProcAddress(GetModuleHandleA("user32.dll"), "SetThreadDpiAwarenessContext");
	HANDLE previous = setAwareness ? setAwareness((HANDLE)-4) : nullptr;
	SetWindowPos(window, nullptr, x, y, width, height, SWP_NOZORDER | SWP_NOACTIVATE | flags);
	if (previous)
	{
		setAwareness(previous);
	}
}
