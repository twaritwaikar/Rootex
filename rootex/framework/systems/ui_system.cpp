#include "ui_system.h"

#include "app/application.h"
#include "core/ui/input_interface.h"
#include "core/ui/rootex_decorator.h"

#undef interface
#include "RmlUi/Core.h"
#include "RmlUi/Debugger.h"
#include "RmlUi/Lua.h"
#include "LottiePlugin.h"
#define interface __STRUCT__

double CustomSystemInterface::GetElapsedTime()
{
	// Time suspended is left out, so that UI animations carry on where they stopped
	return (Application::GetSingleton()->getAppTimer().getTimeMs() - Application::GetSingleton()->getSuspendedMs()) * MS_TO_S;
}

bool CustomSystemInterface::LogMessage(Rml::Log::Type type, const String& message)
{
	switch (type)
	{
	case Rml::Log::LT_ERROR:
		OS::PrintError(message);
		return false;
		break;
	case Rml::Log::LT_ASSERT:
		OS::Print(message);
		return false;
		break;
	case Rml::Log::LT_WARNING:
		OS::PrintWarning(message);
		break;
	case Rml::Log::LT_INFO:
		OS::Print(message);
		break;
	default:
		break;
	}

	return true;
}

UISystem::UISystem()
    : System("UISystem", UpdateOrder::UI, true)
    , m_Context(nullptr)
{
	m_Binder.bind(RootexEvents::UISystemEnableDebugger, this, &UISystem::enableDebugger);
	m_Binder.bind(RootexEvents::UISystemDisableDebugger, this, &UISystem::disableDebugger);
	m_Binder.bind(RootexEvents::WindowResized, this, &UISystem::windowResized);
}

Variant UISystem::windowResized(const Event* event)
{
	// Documents are laid out against the context, so it has to follow the window
	if (m_Context)
	{
		const Vector2& newSize = Extract<Vector2>(event->getData());
		m_Context->SetDimensions(Rml::Vector2i(newSize.x / m_Scale, newSize.y / m_Scale));
	}
	return true;
}

Variant UISystem::enableDebugger(const Event* event)
{
	setDebugger(true);
	return true;
}

Variant UISystem::disableDebugger(const Event* event)
{
	setDebugger(false);
	return true;
}

UISystem* UISystem::GetSingleton()
{
	static UISystem singleton;
	return &singleton;
}

void UISystem::loadFont(const String& path)
{
	if (!Rml::LoadFontFace(path))
	{
		ERR("Could not load font through RmlUi: " + path);
	}
}

Rml::ElementDocument* UISystem::loadDocument(const String& path)
{
	Rml::ElementDocument* document = m_Context->LoadDocument(path);
	if (document)
	{
		PRINT("Loaded document: " + document->GetSourceURL());
		document->Show();
	}
	else
	{
		WARN("Could not load document: " + path);
	}
	return document;
}

void UISystem::unloadDocument(Rml::ElementDocument*& document)
{
	PRINT("Queued for unloading: " + document->GetSourceURL());
	m_Context->UnloadDocument(document);
	document = nullptr;
}

bool UISystem::initialize(const JSON::json& systemData)
{
	m_RmlSystemInterface.reset(new CustomSystemInterface());
	m_Scale = systemData.value("scale", 1.0f);
	const int width = (int)(systemData["width"].get<float>() / m_Scale);
	const int height = (int)(systemData["height"].get<float>() / m_Scale);
	m_RmlRenderInterface.reset(new CustomRenderInterface(width, height, m_Scale));

	Rml::SetSystemInterface(m_RmlSystemInterface.get());
	Rml::SetRenderInterface(m_RmlRenderInterface.get());

	if (!Rml::Initialise())
	{
		ERR("Could not initialize RmlUi UI rendering library");
		return false;
	}

	m_FlipbookInstancer.reset(new FlipbookDecoratorInstancer());
	Rml::Factory::RegisterDecoratorInstancer("flipbook", m_FlipbookInstancer.get());

	Rml::Lua::Initialise(LuaInterpreter::GetSingleton()->getLuaState().lua_state());
	Rml::Lottie::Initialise();

	loadFont("rootex/assets/fonts/Lato-Regular.ttf");

	m_Context = Rml::CreateContext("default", Rml::Vector2i(width, height));

	Rml::Debugger::Initialise(m_Context);

	InputInterface::GetSingleton()->initialise();
	InputInterface::GetSingleton()->setContext(m_Context);
	InputInterface::GetSingleton()->m_ScaleX = 1.0f / m_Scale;
	InputInterface::GetSingleton()->m_ScaleY = 1.0f / m_Scale;

	return true;
}

void UISystem::update(float deltaMilliseconds)
{
	ZoneScoped;
	m_Context->Update();

	RootexDecorator::UpdateAll(deltaMilliseconds * MS_TO_S);

	RenderingDevice::GetSingleton()->setAlphaBS();
	RenderingDevice::GetSingleton()->setTemporaryUIRS();
	m_Context->Render();
}

void UISystem::shutDown()
{
	Rml::Shutdown();
}

void UISystem::setDebugger(bool enabled)
{
	Rml::Debugger::SetVisible(enabled);
}

void UISystem::draw()
{
	System::draw();

	ImGui::Text("Press F8 in game for UI debugger");
	static bool debugger = false;
	if (ImGui::Checkbox("Debugger", &debugger))
	{
		setDebugger(debugger);
	}

	bool enabled = InputInterface::GetSingleton()->m_IsEnabled;
	if (ImGui::Checkbox("Take Inputs", &enabled))
	{
		InputInterface::GetSingleton()->m_IsEnabled = enabled;
	}
}
