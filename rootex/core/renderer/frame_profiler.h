#pragma once

#include "common/common.h"

/// Per frame CPU and GPU times, written as one line a frame to the file named by the RTX_PERF
/// environment variable. Does nothing without it.
namespace FrameProfiler
{
/// Times a block of work, on the CPU and, with gpu, between two GPU timestamps. Blocks may nest and
/// repeat in a frame: their times add up under the name
class Zone
{
	int m_Query = -1;
	const char* m_Name = nullptr;
	long long m_Start = 0;

public:
	Zone(const char* name, bool gpu = false);
	~Zone();
};

bool isOn();
/// A position to keep with this frame
void value(const char* name, const Vector3& position);

/// Called once a frame, after the frame was presented
void endFrame();
}
