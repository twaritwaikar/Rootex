#include "splash_window.h"
#include "main/test_window.h"

SplashWindow::SplashWindow(const String& title, const String& icon, const String& image, int width, int height)
{
	WNDCLASSEX windowClass = { 0 };
	LPCSTR className = title.c_str();
	HINSTANCE hInstance = GetModuleHandle(0);
	HANDLE iconRes = LoadImage(0, icon.c_str(), IMAGE_ICON, 0, 0, LR_DEFAULTSIZE | LR_LOADFROMFILE);
	windowClass.cbSize = sizeof(windowClass);
	windowClass.style = CS_OWNDC;
	windowClass.lpfnWndProc = DefWindowProc;
	windowClass.cbWndExtra = 0;
	windowClass.cbClsExtra = 0;
	windowClass.hInstance = hInstance;
	windowClass.hIcon = (HICON)iconRes;
	windowClass.hIconSm = (HICON)iconRes;
	windowClass.hCursor = nullptr;
	windowClass.hbrBackground = nullptr;
	windowClass.lpszClassName = className;
	RegisterClassEx(&windowClass);

	int x = (OS::GetDisplayWidth() - width) / 2;
	int y = (OS::GetDisplayHeight() - height) / 2;

	// Tiled test runs ask for unscaled pixels, so that a small window still has room for the UI
	if (std::getenv("RTX_DPI_AWARE"))
	{
		SetProcessDPIAware();
	}

	const bool noFocus = std::getenv("RTX_NO_FOCUS");
	m_SplashWindow = CreateWindowEx(
	    noFocus ? WS_EX_NOACTIVATE : WS_EX_TOPMOST,
	    className,
	    title.c_str(),
	    WS_POPUP,
	    x,
	    y,
	    width,
	    height,
	    nullptr,
	    nullptr,
	    hInstance,
	    nullptr);
	int testX, testY, testWidth, testHeight;
	if (GetTestWindowRect(testX, testY, testWidth, testHeight))
	{
		PlaceTestWindow(m_SplashWindow, testX + (testWidth - width) / 2, testY + (testHeight - height) / 2, width, height, SWP_NOSIZE);
	}
	ShowWindow(m_SplashWindow, noFocus ? SW_SHOWNA : SW_SHOWNORMAL);

	RECT rect;
	GetClientRect(m_SplashWindow, &rect);
	rect.right = rect.left + width;
	rect.bottom = rect.top + height;
	HDC hdc = GetDC(m_SplashWindow);
	HBRUSH brush = CreatePatternBrush((HBITMAP)LoadImage(NULL, image.c_str(), IMAGE_BITMAP, width, height, LR_DEFAULTSIZE | LR_LOADFROMFILE));
	FillRect(hdc, &rect, brush);
	DeleteObject(brush);
	ReleaseDC(m_SplashWindow, hdc);
}

SplashWindow::~SplashWindow()
{
	DestroyWindow(m_SplashWindow);
}
