#include "dxgi_debug_interface.h"
#include <dxgidebug.h>

//TODO- Remove this pragma and see for an alternative of the library load in constructor
#pragma comment(lib, "dxguid.lib")

DxgiDebugInterface::DxgiDebugInterface()
{
	typedef HRESULT(WINAPI * DXGIGetDebugInterface)(REFIID, void**);

	DXGIGetDebugInterface dxgiGetDebugInterface = nullptr;
	const HMODULE hModDxgiDebug = LoadLibraryEx("dxgidebug.dll", nullptr, LOAD_LIBRARY_SEARCH_SYSTEM32);
	if (hModDxgiDebug != nullptr)
	{
		dxgiGetDebugInterface = reinterpret_cast<DXGIGetDebugInterface>(
		    reinterpret_cast<void*>(GetProcAddress(hModDxgiDebug, "DXGIGetDebugInterface")));
	}

	if (dxgiGetDebugInterface == nullptr
	    || FAILED(dxgiGetDebugInterface(__uuidof(IDXGIInfoQueue), reinterpret_cast<void**>(m_DxgiInfoQueue.ReleaseAndGetAddressOf()))))
	{
		m_DxgiInfoQueue.Reset();
		WARN("DXGI debug interface unavailable. It comes with Graphics Tools, an optional Windows feature. Only detailed DirectX messages are lost.");
	}
}

DxgiDebugInterface::~DxgiDebugInterface()
{
}

DxgiDebugInterface* DxgiDebugInterface::GetSingleton()
{
	static DxgiDebugInterface singleton;
	return &singleton;
}

void DxgiDebugInterface::set() noexcept
{
	if (!m_DxgiInfoQueue)
	{
		return;
	}
	next = m_DxgiInfoQueue->GetNumStoredMessages(DXGI_DEBUG_ALL);
}

void DxgiDebugInterface::getMessages(HRESULT result, String file, String func) const
{
	StringStream message;
	message << "DirectX call failed with HRESULT 0x" << std::hex << std::uppercase << static_cast<unsigned long>(result);
	ERR_CUSTOM(file, func, message.str());

	if (!m_DxgiInfoQueue)
	{
		return;
	}

	const unsigned int end = m_DxgiInfoQueue->GetNumStoredMessages(DXGI_DEBUG_ALL);
	for (auto i = next; i < end; i++)
	{
		SIZE_T messageLength = 0;
		//TODO- below 2 GetMessage call returns an HRESULT, validate it to see if an error is raised
		m_DxgiInfoQueue->GetMessage(DXGI_DEBUG_ALL, i, nullptr, &messageLength);
		auto bytes = std::make_unique<byte[]>(messageLength);
		auto pMessage = reinterpret_cast<DXGI_INFO_QUEUE_MESSAGE*>(bytes.get());
		m_DxgiInfoQueue->GetMessage(DXGI_DEBUG_ALL, i, pMessage, &messageLength);
		ERR_CUSTOM(file, func, pMessage->pDescription);
	}
}
