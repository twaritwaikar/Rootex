#include "frame_profiler.h"

#include "core/renderer/rendering_device.h"

#include <chrono>
#include <cstdio>
#include <ctime>

namespace
{
constexpr int FRAMES = 8;

struct CpuTime
{
	const char* name;
	/// Milliseconds after the frame began, of the first block under this name
	double start;
	double total;
};

struct GpuQuery
{
	const char* name;
	Microsoft::WRL::ComPtr<ID3D11Query> begin, end;
};

struct Frame
{
	bool pending = false;
	double total = 0.0;
	double clock = 0.0;
	Vector<CpuTime> cpu;
	String values;
	Microsoft::WRL::ComPtr<ID3D11Query> disjoint, begin, end;
	Vector<GpuQuery> gpu;
	unsigned int used = 0;
};

struct Profiler
{
	FILE* file = nullptr;
	Frame frames[FRAMES];
	int current = 0;
	long long last = 0;
	bool open = false;

	Profiler()
	{
		if (const char* path = std::getenv("RTX_PERF"))
		{
			fopen_s(&file, path, "w");
		}
	}
};

Profiler& get()
{
	static Profiler profiler;
	return profiler;
}

long long now()
{
	return std::chrono::duration_cast<std::chrono::nanoseconds>(std::chrono::steady_clock::now().time_since_epoch()).count();
}

Microsoft::WRL::ComPtr<ID3D11Query> createQuery(D3D11_QUERY type)
{
	Microsoft::WRL::ComPtr<ID3D11Query> query;
	const D3D11_QUERY_DESC desc = { type, 0 };
	RenderingDevice::GetSingleton()->getDevice()->CreateQuery(&desc, &query);
	return query;
}

bool readTime(ID3D11Query* query, UINT64& time)
{
	return RenderingDevice::GetSingleton()->getContext()->GetData(query, &time, sizeof(time), 0) == S_OK;
}

void write(Frame& frame)
{
	Profiler& p = get();
	ID3D11DeviceContext* context = RenderingDevice::GetSingleton()->getContext();
	fprintf(p.file, "t=%.3f total=%.3f", frame.clock, frame.total);
	for (auto& time : frame.cpu)
	{
		fprintf(p.file, " cpu:%s=%.3f,%.3f", time.name, time.start, time.total);
	}
	fputs(frame.values.c_str(), p.file);
	D3D11_QUERY_DATA_TIMESTAMP_DISJOINT disjoint = {};
	UINT64 begin, end;
	// A frame which the GPU has not finished FRAMES later is left without GPU times
	if (frame.disjoint && context->GetData(frame.disjoint.Get(), &disjoint, sizeof(disjoint), 0) == S_OK && !disjoint.Disjoint)
	{
		const double scale = 1000.0 / disjoint.Frequency;
		UINT64 first = 0;
		if (readTime(frame.begin.Get(), first) && readTime(frame.end.Get(), end))
		{
			fprintf(p.file, " gpu:frame=0,%.3f", (end - first) * scale);
		}
		for (unsigned int i = 0; i < frame.used; i++)
		{
			if (readTime(frame.gpu[i].begin.Get(), begin) && readTime(frame.gpu[i].end.Get(), end))
			{
				fprintf(p.file, " gpu:%s=%.3f,%.3f", frame.gpu[i].name, (begin - first) * scale, (end - begin) * scale);
			}
		}
	}
	fputc('\n', p.file);
}

void openFrame()
{
	Profiler& p = get();
	Frame& frame = p.frames[p.current];
	if (frame.pending)
	{
		write(frame);
	}
	frame.pending = false;
	frame.cpu.clear();
	frame.values.clear();
	frame.used = 0;
	if (!frame.disjoint)
	{
		frame.disjoint = createQuery(D3D11_QUERY_TIMESTAMP_DISJOINT);
		frame.begin = createQuery(D3D11_QUERY_TIMESTAMP);
		frame.end = createQuery(D3D11_QUERY_TIMESTAMP);
	}
	ID3D11DeviceContext* context = RenderingDevice::GetSingleton()->getContext();
	context->Begin(frame.disjoint.Get());
	context->End(frame.begin.Get());
	p.open = true;
}
}

FrameProfiler::Zone::Zone(const char* name, bool gpu)
{
	Profiler& p = get();
	if (!p.file)
	{
		return;
	}
	m_Name = name;
	if (gpu && p.open)
	{
		Frame& frame = p.frames[p.current];
		if (frame.used == frame.gpu.size())
		{
			frame.gpu.push_back({ name, createQuery(D3D11_QUERY_TIMESTAMP), createQuery(D3D11_QUERY_TIMESTAMP) });
		}
		m_Query = frame.used++;
		frame.gpu[m_Query].name = name;
		RenderingDevice::GetSingleton()->getContext()->End(frame.gpu[m_Query].begin.Get());
	}
	m_Start = now();
}

FrameProfiler::Zone::~Zone()
{
	Profiler& p = get();
	if (!p.file || !m_Name)
	{
		return;
	}
	Frame& frame = p.frames[p.current];
	const double ms = (now() - m_Start) * 1e-6;
	bool found = false;
	for (auto& time : frame.cpu)
	{
		if (time.name == m_Name)
		{
			time.total += ms;
			found = true;
		}
	}
	if (!found)
	{
		frame.cpu.push_back({ m_Name, (m_Start - p.last) * 1e-6, ms });
	}
	if (m_Query >= 0)
	{
		RenderingDevice::GetSingleton()->getContext()->End(frame.gpu[m_Query].end.Get());
	}
}

bool FrameProfiler::isOn()
{
	return get().file != nullptr;
}

void FrameProfiler::value(const char* name, const Vector3& position)
{
	Profiler& p = get();
	if (!p.file)
	{
		return;
	}
	char line[160];
	snprintf(line, sizeof(line), " pos:%s=%.4f,%.4f,%.4f", name, position.x, position.y, position.z);
	String entry = line;
	// Names with spaces would break the line's fields apart
	std::replace(entry.begin() + 1, entry.end(), ' ', '_');
	p.frames[p.current].values += entry;
}

void FrameProfiler::endFrame()
{
	Profiler& p = get();
	if (!p.file)
	{
		return;
	}
	const long long time = now();
	if (p.open)
	{
		Frame& frame = p.frames[p.current];
		ID3D11DeviceContext* context = RenderingDevice::GetSingleton()->getContext();
		context->End(frame.end.Get());
		context->End(frame.disjoint.Get());
		frame.total = (time - p.last) * 1e-6;
		frame.clock = (double)std::clock() / CLOCKS_PER_SEC;
		frame.pending = true;
		p.current = (p.current + 1) % FRAMES;
		if (p.current == 0)
		{
			fflush(p.file);
		}
	}
	p.last = time;
	openFrame();
}
