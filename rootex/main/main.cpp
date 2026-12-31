#include "common/common.h"

#include "app/application.h"

#include "LinearMath/btAlignedAllocator.h"

#include <cstdio>
#include <cstdlib>
#include <malloc.h>
#include <new>

/// Says so and quits. Must not allocate, so no String and no logger
static void ReportOutOfMemory(const char* who, size_t bytes)
{
	char message[256];
	std::snprintf(message, sizeof(message), "Out of memory: %s could not get %llu bytes.\nClose other programs or lower the resolution and start again.", who, (unsigned long long)bytes);
	std::fprintf(stderr, "ERROR: %s\n", message);
	std::fflush(stderr);
	MessageBoxA(nullptr, message, "Rootex", MB_OK | MB_ICONERROR | MB_TASKMODAL);
	std::_Exit(EXIT_FAILURE);
}

/// Bullet writes through whatever it gets back without looking
static void* BulletAllocate(size_t size, int alignment)
{
	void* memory = _aligned_malloc(size, (size_t)alignment);
	if (!memory && size)
	{
		ReportOutOfMemory("physics", size);
	}
	return memory;
}

static void BulletFree(void* memory)
{
	_aligned_free(memory);
}

static void OnNewFailed()
{
	// operator new does not say how much was asked for
	ReportOutOfMemory("the game", 0);
}

int main()
{
	std::set_new_handler(OnNewFailed);
	btAlignedAllocSetCustomAligned(BulletAllocate, BulletFree);

	Ref<Application> app = CreateRootexApplication();
	OS::Print(app->getAppTitle() + " is now starting. " + OS::GetBuildType() + " build (" + OS::GetBuildDate() + " | " + OS::GetBuildTime() + ")");
	app->run();
	app->end();
	OS::Print(app->getAppTitle() + " is now safely exiting");

	return 0;
}
