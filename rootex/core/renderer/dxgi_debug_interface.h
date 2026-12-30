#pragma once

#include <dxgidebug.h>
#include <vector>

#include "common.h"

class DxgiDebugInterface
{
	unsigned long long next = 0u;
	Microsoft::WRL::ComPtr<IDXGIInfoQueue> m_DxgiInfoQueue;

	DxgiDebugInterface();
	DxgiDebugInterface(const DxgiDebugInterface&) = delete;
	DxgiDebugInterface& operator=(const DxgiDebugInterface&) = delete;
	~DxgiDebugInterface();

public:
	static DxgiDebugInterface* GetSingleton();

	void set() noexcept;
	/// Logs a failed HRESULT, along with any DirectX messages queued since set()
	void getMessages(HRESULT result, String file, String func) const;
};

/// Used to get DIrectX errors/warnings from its debug interface
#define GFX_ERR_CHECK(hr)                                                                   \
	do                                                                                      \
	{                                                                                       \
		DxgiDebugInterface::GetSingleton()->set();                                          \
		const HRESULT gfxResult = (hr);                                                     \
		if (FAILED(gfxResult))                                                              \
		{                                                                                   \
			DxgiDebugInterface::GetSingleton()->getMessages(gfxResult, __FILE__, __func__); \
		}                                                                                   \
	} while (0)
