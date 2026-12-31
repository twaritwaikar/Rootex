#pragma once

#include "common/common.h"

#include <d3d11.h>

/// F9 feedback: freezes the game, takes a note over the frame (whole or cropped) and saves both to
/// feedback/<date_time>/ in the working directory
class Feedback
{
	bool m_IsOpen = false;
	bool m_IsOpenRequested = false;
	bool m_WasMouseShown = false;
	bool m_WasMouseConfined = false;
	bool m_IsDragging = false;
	/// Times opened: each note gets its own text box, as ImGui keeps what was in one
	int m_Count = 0;
	/// Frames drawn since it was opened
	int m_Frames = 0;

	Microsoft::WRL::ComPtr<ID3D11Texture2D> m_Frame;
	Microsoft::WRL::ComPtr<ID3D11ShaderResourceView> m_FrameView;
	Microsoft::WRL::ComPtr<ID3D11ShaderResourceView> m_PanelTexture;
	Microsoft::WRL::ComPtr<ID3D11ShaderResourceView> m_ChainTexture;
	struct ImFont* m_Font = nullptr;
	struct ImFont* m_TitleFont = nullptr;
	struct ImFont* m_TextFont = nullptr;
	float m_Scale = 1.0f;

	/// In pixels of the frame, empty for the whole frame
	RECT m_Crop = {};
	POINT m_DragStart = {};
	POINT m_FrameSize = {};
	String m_State;
	char m_Text[4096] = {};
	/// The text box has no word wrap of its own, so breaks are put into m_Text: these are where
	Vector<int> m_SoftBreaks;
	/// m_Text as last wrapped, to follow the soft breaks through the next edit
	String m_Wrapped;
	float m_WrapWidth = 0.0f;

	bool capture();
	void wrap(struct ImGuiInputTextCallbackData* data);
	/// m_Text without the breaks added by wrapping
	String note() const;
	void close();
	void draw();
	/// Returns the folder written to, empty if it failed
	String save();

public:
	/// Call after ImGui is set up and before its first frame
	void initialize();
	/// Call once a frame, after the game has drawn
	void update();
	bool isOpen() const { return m_IsOpen; }
	void requestOpen() { m_IsOpenRequested = true; }
};
