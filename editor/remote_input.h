#pragma once

#include "common/common.h"

/// Drives the editor UI from a command file, so that automation can work in the editor window
/// without taking the user's mouse, keyboard or focus. Only active when RTX_UI_REMOTE names the file.
///
/// One command per line, run in order as lines are appended: move x y, click x y, rclick x y, dblclick x y,
/// drag x1 y1 x2 y2, wheel x y ticks, key [ctrl+|shift+]name, text anything, wait frames.
/// Once all of them have run, the number of lines done is written to <file>.ack
namespace RemoteInput
{
/// Call after the platform backend's NewFrame and before ImGui::NewFrame
void Apply();
}
