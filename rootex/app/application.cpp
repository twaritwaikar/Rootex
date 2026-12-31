#include "application.h"

#include "core/audio/layered_audio.h"

#include "framework/scene_loader.h"
#include "framework/ecs_factory.h"
#include "core/resource_loader.h"
#include "core/resource_files/lua_text_resource_file.h"
#include "core/input/input_manager.h"
#include "script/interpreter.h"

#include "systems/attachment_system.h"
#include "systems/audio_system.h"
#include "systems/physics_system.h"
#include "systems/input_system.h"
#include "systems/ui_system.h"
#include "systems/render_ui_system.h"
#include "systems/render_system.h"
#include "systems/particle_system.h"
#include "systems/post_process_system.h"
#include "systems/vfx_system.h"
#include "systems/script_system.h"
#include "systems/transform_animation_system.h"
#include "systems/trigger_system.h"
#include "systems/player_system.h"

#include "core/renderer/frame_profiler.h"
#include "core/renderer/post_processor.h"

#include "Tracy/Tracy.hpp"

Application* Application::s_Singleton = nullptr;

/// Waits until a frame's worth of time has passed since the last one was let through
static void limitFrameRate(int framesPerSecond)
{
	using Clock = std::chrono::steady_clock;
	static Clock::time_point due = Clock::now();
	if (framesPerSecond <= 0)
	{
		return;
	}

	// The default timer only wakes every 15 ms. The flag is CREATE_WAITABLE_TIMER_HIGH_RESOLUTION
	static const HANDLE timer = CreateWaitableTimerExW(nullptr, nullptr, 0x00000002, TIMER_ALL_ACCESS);
	const Clock::duration frame = std::chrono::duration_cast<Clock::duration>(std::chrono::duration<double>(1.0 / framesPerSecond));
	// A slow frame is not made up for by rushing the ones after it
	due = std::max(due + frame, Clock::now() - frame);

	const long long wait = std::chrono::duration_cast<std::chrono::nanoseconds>(due - Clock::now()).count() / 100 - 5000;
	if (timer && wait > 0)
	{
		LARGE_INTEGER relative;
		relative.QuadPart = -wait;
		SetWaitableTimer(timer, &relative, 0, nullptr, nullptr, FALSE);
		WaitForSingleObject(timer, INFINITE);
	}
	while (Clock::now() < due)
	{
		YieldProcessor();
	}
}

String Application::getSaveSlotPath(int slot)
{
	return OS::GetAbsoluteSaveGameFolder(getAppTitle()) + "/save_" + std::to_string(slot) + ".json";
}

Application* Application::GetSingleton()
{
	return s_Singleton;
}

Application::Application(const String& appTitle, const String& settingsFile)
    : m_ApplicationTitle(appTitle)
{
	if (!s_Singleton)
	{
		s_Singleton = this;
	}
	else
	{
		ERR("More than one Rootex applications are active");
	}

	if (!OS::Initialize())
	{
		ERR("Application OS was not initialized");
	}

	if (!OS::CreateDirectoryAbsoluteName(OS::GetAbsoluteSaveGameFolder(getAppTitle())))
	{
		WARN("Could not create save slots folder");
	}

	m_ApplicationSettings.reset(new ApplicationSettings(ResourceLoader::CreateTextResourceFile(settingsFile)));

	const JSON::json& splashSettings = m_ApplicationSettings->getJSON()["splash"];
	// Without this Windows stretches the game's window on scaled displays, which blurs everything.
	// The UI is then scaled by the same factor itself, to keep the size it is designed at
	float uiScale = 1.0f;
	if (!m_ApplicationSettings->getJSON()["window"]["isEditor"])
	{
		const bool isTestWindow = std::getenv("RTX_DPI_AWARE");
		SetProcessDPIAware();
		if (!isTestWindow)
		{
			HDC screen = GetDC(nullptr);
			uiScale = GetDeviceCaps(screen, LOGPIXELSX) / 96.0f;
			ReleaseDC(nullptr, screen);
		}
	}
	m_SplashWindow.reset(new SplashWindow(
	    splashSettings["title"],
	    splashSettings["icon"],
	    splashSettings["image"],
	    splashSettings["width"],
	    splashSettings["height"]));

	PANIC(!OS::ElevateThreadPriority(), "Could not elevate main thread priority");
	PRINT("Current main thread priority: " + std::to_string(OS::GetCurrentThreadPriority()));

	ECSFactory::Initialize();

	JSON::json& systemsSettings = m_ApplicationSettings->getJSON()["systems"];
	LuaInterpreter::GetSingleton();

	JSON::json windowJSON = m_ApplicationSettings->getJSON()["window"];
	m_Window.reset(new Window(
	    windowJSON["x"],
	    windowJSON["y"],
	    OS::GetDisplayWidth(),
	    OS::GetDisplayHeight(),
	    windowJSON["title"],
	    windowJSON["isEditor"],
	    windowJSON["fullScreen"],
	    windowJSON["icon"]));
	JSON::json& inputSystemSettings = systemsSettings["InputSystem"];
	inputSystemSettings["width"] = m_Window->getWidth();
	inputSystemSettings["height"] = m_Window->getHeight();
	InputSystem::GetSingleton()->initialize(inputSystemSettings);

	ResourceLoader::Initialize();
	PhysicsSystem::GetSingleton()->initialize(systemsSettings["PhysicsSystem"]);
	TriggerSystem::GetSingleton();

	JSON::json& uiSystemSettings = systemsSettings["UISystem"];
	uiSystemSettings["width"] = m_Window->getWidth();
	uiSystemSettings["height"] = m_Window->getHeight();
	uiSystemSettings["scale"] = uiScale;
	UISystem::GetSingleton()->initialize(uiSystemSettings);

	RenderUISystem::GetSingleton();
	RenderSystem::GetSingleton();
	ParticleSystem::GetSingleton()->initialize(systemsSettings["ParticleSystem"]);
	// Before post processing, so effects are processed with the scene
	VfxSystem::GetSingleton();
	PostProcessSystem::GetSingleton();

	TransformAnimationSystem::GetSingleton();
	AnimationSystem::GetSingleton();
	AttachmentSystem::GetSingleton();

	ScriptSystem::GetSingleton();

	if (!AudioSystem::GetSingleton()->initialize(systemsSettings["AudioSystem"]))
	{
		ERR("Audio System was not initialized");
	}

	PlayerSystem::GetSingleton();

	auto&& postInitialize = m_ApplicationSettings->find("postInitialize");
	if (postInitialize != m_ApplicationSettings->end())
	{
		try
		{
			LuaInterpreter::GetSingleton()->getLuaState().script_file(*postInitialize);
		}
		catch (std::exception e)
		{
			ERR("Error during post initialization: " + e.what());
		}
	}

	m_Window->show();
}

Application::~Application()
{
	SceneLoader::GetSingleton()->destroyAllScenes();
	LayeredAudio::StopAll();
	AudioSystem::GetSingleton()->shutDown();
	UISystem::GetSingleton()->shutDown();
	ResourceLoader::Destroy();
}

void Application::run()
{
	while (!m_Window->processMessages())
	{
		m_FrameTimer.reset();

		const bool suspended = isSuspended();
		if (suspended)
		{
			m_SuspendedMs += m_FrameTimer.getLastFrameTime();
		}
		else
		{
			for (auto& systems : System::GetSystems())
			{
				for (auto& system : systems)
				{
					if (system->isActive())
					{
						// Names live as long as their systems
						static HashMap<System*, String> names;
						String& name = names[system];
						if (name.empty())
						{
							name = system->getName();
						}
						FrameProfiler::Zone zone(name.c_str(), true);
						system->update(m_DeltaMultiplier * m_FrameTimer.getLastFrameTime());
					}
				}
			}
		}

		process(m_FrameTimer.getLastFrameTime());

		if (!suspended)
		{
			FrameProfiler::Zone zone("DeferredEvents");
			EventManager::GetSingleton()->dispatchDeferred();
		}

		{
			FrameProfiler::Zone zone("Present");
			m_Window->swapBuffers();
		}
		{
			FrameProfiler::Zone zone("FrameCap");
			limitFrameRate(GraphicsSettings::Get().frameCap);
		}
		FrameProfiler::endFrame();
		FrameMark;
	}

	EventManager::GetSingleton()->call(RootexEvents::ApplicationExit);
}

void Application::process(float deltaMilliseconds)
{
	// Unused process function, meaning app doesn't need
	// extra logic running every frame apart from the systems running
}

void Application::end()
{
}

void Application::createSaveSlot(int slot)
{
	String slotPath = getSaveSlotPath(slot);
	if (OS::CreateFileNameAbsolute(slotPath))
	{
		PRINT("Created save:" + slotPath);
	}
	else
	{
		WARN("Could not create save: " + slotPath);
	}

	OS::SaveFileAbsolute(slotPath, "{}", 3);
}

bool Application::loadSave(int slot)
{
	String savePath = getSaveSlotPath(slot);
	if (!OS::IsExistsAbsolute(savePath))
	{
		PRINT("Save slot doesn't exist. Creating new one at slot " + std::to_string(slot) + ": " + savePath);
		createSaveSlot(slot);
	}

	try
	{
		m_CurrentSaveData = JSON::json::parse(OS::LoadFileContents(savePath));
		m_CurrentSaveSlot = slot;
	}
	catch (std::exception e)
	{
		ERR("Could not load save slot" + std::to_string(slot) + " " + e.what());
		return false;
	}
	return true;
}

JSON::json& Application::getSaveData()
{
	return m_CurrentSaveData;
}

bool Application::saveSlot()
{
	String saveSlotContents = m_CurrentSaveData.dump(4);
	return OS::SaveFileAbsolute(getSaveSlotPath(m_CurrentSaveSlot), saveSlotContents.c_str(), saveSlotContents.size());
}

Vector<FilePath> Application::getLibrariesPaths()
{
	return OS::GetDirectoriesInDirectory("rootex/vendor/");
}

void Application::destroySplashWindow()
{
	m_SplashWindow.reset();
}
