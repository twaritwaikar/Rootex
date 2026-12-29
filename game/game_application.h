#pragma once

#include "rootex/app/application.h"
#include "framework/systems/script_system.h"

/// Application that runs when game is run without the editor
class GameApplication : public Application
{
	/// update() of the RTX_TEST_SCRIPT Lua file, unset in normal runs
	sol::protected_function m_TestUpdate;

	Optional<String> getSceneNameFromCommandLine();
	void loadTestScript();
	Variant onExitEvent(const Event* event);

public:
	GameApplication();
	GameApplication(GameApplication&) = delete;
	~GameApplication() = default;

	void process(float deltaMilliseconds) override;
};
