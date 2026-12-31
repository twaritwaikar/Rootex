#include "game_application.h"

#include "core/input/input_manager.h"
#include "core/resource_loader.h"
#include "framework/scene_loader.h"
#include "framework/systems/audio_system.h"
#include "framework/systems/render_system.h"
#include "framework/systems/render_ui_system.h"
#include "framework/systems/ui_system.h"
#include "framework/systems/physics_system.h"
#include "main/window.h"
#include "framework/systems/transform_animation_system.h"
#include "script/interpreter.h"
#include "systems/debug_system.h"
#include "systems/input_system.h"

#include "systems/game_render_system.h"

Ref<Application> CreateRootexApplication()
{
	return Ref<Application>(new GameApplication());
}

Optional<String> GameApplication::getSceneNameFromCommandLine()
{
	for (int i = 1; i < __argc; i++)
	{
		String argument = __argv[i];
		std::replace(argument.begin(), argument.end(), '\\', '/');

		const String extension = ".scene.json";
		if (argument.size() > extension.size() && argument.compare(argument.size() - extension.size(), extension.size(), extension) == 0)
		{
			return argument;
		}
	}
	return {};
}

void GameApplication::loadTestScript()
{
	const char* path = std::getenv("RTX_TEST_SCRIPT");
	if (!path)
	{
		return;
	}

	// The script gets its own environment, so its update() doesn't clash with other globals
	sol::state& lua = LuaInterpreter::GetSingleton()->getLuaState();
	sol::environment environment(lua, sol::create, lua.globals());
	sol::protected_function_result result = lua.safe_script_file(path, environment, sol::script_pass_on_error);
	if (!result.valid())
	{
		sol::error error = result;
		ERR("Could not run test script: " + String(error.what()));
		return;
	}

	sol::object update = environment.raw_get<sol::object>("update");
	if (update.is<sol::function>())
	{
		m_TestUpdate = update.as<sol::protected_function>();
		PRINT("Running test script: " + String(path));
	}
}

void GameApplication::process(float deltaMilliseconds)
{
	if (m_TestUpdate.valid())
	{
		sol::protected_function_result result = m_TestUpdate(deltaMilliseconds);
		if (!result.valid())
		{
			sol::error error = result;
			ERR("Test script stopped: " + String(error.what()));
			m_TestUpdate = sol::protected_function();
		}
	}

	// Last, so that the screenshot is of the finished frame
	m_Feedback.update();
}

Variant GameApplication::onExitEvent(const Event* event)
{
	PostQuitMessage(0);
	return true;
}

GameApplication::GameApplication()
    : Application("RootexGame", "game/game.app.json")
{
	Optional<String> scenePath = getSceneNameFromCommandLine();

	if (scenePath)
	{
		SceneLoader::GetSingleton()->loadScene(*scenePath, {});
	}
	else
	{
		String sceneName = m_ApplicationSettings->getJSON()["startScene"];
		if (!Scene::isReservedName(sceneName))
		{
			SceneLoader::GetSingleton()->loadScene(sceneName, {});
		}
	}

	// The game's scripts say when there is a pointer (scripts/mouse.lua), as do feedback (F9) and the debug panel
	Window::SetMouseless(true);
	GameRenderSystem::GetSingleton()->initialize({});
	DebugSystem::GetSingleton()->initialize(m_ApplicationSettings->getJSON()["systems"]["DebugSystem"]);
	InputSystem::GetSingleton()->flushSchemes();
	InputSystem::GetSingleton()->loadSchemes(m_ApplicationSettings->getJSON()["systems"]["InputSystem"]["inputSchemes"]);
	InputSystem::GetSingleton()->pushScheme(m_ApplicationSettings->getJSON()["systems"]["InputSystem"]["startScheme"]);
	m_Feedback.initialize();
	loadTestScript();
	destroySplashWindow();
}
