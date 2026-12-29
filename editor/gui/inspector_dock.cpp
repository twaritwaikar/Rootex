#include "inspector_dock.h"

#include "entity.h"
#include "framework/scene_loader.h"
#include "framework/component.h"
#include "script/script.h"
#include "editor/editor_system.h"
#include "utility/imgui_helpers.h"
#include "framework/systems/pause_system.h"

#include "imgui.h"
#include "imgui_stdlib.h"

InspectorDock* InspectorDock::s_Singleton = nullptr;

static bool IsEditorScene(const Scene* scene)
{
	return scene->getName() == "EditorCamera" || scene->getName() == "EditorGrid";
}

/// The root and the editor's own scenes, or anything containing them, cannot be duplicated or deleted.
static bool IsProtectedScene(Scene* scene)
{
	if (scene->getID() == ROOT_SCENE_ID || IsEditorScene(scene))
	{
		return true;
	}
	for (auto& child : scene->getChildren())
	{
		if (IsProtectedScene(child.get()))
		{
			return true;
		}
	}
	return false;
}

Variant InspectorDock::openScene(const Event* event)
{
	m_OpenedScene = Extract<Scene*>(event->getData());
	m_OpenedSceneID = m_OpenedScene->getID();
	m_OpenedSceneName = m_OpenedScene->getName();
	m_IsNameBeingEdited = false;
	return true;
}

Variant InspectorDock::closeScene(const Event* event)
{
	m_OpenedScene = nullptr;
	m_OpenedSceneID = 0;
	m_OpenedSceneName = "";
	m_IsNameBeingEdited = false;
	return true;
}

bool InspectorDock::validateOpenedScene()
{
	if (!m_OpenedScene)
	{
		return false;
	}

	// Check membership before dereferencing: the scene may already have been destroyed.
	const Vector<Scene*>& scenes = Scene::FindAllScenes();
	if (std::find(scenes.begin(), scenes.end(), m_OpenedScene) == scenes.end() || m_OpenedScene->getID() != m_OpenedSceneID)
	{
		closeScene(nullptr);
		return false;
	}
	return true;
}

void InspectorDock::duplicateScene(Scene* scene)
{
	if (IsProtectedScene(scene))
	{
		return;
	}

	SceneID sceneID = scene->getID();
	EventManager::GetSingleton()->defer([=]() {
		Scene* source = Scene::FindSceneByID(sceneID);
		if (!source || !source->getParent())
		{
			return;
		}

		JSON::json sceneData = source->getJSON();
		sceneData["name"] = source->getName() + " Copy";
		Scene::AssignNewIDs(sceneData);

		if (Ptr<Scene> copiedScene = Scene::Create(sceneData, false))
		{
			Scene* copiedScenePtr = copiedScene.get();
			if (source->getParent()->addChild(copiedScene))
			{
				// Same as a scene load. Scripts are set up again because components didn't exist the first time.
				copiedScenePtr->onLoad();
				EventManager::GetSingleton()->call(EditorEvents::EditorOpenScene, copiedScenePtr);
			}
		}
		else
		{
			WARN("Could not duplicate the selected scene");
		}
	});
}

void InspectorDock::deleteScene(Scene* scene)
{
	if (IsProtectedScene(scene))
	{
		return;
	}

	SceneID sceneID = scene->getID();
	EventManager::GetSingleton()->defer([=]() {
		if (Scene* toDelete = Scene::FindSceneByID(sceneID))
		{
			EventManager::GetSingleton()->call(RootexEvents::DeleteScene, toDelete);
		}
	});
	closeScene(nullptr);
}

void InspectorDock::handleSceneShortcuts()
{
	if (!ImGui::IsWindowFocused(ImGuiFocusedFlags_RootAndChildWindows) || ImGui::GetIO().WantTextInput || !validateOpenedScene())
	{
		return;
	}

	if (ImGui::GetIO().KeyCtrl && ImGui::IsKeyPressed('D', false))
	{
		duplicateScene(m_OpenedScene);
	}
	else if (ImGui::IsKeyPressed(ImGui::GetKeyIndex(ImGuiKey_Delete), false))
	{
		deleteScene(m_OpenedScene);
	}
}

InspectorDock::InspectorDock()
{
	m_Binder.bind(EditorEvents::EditorOpenScene, this, &InspectorDock::openScene);
	m_Binder.bind(EditorEvents::EditorSceneIsClosing, this, &InspectorDock::closeScene);
	m_Binder.bind(EditorEvents::EditorReset, this, &InspectorDock::closeScene);

	if (!s_Singleton)
	{
		s_Singleton = this;
	}
	else
	{
		WARN("Multiple Editor Inspector docks are active");
	}
}

void InspectorDock::drawSceneActions(Scene* scene)
{
	if (!validateOpenedScene())
	{
		EventManager::GetSingleton()->call(EditorEvents::EditorOpenScene, scene);
	}
	if (scene != SceneLoader::GetSingleton()->getRootScene())
	{
		if (ImGui::MenuItem("Reimport"))
		{
			scene->reimport();
		}

		Entity& entity = scene->getEntity();

		if (ImGui::BeginMenu("Edit Components"))
		{
			static String searchString;
			ImGui::SetNextItemWidth(ImGui::GetContentRegionAvailWidth());
			ImGui::SetItemDefaultFocus();
			ImGui::InputText("##SearchComponent", &searchString);

			static bool isSorted = false;
			static Vector<String> components = {};

			if (!(isSorted))
			{
				for (const auto& [componentName, componentData] : ECSFactory::s_ComponentSets)
				{
					components.push_back(componentName);
				}
				std::sort(components.begin(), components.end());
				isSorted = true;
			}
			for (const auto& componentName : components)
			{
				auto& componentData = ECSFactory::s_ComponentSets[componentName];
				bool shouldMatch = false;
				for (int i = 0; i < componentName.size(); i++)
				{
					shouldMatch |= componentName.compare(i, searchString.size(), searchString) == 0;
				}

				if (shouldMatch)
				{
					bool isAddedAlready = entity.getComponentFromID(componentData->getID()) != nullptr;
					if (ImGui::Checkbox(componentData->getName().c_str(), &isAddedAlready))
					{
						if (isAddedAlready)
						{
							if (ECSFactory::AddDefaultComponent(entity, componentData->getID()))
							{
								PRINT("Added " + componentData->getName() + " to " + entity.getFullName());
							}
						}
						else
						{
							if (entity.removeComponent(componentData->getID()))
							{
								PRINT("Removed " + componentData->getName() + " from " + entity.getFullName());
							}
						}
					}
					ImGui::SameLine();
					ImGui::TextColored(EditorSystem::GetSingleton()->getSuccessColor(), "%s", componentData->getCategory().c_str());
				}
			}

			ImGui::EndMenu();
		}
		if (ImGui::MenuItem("Setup"))
		{
			PANIC(entity.onAllComponentsAdded() == false, "Could not setup entity: " + entity.getFullName());
		}

		ImGui::Separator();

		if (ImGui::MenuItem("Add Empty Scene"))
		{
			Ptr<Scene> childScene = Scene::CreateEmpty();
			Scene* childScenePtr = childScene.get();
			scene->addChild(childScene);
			EventManager::GetSingleton()->call(EditorEvents::EditorOpenScene, childScenePtr);
		}

		if (!IsProtectedScene(scene))
		{
			if (ImGui::Selectable("Duplicate Scene"))
			{
				duplicateScene(scene);
			}
			if (ImGui::Selectable("Delete Scene"))
			{
				deleteScene(scene);
			}
		}
	}
	else
	{
		if (PauseSystem::GetSingleton()->getIsPausingEnabled())
		{
			if (ImGui::MenuItem("Remove Pause Scene"))
			{
				PauseSystem::GetSingleton()->setIsPausingEnabled(false);
			}
		}
		else
		{
			if (ImGui::MenuItem("Add Pause Scene"))
			{
				PauseSystem::GetSingleton()->setIsPausingEnabled(true);
			}
		}
	}
}

void InspectorDock::drawOpenedScene()
{
	const bool isExternal = m_OpenedScene->getImportStyle() == Scene::ImportStyle::External;

	if (m_IsNameBeingEdited)
	{
		if (ImGui::InputText("Scene Name", &m_OpenedSceneName, ImGuiInputTextFlags_EnterReturnsTrue | ImGuiInputTextFlags_AutoSelectAll))
		{
			if (!Scene::isReservedName(m_OpenedSceneName))
			{
				m_OpenedScene->setName(m_OpenedSceneName);
			}
			m_IsNameBeingEdited = false;
		}
		if (!ImGui::IsItemHovered() && ImGui::IsMouseClicked(ImGuiMouseButton_Left))
		{
			m_IsNameBeingEdited = false;
		}
	}
	else
	{
		EditorSystem::GetSingleton()->pushBoldFont();
		ImGui::TreeNodeEx((m_OpenedScene->getFullName() + " " + (isExternal ? ICON_ROOTEX_EXTERNAL_LINK : "")).c_str(), ImGuiTreeNodeFlags_CollapsingHeader | ImGuiTreeNodeFlags_Leaf | ImGuiTreeNodeFlags_Selected);
		if (ImGui::IsItemClicked(ImGuiMouseButton_Left) && !IsEditorScene(m_OpenedScene))
		{
			m_IsNameBeingEdited = true;
		}
		EditorSystem::GetSingleton()->popFont();

		if (isExternal)
		{
			ImGui::TextColored(EditorSystem::GetSingleton()->getLinkColor(), "%s", ("Imported from " + m_OpenedScene->getScenePath()).c_str());
		}
	}

	ImGui::SetNextItemWidth(ImGui::GetContentRegionAvailWidth());
	if (ImGui::BeginCombo("##SceneActions", "Select an action"))
	{
		drawSceneActions(m_OpenedScene);
		ImGui::EndCombo();
	}
	// The scene may have been deleted by an action above.
	if (!validateOpenedScene())
	{
		return;
	}

	if (ImGui::Button("Add Child Scene From File"))
	{
		if (Optional<String> result = OS::SelectFile("Scene(*.scene.json)\0*.scene.json\0", "game/assets/scenes/"))
		{
			m_OpenedScene->addChild(Scene::CreateFromFile(*result));
		}
	}
	ImGui::SameLine();
	if (ImGui::Button("Save Scene to File"))
	{
		if (Optional<String> result = OS::SaveSelectFile("Scene(*.scene.json)\0*.scene.json\0", "game/assets/scenes/"))
		{
			if (!SceneLoader::GetSingleton()->saveSceneAtFile(m_OpenedScene, *result + ".scene.json"))
			{
				WARN("Could not save selected scene to file: " + *result);
			}
		}
	}
	ImGui::Checkbox("Stop Scene during Pause", &m_OpenedScene->getIsScenePaused());

	ImGui::Separator();

	Entity& entity = m_OpenedScene->getEntity();

	entity.draw();
	// Setting a script runs Lua, which can remove scenes.
	if (!validateOpenedScene())
	{
		return;
	}

	EditorSystem::GetSingleton()->pushBoldFont();
	if (ImGui::BeginTabBar("Components", ImGuiTabBarFlags_AutoSelectNewTabs | ImGuiTabBarFlags_NoCloseWithMiddleMouseButton | ImGuiTabBarFlags_FittingPolicyMask_))
	{
		ImGui::PushStyleColor(ImGuiCol_Text, (const ImVec4&)EditorSystem::GetSingleton()->getNormalColor());
		for (auto& [componentID, component] : entity.getAllComponents())
		{
			if (ImGui::BeginTabItem(component->getName(), nullptr, ImGuiTabItemFlags_NoCloseWithMiddleMouseButton))
			{
				EditorSystem::GetSingleton()->pushRegularFont();
				component->draw();
				EditorSystem::GetSingleton()->popFont();
				ImGui::EndTabItem();
			}
		}
		ImGui::PopStyleColor();
		ImGui::EndTabBar();
	}
	EditorSystem::GetSingleton()->popFont();
}

void InspectorDock::draw(float deltaMilliseconds)
{
	ZoneScoped;
	if (m_InspectorSettings.m_IsActive)
	{
		if (ImGui::Begin("Inspector"))
		{
			if (validateOpenedScene())
			{
				const bool isExternal = m_OpenedScene->getImportStyle() == Scene::ImportStyle::External;
				if (isExternal)
				{
					ImGui::PushStyleColor(ImGuiCol_Header, (ImVec4)EditorSystem::GetSingleton()->getLinkColor());
				}

				drawOpenedScene();

				if (isExternal)
				{
					ImGui::PopStyleColor();
				}
			}
		}
		ImGui::End();
	}
}
