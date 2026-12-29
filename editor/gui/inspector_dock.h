#pragma once

#include "event_manager.h"
#include "framework/ecs_factory.h"
#include "framework/component.h"

class InspectorDock
{
	EventBinder<InspectorDock> m_Binder;

public:
	struct InspectorSettings
	{
		bool m_IsActive = true;
	};

private:
	static InspectorDock* s_Singleton;
	constexpr static unsigned int s_InputTextBufferSize = 256;

	InspectorSettings m_InspectorSettings;
	Scene* m_OpenedScene = nullptr;
	SceneID m_OpenedSceneID = 0;
	String m_OpenedSceneName;
	bool m_IsNameBeingEdited;

	Variant openScene(const Event* event);
	/// Clears the opened scene if it has been destroyed. Returns true if a live scene is opened.
	bool validateOpenedScene();
	void drawOpenedScene();

public:
	static InspectorDock* GetSingleton() { return s_Singleton; };

	Variant closeScene(const Event* event);

	InspectorDock();
	InspectorDock(InspectorDock&) = delete;
	~InspectorDock() = default;

	void draw(float deltaMilliseconds);

	void drawSceneActions(Scene* scene);
	void duplicateScene(Scene* scene);
	void deleteScene(Scene* scene);
	/// Duplicate and delete key shortcuts for the currently focused window.
	void handleSceneShortcuts();
	Scene* getOpenedScene() { return validateOpenedScene() ? m_OpenedScene : nullptr; }
	InspectorSettings& getSettings() { return m_InspectorSettings; }
	void setActive(bool enabled) { m_InspectorSettings.m_IsActive = enabled; }
};
