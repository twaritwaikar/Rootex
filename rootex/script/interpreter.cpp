#include "interpreter.h"
#include "core/resource_loader.h"
#include "core/sequencer/lua_sequencer.h"

#include "common/common.h"

#include "application.h"
#include "core/renderer/post_processor.h"

#include "scene.h"
#include "scene_loader.h"
#include "ecs_factory.h"
#include "system.h"
#include "script.h"
#include "systems/vfx_system.h"
#include "systems/environment_lighting.h"
#include "components/visual/effect/cpu_particles_component.h"
#include "systems/animation_system.h"
#include "systems/audio_system.h"
#include "systems/input_system.h"
#include "systems/light_system.h"
#include "systems/particle_system.h"
#include "systems/pause_system.h"
#include "systems/physics_system.h"
#include "systems/player_system.h"
#include "systems/post_process_system.h"
#include "systems/render_system.h"
#include "systems/render_ui_system.h"
#include "systems/script_system.h"
#include "systems/transform_system.h"
#include "systems/transform_animation_system.h"
#include "systems/trigger_system.h"
#include "systems/ui_system.h"
#include "components/audio/audio_component.h"
#include "components/audio/short_music_component.h"
#include "components/audio/music_component.h"
#include "components/audio/audio_listener_component.h"
#include "core/audio/layered_audio.h"
#include "components/space/transform_animation_component.h"
#include "components/visual/camera_component.h"
#include "components/visual/effect/fog_component.h"
#include "components/visual/light/directional_light_component.h"
#include "components/visual/light/point_light_component.h"
#include "components/visual/light/spot_light_component.h"
#include "components/visual/light/static_point_light_component.h"
#include "components/space/transform_component.h"
#include "components/visual/ui/text_ui_component.h"
#include "components/visual/ui/ui_component.h"
#include "components/visual/model/model_component.h"
#include "components/visual/model/animated_model_component.h"
#include "components/visual/model/bone_attachment_component.h"
#include "components/visual/model/physics_chain_component.h"
#include "components/physics/collision_component.h"
#include "components/physics/rigid_body_component.h"
#include "components/physics/box_collider_component.h"
#include "components/physics/capsule_collider_component.h"
#include "components/physics/sphere_collider_component.h"
#include "components/physics/static_mesh_collider_component.h"
#include "components/physics/trigger_component.h"
#include "components/visual/ui/ui_component.h"
#include "components/visual/effect/particle_effect_component.h"
#include "core/resource_files/audio_resource_file.h"
#include "core/resource_files/font_resource_file.h"
#include "core/resource_files/image_resource_file.h"
#include "core/resource_files/image_cube_resource_file.h"
#include "core/resource_files/lua_text_resource_file.h"
#include "core/resource_files/model_resource_file.h"
#include "core/resource_files/collision_model_resource_file.h"
#include "core/resource_files/text_resource_file.h"
#include "core/resource_files/particle_effect_resource_file.h"
#include "event_manager.h"
#include "core/physics/bullet_conversions.h"
#include "main/window.h"

extern "C" int luaopen_lpeg(lua_State* L);

int HandleLuaException(lua_State* L, sol::optional<const std::exception&> maybeException, sol::string_view description)
{
	PRINT("An exception occurred in Lua function:")
	if (maybeException)
	{
		const std::exception& ex = *maybeException;
		WARN(ex.what());
	}
	else
	{
		PRINT(description.data());
	}
	return sol::stack::push(L, description);
}

LuaInterpreter::LuaInterpreter()
{
	m_Lua.set_exception_handler(&HandleLuaException);
	m_Lua.open_libraries(sol::lib::base);
	m_Lua.open_libraries(sol::lib::io);
	m_Lua.open_libraries(sol::lib::math);
	m_Lua.open_libraries(sol::lib::os);
	m_Lua.open_libraries(sol::lib::string);
	m_Lua.open_libraries(sol::lib::table);
	m_Lua.open_libraries(sol::lib::coroutine);
	m_Lua.open_libraries(sol::lib::package);
	m_Lua.open_libraries(sol::lib::debug);

	luaL_requiref(m_Lua.lua_state(), "lpeg", luaopen_lpeg, 1);
	lua_pop(m_Lua.lua_state(), 1);

	registerTypes();
	runScripts();
}

LuaInterpreter::~LuaInterpreter()
{
	m_Binder.unbindAll();
}

LuaInterpreter* LuaInterpreter::GetSingleton()
{
	static LuaInterpreter singleton;
	return &singleton;
}

void LuaInterpreter::runScripts()
{
	static bool called = false;
	if (called)
	{
		return;
	}
	called = true;

	sol::table middleclass = m_Lua.require_file("class", "rootex/vendor/Middleclass/middleclass.lua");
	sol::table dbg = m_Lua.require_file("dbg", "rootex/vendor/Debugger/debugger.lua");
	dbg["auto_where"] = 2;

	m_Lua.do_string("package.path = package.path .. ';rootex/vendor/Narrator/?.lua'");
	m_Lua.do_string("package.path = package.path .. ';rootex/vendor/Flux/?.lua'");
}

void LuaInterpreter::registerTypes()
{
	sol::table& rootex = m_Lua.create_named_table("RTX");
	{
		sol::usertype<Vector2> vector2 = rootex.new_usertype<Vector2>(
		    "Vector2",
		    sol::constructors<Vector2(), Vector2(float, float)>(),
		    sol::meta_function::addition, [](Vector2& l, Vector2& r) { return l + r; },
		    sol::meta_function::subtraction, [](Vector2& l, Vector2& r) { return l - r; },
		    sol::meta_function::multiplication, sol::overload([](Vector2& l, Vector2& r) { return l * r; }, [](Vector2& l, float r) { return l * r; }),
		    sol::meta_function::division, sol::overload([](Vector2& l, float r) { return l / r; }, [](Vector2& l, Vector2& r) { return l / r; }));
		vector2["dot"] = [](const Vector2& l, const Vector2& r) { return l.Dot(r); };
		vector2["cross"] = [](const Vector2& l, const Vector2& r) { return l.Cross(r); };
		vector2["x"] = &Vector2::x;
		vector2["y"] = &Vector2::y;
	}
	{
		sol::usertype<Vector3> vector3 = rootex.new_usertype<Vector3>(
		    "Vector3",
		    sol::constructors<Vector3(), Vector3(float, float, float)>(),
		    sol::meta_function::addition, [](Vector3& l, Vector3& r) { return l + r; },
		    sol::meta_function::subtraction, [](Vector3& l, Vector3& r) { return l - r; },
		    sol::meta_function::multiplication, sol::overload([](float l, Vector3& r) { return l * r; }, [](Vector3& l, float r) { return l * r; }, [](Vector3& l, Vector3& r) { return l * r; }),
		    sol::meta_function::division, sol::overload([](Vector3& l, float r) { return l / r; }, [](Vector3& l, Vector3& r) { return l / r; }));
		vector3["dot"] = [](const Vector3& l, const Vector3& r) { return l.Dot(r); };
		vector3["cross"] = [](const Vector3& l, const Vector3& r) { return l.Cross(r); };
		vector3["x"] = &Vector3::x;
		vector3["y"] = &Vector3::y;
		vector3["z"] = &Vector3::z;
	}
	{
		sol::usertype<Vector4> vector4 = rootex.new_usertype<Vector4>(
		    "Vector4", sol::constructors<Vector4(), Vector4(float, float, float, float)>(),
		    sol::meta_function::addition, [](Vector4& l, Vector4& r) { return l + r; },
		    sol::meta_function::subtraction, [](Vector4& l, Vector4& r) { return l - r; },
		    sol::meta_function::multiplication, sol::overload([](Vector4& l, Vector4& r) { return l * r; }, [](Vector4& l, float r) { return l * r; }),
		    sol::meta_function::division, sol::overload([](Vector4& l, Vector4& r) { return l / r; }, [](Vector4& l, float r) { return l / r; }));
		vector4["dot"] = [](const Vector4& l, const Vector4& r) { return l.Dot(r); };
		vector4["cross"] = [](const Vector4& l, const Vector4& r) { return l.Cross(l, r); };
		vector4["x"] = &Vector4::x;
		vector4["y"] = &Vector4::y;
		vector4["z"] = &Vector4::z;
		vector4["w"] = &Vector4::w;
	}
	{
		sol::usertype<Color> color = rootex.new_usertype<Color>(
		    "Color", sol::constructors<Color(), Color(float, float, float, float)>(),
		    sol::meta_function::addition, [](Color& l, Color& r) { return l + r; },
		    sol::meta_function::subtraction, [](Color& l, Color& r) { return l - r; },
		    sol::meta_function::multiplication, [](Color& l, Color& r) { return l * r; });
		color["x"] = &Color::x;
		color["y"] = &Color::y;
		color["z"] = &Color::z;
		color["w"] = &Color::w;
		color["r"] = &Color::x;
		color["g"] = &Color::y;
		color["b"] = &Color::z;
		color["a"] = &Color::w;
	}
	{
		sol::usertype<Quaternion> quaternion = rootex.new_usertype<Quaternion>("Quaternion", sol::constructors<Quaternion(), Quaternion(float, float, float, float)>());
		quaternion["x"] = &Quaternion::x;
		quaternion["y"] = &Quaternion::y;
		quaternion["z"] = &Quaternion::z;
		quaternion["w"] = &Quaternion::w;
	}
	{
		sol::usertype<Matrix> matrix = rootex.new_usertype<Matrix>(
		    "Matrix",
		    sol::constructors<Matrix()>(),
		    sol::meta_function::addition, [](Matrix& l, Matrix& r) { return l + r; },
		    sol::meta_function::subtraction, [](Matrix& l, Matrix& r) { return l - r; },
		    sol::meta_function::multiplication, [](Matrix& l, Matrix& r) { return l * r; });
		matrix["Identity"] = sol::var(Matrix::Identity);
		matrix["_11"] = &Matrix::_11;
		matrix["_12"] = &Matrix::_12;
		matrix["_13"] = &Matrix::_13;
		matrix["_14"] = &Matrix::_14;
		matrix["_21"] = &Matrix::_21;
		matrix["_22"] = &Matrix::_22;
		matrix["_23"] = &Matrix::_23;
		matrix["_24"] = &Matrix::_24;
		matrix["_31"] = &Matrix::_31;
		matrix["_32"] = &Matrix::_32;
		matrix["_33"] = &Matrix::_33;
		matrix["_34"] = &Matrix::_34;
		matrix["_41"] = &Matrix::_41;
		matrix["_42"] = &Matrix::_42;
		matrix["_43"] = &Matrix::_43;
		matrix["_44"] = &Matrix::_44;
	}
	{
		sol::usertype<Event> event = rootex.new_usertype<Event>("Event", sol::constructors<Event(const Event::Type, const Variant)>());
		event["getType"] = &Event::getType;
		event["getData"] = &Event::getData;
	}
	{
		rootex["CallEvent"] = [](const Event& event) { EventManager::GetSingleton()->call(event); };
		rootex["Call"] = [](const Event::Type& type, const Variant& data) { EventManager::GetSingleton()->call(type, data); };
		rootex["DeferredCallEvent"] = [](const Ref<Event>& event) { EventManager::GetSingleton()->deferredCall(event); };
		rootex["ReturnCallEvent"] = [](const Event& event) { return EventManager::GetSingleton()->returnCall(event); };
		rootex["Bind"] = [this](const Event::Type& event, sol::function function) { m_Binder.bind(event, function); };
		rootex["Unbind"] = [this](const Event::Type& event) { m_Binder.unbind(event); };
	}
	{
		sol::usertype<Atomic<int>> atomicInt = rootex.new_usertype<Atomic<int>>("AtomicInt", sol::constructors<Atomic<int>(), Atomic<int>(int)>());
		atomicInt["load"] = [](Atomic<int>* a) { return a->load(); };

		rootex["LoadScene"] = [](const String& sceneFile, const sol::table& arguments) { SceneLoader::GetSingleton()->loadScene(sceneFile, arguments.as<Vector<String>>()); };
		rootex["PreloadScene"] = [](const String& sceneFile, Atomic<int>& progress) { return SceneLoader::GetSingleton()->preloadScene(sceneFile, progress); };
		rootex["LoadPreloadedScene"] = [](const String& sceneFile, const sol::nested<Vector<String>>& arguments) { SceneLoader::GetSingleton()->loadPreloadedScene(sceneFile, arguments.value()); };
		rootex["GetSceneArguments"] = []() { return SceneLoader::GetSingleton()->getArguments(); };
		rootex["GetCurrentScene"] = []() { return SceneLoader::GetSingleton()->getCurrentScene(); };
	}
	{
		// For save files: Lua can't make a folder, and its os.rename won't replace a file
		rootex["MakeDirectory"] = [](const String& path) {
			std::error_code error;
			std::filesystem::create_directories(path, error);
			return !error;
		};
		rootex["ReplaceFile"] = [](const String& from, const String& to) {
			std::error_code error;
			std::filesystem::rename(from, to, error);
			return !error;
		};
	}
	{
		sol::usertype<InputManager> inputManager = rootex.new_usertype<InputManager>("Input");
		inputManager["SetEnabled"] = &InputManager::SetEnabled;
		inputManager["MapBool"] = &InputManager::MapBool;
		inputManager["MapFloat"] = &InputManager::MapFloat;
		inputManager["IsPressed"] = &InputManager::IsPressed;
		inputManager["WasPressed"] = &InputManager::WasPressed;
		inputManager["GetFloat"] = &InputManager::GetFloat;
		inputManager["GetFloatDelta"] = &InputManager::GetFloatDelta;
		inputManager["Unmap"] = &InputManager::Unmap;
		inputManager["GetMousePosition"] = &InputManager::GetMousePosition;
		inputManager["IsPadConnected"] = &InputManager::IsPadConnected;
		inputManager["IsPadDown"] = &InputManager::IsPadDown;
		inputManager["GetPadAxis"] = &InputManager::GetPadAxis;
		inputManager["IsAnyKeyDown"] = &InputManager::IsAnyKeyDown;
		inputManager["Rumble"] = &InputManager::Rumble;
	}
	{
		rootex["BakeLightProbes"] = []() { EnvironmentLighting::GetSingleton()->requestBake(); };
		rootex["SetEnvironmentLighting"] = [](bool enabled) { EnvironmentLighting::GetSingleton()->setEnabled(enabled); };
		rootex["SetEnvironmentStrength"] = [](float strength) { EnvironmentLighting::GetSingleton()->setStrength(strength); };
		rootex["SetWorldFade"] = [](float amount, float x1, float z1, float x2, float z2) {
			RenderSystem::GetSingleton()->setWorldFade(amount, { x1, z1 }, { x2, z2 });
		};
		rootex["GetLightProbeCount"] = []() { return EnvironmentLighting::GetSingleton()->getProbeCount(); };
		sol::table graphics = rootex.create_named("Graphics");
		// Changes the settings named in the table; see GraphicsSettings for their values
		graphics["Set"] = [](const sol::table& t) {
			GraphicsSettings& settings = GraphicsSettings::Get();
			auto integer = [&](const char* key, int& value) { value = (int)t[key].get_or((double)value); };
			integer("ambientOcclusion", settings.ambientOcclusion);
			integer("antiAliasing", settings.antiAliasing);
			integer("bloom", settings.bloom);
			integer("shadows", settings.shadows);
			integer("reflections", settings.reflections);
			integer("stylise", settings.stylise);
			integer("frameCap", settings.frameCap);
			settings.vsync = t["vsync"].get_or(settings.vsync);
		};
		// mode: 0 windowed, 1 borderless, 2 exclusive fullscreen
		graphics["SetDisplay"] = [](int mode, int width, int height) {
			Application::GetSingleton()->getWindow()->requestDisplayMode((DisplayMode)std::clamp(mode, 0, 2), width, height);
		};
		graphics["GetDisplayModes"] = []() { return sol::as_table(Application::GetSingleton()->getWindow()->getDisplayModes()); };
		graphics["GetMonitorSize"] = []() { return Application::GetSingleton()->getWindow()->getMonitorSize(); };
		graphics["GetWindowSize"] = []() {
			Window* window = Application::GetSingleton()->getWindow();
			return Vector2((float)window->getWidth(), (float)window->getHeight());
		};

		rootex["SetMouseCaptured"] = &Window::SetMouseCaptured;
		rootex["IsMouseCaptured"] = &Window::IsMouseCaptured;
		rootex["GetMouseDelta"] = &Window::GetMouseDelta;
		rootex["SetMouseShown"] = &Window::SetMouseShown;
		rootex["IsMouseless"] = &Window::IsMouseless;
		rootex["IsMouseShown"] = &Window::IsMouseShown;
		rootex["SetMouseConfined"] = &Window::SetMouseConfined;
		rootex["IsMouseConfined"] = &Window::IsMouseConfined;
		rootex["InjectMouseMove"] = &Window::InjectMouseMove;
		rootex["InjectMouseButton"] = &Window::InjectMouseButton;
		rootex["InjectMouseWheel"] = &Window::InjectMouseWheel;
		rootex["InjectMouseDelta"] = &Window::InjectMouseDelta;
		rootex["WasMouseClicked"] = &Window::WasMouseClicked;
		rootex["InjectMouseClick"] = &Window::InjectMouseClick;
	}
	{
		sol::usertype<LayeredAudio> layered = rootex.new_usertype<LayeredAudio>(
		    "LayeredAudio", sol::constructors<LayeredAudio()>());
		layered["load"] = [](LayeredAudio& stream, const sol::table& paths) {
			Vector<String> files;
			for (size_t i = 1; i <= paths.size(); i++)
			{
				files.push_back(paths.get<String>(i));
			}
			return stream.load(files);
		};
		layered["schedule"] = [](LayeredAudio& stream, double at, double from, double length, const sol::table& gains) {
			Vector<float> levels;
			for (size_t i = 1; i <= gains.size(); i++)
			{
				levels.push_back(gains.get<float>(i));
			}
			stream.schedule(at, from, length, levels);
		};
		layered["setMaster"] = &LayeredAudio::setMaster;
		layered["setGains"] = [](LayeredAudio& stream, const sol::table& gains, sol::optional<bool> atOnce) {
			Vector<float> values;
			for (int i = 1; i <= (int)gains.size(); i++)
			{
				values.push_back(gains.get<float>(i));
			}
			stream.setGains(values, atOnce.value_or(false));
		};
		layered["setGainTime"] = &LayeredAudio::setGainTime;
		layered["setHeld"] = &LayeredAudio::setHeld;
		// layers count from 1, as in Lua
		layered["setPeak"] = [](LayeredAudio& stream, int layer, float frequency, float q, float gain) {
			stream.setPeak(layer - 1, frequency, q, gain);
		};
		layered["play"] = &LayeredAudio::play;
		layered["stop"] = &LayeredAudio::stop;
		layered["keepAlive"] = &LayeredAudio::keepAlive;
		layered["getPosition"] = &LayeredAudio::getPosition;
		layered["getPeak"] = &LayeredAudio::getPeak;
		layered["getClipped"] = &LayeredAudio::getClipped;
	}
	RegisterSequencerTypes(rootex);
	{
		sol::table vfx = rootex.create_named("VFX");
		vfx["Spawn"] = [](const sol::table& t) {
			static const HashMap<String, VfxSystem::Shape> shapes = {
				{ "sprite", VfxSystem::Shape::Sprite }, { "streak", VfxSystem::Shape::Streak }, { "arc", VfxSystem::Shape::Arc },
				{ "ring", VfxSystem::Shape::Ring }, { "shard", VfxSystem::Shape::Shard }, { "beam", VfxSystem::Shape::Beam }
			};
			static const HashMap<String, int> styles = {
				{ "glow", 0 }, { "brush", 1 }, { "spark", 2 }, { "smoke", 3 }, { "flare", 4 }, { "shock", 5 }, { "burst", 6 },
				{ "zed", 7 }, { "hex", 8 }, { "trail", 9 }, { "shard", 10 }, { "disc", 11 }, { "corona", 12 }
			};
			VfxSystem::Primitive p;
			auto vec = [&](const char* key, Vector3 fallback) {
				sol::optional<sol::table> v = t[key];
				return v ? Vector3((*v)[1].get_or(0.0f), (*v)[2].get_or(0.0f), (*v)[3].get_or(0.0f)) : fallback;
			};
			auto color = [&](const char* key, Color fallback) {
				sol::optional<sol::table> v = t[key];
				return v ? Color((*v)[1].get_or(1.0f), (*v)[2].get_or(1.0f), (*v)[3].get_or(1.0f), (*v)[4].get_or(1.0f)) : fallback;
			};
			auto shape = shapes.find(t["shape"].get_or(String("sprite")));
			p.shape = shape == shapes.end() ? VfxSystem::Shape::Sprite : shape->second;
			auto style = styles.find(t["style"].get_or(String("glow")));
			p.style = style == styles.end() ? 0 : style->second;
			p.position = vec("pos", Vector3::Zero);
			p.to = vec("to", p.position);
			p.velocity = vec("vel", Vector3::Zero);
			p.normal = vec("normal", Vector3::Zero);
			p.axis = vec("axis", Vector3(1.0f, 0.0f, 0.0f));
			p.gravity = t["gravity"].get_or(0.0f);
			p.drag = t["drag"].get_or(0.0f);
			p.size0 = t["size"].get_or(1.0f);
			p.size1 = t["size1"].get_or(p.size0);
			p.width0 = t["width"].get_or(0.1f);
			p.width1 = t["width1"].get_or(p.width0);
			p.rotation = t["rot"].get_or(0.0f);
			p.spin = t["spin"].get_or(0.0f);
			p.color0 = color("color", Color(1.0f, 1.0f, 1.0f, 1.0f));
			p.color1 = color("color1", p.color0);
			p.additive = t["add"].get_or(1.0f);
			p.life = t["life"].get_or(0.5f);
			p.age = t["age"].get_or(0.0f) - t["delay"].get_or(0.0f);
			p.fadeIn = t["fadeIn"].get_or(0.0f);
			p.fadeOut = t["fadeOut"].get_or(0.35f);
			p.angle0 = t["angle0"].get_or(-1.5f);
			p.angle1 = t["angle1"].get_or(1.5f);
			p.sweep = t["sweep"].get_or(0.4f);
			p.trail = t["trail"].get_or(0.8f);
			p.jag = t["jag"].get_or(0.0f);
			p.seed = t["seed"].get_or(0.0f);
			p.onTop = t["onTop"].get_or(false);
			VfxSystem::GetSingleton()->spawn(p);
		};
		// Fire and forget Effekseer effect (.efk or .efkefc), independent of any entity
		vfx["PlayEffect"] = [](const String& path, float x, float y, float z, float scale, float speed) {
			return ParticleSystem::GetSingleton()->playFile(path, Vector3(x, y, z), scale, speed);
		};
		vfx["StopEffect"] = [](int handle) { ParticleSystem::GetSingleton()->stop(handle); };
		vfx["EffectSpeed"] = [](int handle, float speed) { ParticleSystem::GetSingleton()->setSpeed(handle, speed); };
		vfx["StopAllEffects"] = []() { ParticleSystem::GetSingleton()->stopAll(); };
		vfx["Update"] = [](float seconds) { VfxSystem::GetSingleton()->advance(seconds); };
		vfx["Clear"] = []() { VfxSystem::GetSingleton()->clear(); };
		vfx["Count"] = []() { return (int)VfxSystem::GetSingleton()->getLiveCount(); };
		vfx["Screen"] = [](const sol::table& t) {
			VfxSystem::Screen s;
			auto color = [&](const char* key) {
				sol::optional<sol::table> v = t[key];
				return v ? Color((*v)[1].get_or(1.0f), (*v)[2].get_or(1.0f), (*v)[3].get_or(1.0f), (*v)[4].get_or(0.0f)) : Color(1.0f, 1.0f, 1.0f, 0.0f);
			};
			s.flash = color("flash");
			s.tint = color("tint");
			s.desaturate = t["desaturate"].get_or(0.0f);
			s.chromatic = t["chromatic"].get_or(0.0f);
			s.blur = t["blur"].get_or(0.0f);
			s.vignette = t["vignette"].get_or(0.0f);
			s.speedLines = t["speedLines"].get_or(0.0f);
			s.center = { t["centerX"].get_or(0.5f), t["centerY"].get_or(0.5f) };
			VfxSystem::GetSingleton()->setScreen(s);
		};
		// Screen position (0..1) of a world point, or nothing when it is behind the camera
		vfx["Project"] = [](float x, float y, float z, sol::this_state state) -> std::tuple<sol::object, sol::object> {
			Vector2 screen;
			if (!VfxSystem::GetSingleton()->project(Vector3(x, y, z), screen))
			{
				return { sol::make_object(state, sol::lua_nil), sol::make_object(state, sol::lua_nil) };
			}
			return { sol::make_object(state, screen.x), sol::make_object(state, screen.y) };
		};
	}
	{
		rootex["Raycast"] = [](const Vector3& from, const Vector3& to, sol::optional<Scene*> ignoreScene, sol::this_state state) -> sol::object {
			if (from == to)
			{
				return sol::lua_nil;
			}

			auto hits = PhysicsSystem::GetSingleton()->reportAllRayHits(VecTobtVector3(from), VecTobtVector3(to));

			Scene* closestScene = nullptr;
			Vector3 closestPoint;
			float closestFraction = 2.0f;
			for (int i = 0; i < hits.m_collisionObjects.size(); i++)
			{
				const btCollisionObject* object = hits.m_collisionObjects[i];
				CollisionComponent* collider = (CollisionComponent*)object->getUserPointer();
				// Triggers are the objects without contact response
				if (!collider || !object->hasContactResponse() || hits.m_hitFractions[i] >= closestFraction)
				{
					continue;
				}

				Scene* scene = collider->getOwner().getScene();
				if (ignoreScene && scene == *ignoreScene)
				{
					continue;
				}

				closestScene = scene;
				closestPoint = BtVector3ToVec(hits.m_hitPointWorld[i]);
				closestFraction = hits.m_hitFractions[i];
			}

			if (!closestScene)
			{
				return sol::lua_nil;
			}

			sol::table result = sol::state_view(state).create_table();
			result["point"] = closestPoint;
			result["distance"] = Vector3::Distance(from, closestPoint);
			result["scene"] = closestScene;
			return result;
		};
	}
	{
		sol::usertype<ResourceLoader> resourceLoader = rootex.new_usertype<ResourceLoader>("ResourceLoader");
		resourceLoader["CreateAudio"] = &ResourceLoader::CreateAudioResourceFile;
		resourceLoader["CreateFont"] = &ResourceLoader::CreateFontResourceFile;
		resourceLoader["CreateImage"] = &ResourceLoader::CreateImageResourceFile;
		resourceLoader["CreateLua"] = &ResourceLoader::CreateLuaTextResourceFile;
		resourceLoader["CreateText"] = &ResourceLoader::CreateTextResourceFile;
		resourceLoader["CreateNewText"] = &ResourceLoader::CreateNewTextResourceFile;
		resourceLoader["CreateVisualModel"] = &ResourceLoader::CreateModelResourceFile;
		resourceLoader["CreateAnimatedModel"] = &ResourceLoader::CreateAnimatedModelResourceFile;
		resourceLoader["CreateCollisionModel"] = &ResourceLoader::CreateAnimatedModelResourceFile;
		resourceLoader["CreateParticleEffectResourceFile"] = &ResourceLoader::CreateParticleEffectResourceFile;
	}
	{
		sol::usertype<ResourceFile> resourceFile = rootex.new_usertype<ResourceFile>("ResourceFile");
		resourceFile["isDirty"] = &ResourceFile::isDirty;
		resourceFile["getPath"] = [](ResourceFile& f) { return f.getPath().string(); };
		resourceFile["getType"] = &ResourceFile::getType;
	}
	{
		sol::usertype<TextResourceFile> textResourceFile = rootex.new_usertype<TextResourceFile>(
		    "TextResourceFile",
		    sol::base_classes, sol::bases<ResourceFile>());
		textResourceFile["getString"] = &TextResourceFile::getString;
	}
	{
		sol::usertype<LuaTextResourceFile> luaTextResourceFile = rootex.new_usertype<LuaTextResourceFile>(
		    "LuaTextResourceFile",
		    sol::base_classes, sol::bases<ResourceFile, TextResourceFile>());
	}
	{
		sol::usertype<AudioResourceFile> audioResourceFile = rootex.new_usertype<AudioResourceFile>(
		    "AudioResourceFile",
		    sol::base_classes, sol::bases<ResourceFile>());
		audioResourceFile["audioDataSize"] = &AudioResourceFile::getAudioDataSize;
		audioResourceFile["getFormat"] = &AudioResourceFile::getFormat;
		audioResourceFile["getFrequency"] = &AudioResourceFile::getFrequency;
		audioResourceFile["getBitDepth"] = &AudioResourceFile::getBitDepth;
		audioResourceFile["getChannels"] = &AudioResourceFile::getChannels;
		audioResourceFile["getDuration"] = &AudioResourceFile::getDuration;
	}
	{
		sol::usertype<MaterialResourceFile> materialResourceFile = rootex.new_usertype<MaterialResourceFile>(
		    "MaterialResourceFile",
		    sol::base_classes, sol::bases<ResourceFile>(),
		    "alpha", sol::property(&MaterialResourceFile::isAlpha, &MaterialResourceFile::setAlpha));
		materialResourceFile["isAlpha"] = &MaterialResourceFile::isAlpha;
		materialResourceFile["setAlpha"] = &MaterialResourceFile::setAlpha;
		materialResourceFile["asBasic"] = &MaterialResourceFile::as<BasicMaterialResourceFile>;
		materialResourceFile["asCustom"] = &MaterialResourceFile::as<CustomMaterialResourceFile>;
	}
	{
		sol::usertype<BasicMaterialResourceFile> basicMaterialResourceFile = rootex.new_usertype<BasicMaterialResourceFile>(
		    "BasicMaterialResourceFile",
		    sol::base_classes, sol::bases<ResourceFile, MaterialResourceFile>());
		basicMaterialResourceFile["setColor"] = &BasicMaterialResourceFile::setColor;
		basicMaterialResourceFile["setDiffuse"] = &BasicMaterialResourceFile::setDiffuse;
		basicMaterialResourceFile["setNormal"] = &BasicMaterialResourceFile::setNormal;
		basicMaterialResourceFile["setSpecular"] = &BasicMaterialResourceFile::setSpecular;
		basicMaterialResourceFile["setLightmap"] = &BasicMaterialResourceFile::setLightmap;
		basicMaterialResourceFile["setAffectedBySky"] = &BasicMaterialResourceFile::setAffectedBySky;
		basicMaterialResourceFile["setAffectedByLight"] = &BasicMaterialResourceFile::setAffectedByLight;
		basicMaterialResourceFile["getColor"] = &BasicMaterialResourceFile::getColor;
		basicMaterialResourceFile["getDiffuse"] = &BasicMaterialResourceFile::getDiffuse;
		basicMaterialResourceFile["getNormal"] = &BasicMaterialResourceFile::getNormal;
		basicMaterialResourceFile["getSpecular"] = &BasicMaterialResourceFile::getSpecular;
		basicMaterialResourceFile["getLightmap"] = &BasicMaterialResourceFile::getLightmap;
	}
	{
		sol::usertype<CustomMaterialResourceFile> customMaterialResourceFile = rootex.new_usertype<CustomMaterialResourceFile>(
		    "CustomMaterialResourceFile",
		    sol::base_classes, sol::bases<ResourceFile, MaterialResourceFile>());
		customMaterialResourceFile["setFloat"] = &CustomMaterialResourceFile::setFloat;
		customMaterialResourceFile["setFloat3"] = &CustomMaterialResourceFile::setFloat3;
		customMaterialResourceFile["setColor"] = &CustomMaterialResourceFile::setColor;
		customMaterialResourceFile["getFloat"] = &CustomMaterialResourceFile::getFloat;
		customMaterialResourceFile["getFloat3"] = &CustomMaterialResourceFile::getFloat3;
		customMaterialResourceFile["getColor"] = &CustomMaterialResourceFile::getColor;
	}
	{
		sol::usertype<Mesh> mesh = rootex.new_usertype<Mesh>("Mesh");
		mesh["getBoundingBox"] = &Mesh::getBoundingBox;
		mesh["addLOD"] = &Mesh::addLOD;
	}
	{
		sol::usertype<ModelResourceFile> modelResourceFile = rootex.new_usertype<ModelResourceFile>(
		    "ModelResourceFile",
		    sol::base_classes, sol::bases<ResourceFile>());
		modelResourceFile["getMeshesOfMaterialAt"] = &ModelResourceFile::getMeshesOfMaterialAt;
		modelResourceFile["getMaterialCount"] = &ModelResourceFile::getMaterialCount;
		modelResourceFile["getMaterialAt"] = &ModelResourceFile::getMaterialAt;
	}
	{
		sol::usertype<AnimatedModelResourceFile> animatedModelResourceFile = rootex.new_usertype<AnimatedModelResourceFile>(
		    "AnimatedModelResourceFile",
		    sol::base_classes, sol::bases<ResourceFile>());
	}
	{
		sol::usertype<CollisionModelResourceFile> collisionModelResourceFile = rootex.new_usertype<CollisionModelResourceFile>(
		    "CollisionModelResourceFile",
		    sol::base_classes, sol::bases<ResourceFile>());
	}
	{
		sol::usertype<CPUTexture> cpuTexture = rootex.new_usertype<CPUTexture>("CPUTexture");
		cpuTexture["getPixel"] = &CPUTexture::getPixel;
		cpuTexture["setPixel"] = &CPUTexture::setPixel;
		cpuTexture["getWidth"] = &CPUTexture::getWidth;
		cpuTexture["getHeight"] = &CPUTexture::getHeight;
	}
	{
		sol::usertype<ImageResourceFile> imageResourceFile = rootex.new_usertype<ImageResourceFile>(
		    "ImageResourceFile",
		    sol::base_classes, sol::bases<ResourceFile>(),
		    "cpuAccess", sol::property(&ImageResourceFile::isCPUAccess, &ImageResourceFile::setCPUAccess));
		imageResourceFile["getCPUTexture"] = &ImageResourceFile::getCPUTexture;
		imageResourceFile["uploadCPUTexturetoGPU"] = &ImageResourceFile::uploadCPUTexturetoGPU;
		imageResourceFile["setCPUAccess"] = &ImageResourceFile::setCPUAccess;
		imageResourceFile["isCPUAccess"] = &ImageResourceFile::isCPUAccess;
	}
	{
		sol::usertype<ImageCubeResourceFile> imageCubeResourceFile = rootex.new_usertype<ImageCubeResourceFile>(
		    "ImageCubeResourceFile",
		    sol::base_classes, sol::bases<ResourceFile>());
	}
	{
		sol::usertype<FontResourceFile> fontResourceFile = rootex.new_usertype<FontResourceFile>(
		    "FontResourceFile",
		    sol::base_classes, sol::bases<ResourceFile>());
	}
	{
		sol::usertype<ParticleEffectResourceFile> particleEffectResourceFile = rootex.new_usertype<ParticleEffectResourceFile>(
		    "ParticleEffectResourceFile",
		    sol::base_classes, sol::bases<ResourceFile>());
		particleEffectResourceFile["getEffect"] = &ParticleEffectResourceFile::getEffect;
	}
	{
		sol::table& ecs = rootex.create_named("ECS");
		ecs["AddComponent"] = &ECSFactory::AddComponent;
	}
	{
		sol::usertype<Scene> scene = rootex.new_usertype<Scene>("Scene",
		    "name", sol::property(&Scene::getName, &Scene::setName),
		    "parent", sol::property(&Scene::getParent),
		    "children", sol::property(&Scene::getChildren),
		    "entity", sol::property(&Scene::getEntity));
		scene["CreateEmpty"] = &Scene::CreateEmpty;
		scene["CreateFromFile"] = &Scene::CreateFromFile;
		scene["FindScenesByName"] = &Scene::FindScenesByName;
		scene["FindSceneByID"] = &Scene::FindSceneByID;
		scene["addChild"] = &Scene::addChild;
		scene["removeChild"] = &Scene::removeChild;
		scene["snatchChild"] = &Scene::snatchChild;
		scene["getID"] = &Scene::getID;
		scene["getFullName"] = &Scene::getFullName;
	}
	{
		sol::usertype<System> system = rootex.new_usertype<System>("System");
		system["pause"] = &System::pause;
		system["unPause"] = &System::unPause;

		sol::table& systems = rootex.create_named("Systems");
		{
			sol::usertype<AnimationSystem> animationSystem = systems.new_usertype<AnimationSystem>("AnimationSystem", sol::base_classes, sol::bases<System>());
			sol::usertype<AudioSystem> audioSystem = systems.new_usertype<AudioSystem>("AudioSystem", sol::base_classes, sol::bases<System>());
			sol::usertype<InputSystem> inputSystem = systems.new_usertype<InputSystem>("InputSystem", sol::base_classes, sol::bases<System>());
			sol::usertype<LightSystem> lightSystem = systems.new_usertype<LightSystem>("LightSystem", sol::base_classes, sol::bases<System>());
			sol::usertype<ParticleSystem> particleSystem = systems.new_usertype<ParticleSystem>("ParticleSystem", sol::base_classes, sol::bases<System>());
			sol::usertype<PauseSystem> pauseSystem = systems.new_usertype<PauseSystem>("PauseSystem", sol::base_classes, sol::bases<System>());
			sol::usertype<PhysicsSystem> physicsSystem = systems.new_usertype<PhysicsSystem>("PhysicsSystem", sol::base_classes, sol::bases<System>());
			sol::usertype<PlayerSystem> playerSystem = systems.new_usertype<PlayerSystem>("PlayerSystem", sol::base_classes, sol::bases<System>());
			sol::usertype<PostProcessSystem> postProcessSystem = systems.new_usertype<PostProcessSystem>("PostProcessSystem", sol::base_classes, sol::bases<System>());
			sol::usertype<RenderSystem> renderSystem = systems.new_usertype<RenderSystem>("RenderSystem", sol::base_classes, sol::bases<System>());
			sol::usertype<RenderUISystem> renderUISystem = systems.new_usertype<RenderUISystem>("RenderUISystem", sol::base_classes, sol::bases<System>());
			sol::usertype<ScriptSystem> scriptSystem = systems.new_usertype<ScriptSystem>("ScriptSystem", sol::base_classes, sol::bases<System>());
			sol::usertype<TransformSystem> transformSystem = systems.new_usertype<TransformSystem>("TransformSystem", sol::base_classes, sol::bases<System>());
			sol::usertype<TransformAnimationSystem> transformAnimationSystem = systems.new_usertype<TransformAnimationSystem>("TransformAnimationSystem", sol::base_classes, sol::bases<System>());
			sol::usertype<TriggerSystem> triggerSystem = systems.new_usertype<TriggerSystem>("TriggerSystem", sol::base_classes, sol::bases<System>());
			sol::usertype<UISystem> uiSystem = systems.new_usertype<UISystem>("UISystem", sol::base_classes, sol::bases<System>());

			systems["Animation"] = sol::property(&AnimationSystem::GetSingleton);
			systems["Audio"] = sol::property(&AudioSystem::GetSingleton);
			systems["Input"] = sol::property(&InputSystem::GetSingleton);
			systems["Light"] = sol::property(&LightSystem::GetSingleton);
			systems["Particle"] = sol::property(&ParticleSystem::GetSingleton);
			systems["Pause"] = sol::property(&PauseSystem::GetSingleton);
			systems["Physics"] = sol::property(&PhysicsSystem::GetSingleton);
			systems["Player"] = sol::property(&PlayerSystem::GetSingleton);
			systems["PostProcess"] = sol::property(&PostProcessSystem::GetSingleton);
			systems["Render"] = sol::property(&RenderSystem::GetSingleton);
			systems["RenderUI"] = sol::property(&RenderUISystem::GetSingleton);
			systems["Script"] = sol::property(&ScriptSystem::GetSingleton);
			systems["Transform"] = sol::property(&TransformSystem::GetSingleton);
			systems["TransformAnimation"] = sol::property(&TransformAnimationSystem::GetSingleton);
			systems["Trigger"] = sol::property(&TriggerSystem::GetSingleton);
			systems["UI"] = sol::property(&UISystem::GetSingleton);

			audioSystem["getBusNames"] = &AudioSystem::getBusNames;
			audioSystem["hasBus"] = &AudioSystem::hasBus;
			audioSystem["addBus"] = &AudioSystem::addBus;
			audioSystem["setBusVolume"] = &AudioSystem::setBusVolume;
			audioSystem["getBusVolume"] = &AudioSystem::getBusVolume;
			audioSystem["setBusMuted"] = &AudioSystem::setBusMuted;
			audioSystem["isBusMuted"] = &AudioSystem::isBusMuted;
			audioSystem["fadeBus"] = &AudioSystem::fadeBus;

			renderSystem["updateStaticLights"] = &RenderSystem::updateStaticLights;

			pauseSystem["getIsPausingEnabled"] = &PauseSystem::getIsPausingEnabled;
			pauseSystem["setIsPausingEnabled"] = &PauseSystem::setIsPausingEnabled;
		}
	}
	{
		sol::usertype<Entity> entity = rootex.new_usertype<Entity>("Entity",
		    "transform", sol::property(&Entity::getComponent<TransformComponent>),
		    "model", sol::property(&Entity::getComponent<ModelComponent>),
		    "animatedModel", sol::property(&Entity::getComponent<AnimatedModelComponent>),
		    "attachment", sol::property(&Entity::getComponent<BoneAttachmentComponent>),
		    "chain", sol::property(&Entity::getComponent<PhysicsChainComponent>),
		    "particleEffect", sol::property(&Entity::getComponent<ParticleEffectComponent>),
		    "cpuParticles", sol::property(&Entity::getComponent<CPUParticlesComponent>),
		    "textUI", sol::property(&Entity::getComponent<TextUIComponent>),
		    "ui", sol::property(&Entity::getComponent<UIComponent>),
		    "shortMusic", sol::property(&Entity::getComponent<ShortMusicComponent>),
		    "music", sol::property(&Entity::getComponent<MusicComponent>),
		    "boxCollider", sol::property(&Entity::getComponent<BoxColliderComponent>),
		    "sphereCollider", sol::property(&Entity::getComponent<SphereColliderComponent>),
		    "capsuleCollider", sol::property(&Entity::getComponent<CapsuleColliderComponent>),
		    "staticMeshCollider", sol::property(&Entity::getComponent<StaticMeshColliderComponent>),
		    "trigger", sol::property(&Entity::getComponent<TriggerComponent>),
		    "transformAnimation", sol::property(&Entity::getComponent<TransformAnimationComponent>),
		    "camera", sol::property(&Entity::getComponent<CameraComponent>),
		    "audioListener", sol::property(&Entity::getComponent<AudioListenerComponent>),
		    "pointLight", sol::property(&Entity::getComponent<PointLightComponent>),
		    "staticPointLight", sol::property(&Entity::getComponent<StaticPointLightComponent>),
		    "spotLight", sol::property(&Entity::getComponent<SpotLightComponent>),
		    "directionalLight", sol::property(&Entity::getComponent<DirectionalLightComponent>),
		    "fog", sol::property(&Entity::getComponent<FogComponent>),
		    "script", sol::property(&Entity::getScript),
		    "scene", sol::property(&Entity::getScene));
		entity["addComponent"] = &Entity::addComponent;
		entity["addDefaultComponent"] = &Entity::addDefaultComponent;
		entity["removeComponent"] = &Entity::removeComponent;
		entity["destroy"] = &Entity::destroy;
		entity["hasComponent"] = &Entity::hasComponent;
		entity["getScene"] = &Entity::getScene;
		entity["getName"] = &Entity::getName;
		entity["setScript"] = &Entity::setScript;
		entity["bind"] = &Entity::bind;
	}
	{
		sol::usertype<Component> component = rootex.new_usertype<Component>("Component",
		    "owner", sol::property(&Component::getOwner),
		    "ID", sol::property(&Component::getComponentID),
		    "name", sol::property(&Component::getName));
	}
	{
		sol::usertype<TransformComponent> transformComponent = rootex.new_usertype<TransformComponent>(
		    "TransformComponent",
		    sol::base_classes, sol::bases<Component>(),
		    "position", sol::property(&TransformComponent::getPosition, &TransformComponent::setPosition),
		    "scale", sol::property(&TransformComponent::getScale, &TransformComponent::setScale),
		    "rotation", sol::property(&TransformComponent::getRotation, &TransformComponent::setRotationQuaternion),
		    "localTransform", sol::property(&TransformComponent::getLocalTransform, &TransformComponent::setLocalTransform),
		    "absoluteTransform", sol::property(&TransformComponent::getAbsoluteTransform, &TransformComponent::setAbsoluteTransform));

		transformComponent["getPosition"] = &TransformComponent::getPosition;
		transformComponent["setPosition"] = &TransformComponent::setPosition;

		transformComponent["getScale"] = &TransformComponent::getScale;
		transformComponent["setScale"] = &TransformComponent::setScale;

		transformComponent["getRotation"] = &TransformComponent::getRotation;
		transformComponent["setRotation"] = &TransformComponent::setRotation;
		transformComponent["addQuaternion"] = &TransformComponent::addQuaternion;
		transformComponent["addRotation"] = &TransformComponent::addRotation;

		transformComponent["setLocalTransform"] = &TransformComponent::setLocalTransform;
		transformComponent["getLocalTransform"] = &TransformComponent::getLocalTransform;
		transformComponent["addLocalTransform"] = &TransformComponent::addLocalTransform;

		transformComponent["getAbsoluteTransform"] = &TransformComponent::getAbsoluteTransform;
		transformComponent["setAbsoluteTransform"] = &TransformComponent::setAbsoluteTransform;
	}
	{
		sol::usertype<RenderableComponent> renderableComponent = rootex.new_usertype<RenderableComponent>(
		    "RenderableComponent",
		    sol::base_classes, sol::bases<Component>(),
		    "visible", sol::property(&RenderableComponent::isVisible, &RenderableComponent::setVisible),
		    "castShadows", sol::property(&RenderableComponent::getCastShadows, &RenderableComponent::setCastShadows));
		renderableComponent["isVisible"] = &RenderableComponent::isVisible;
		renderableComponent["setVisible"] = &RenderableComponent::setVisible;
		renderableComponent["getCastShadows"] = &RenderableComponent::getCastShadows;
		renderableComponent["setCastShadows"] = &RenderableComponent::setCastShadows;
		renderableComponent["getMaterialOverride"] = &RenderableComponent::getMaterialOverride;
	}
	{
		sol::usertype<ModelComponent> modelComponent = rootex.new_usertype<ModelComponent>(
		    "ModelComponent",
		    sol::base_classes, sol::bases<Component, RenderableComponent>());
		modelComponent["getModelResourceFile"] = &ModelComponent::getModelResourceFile;
	}
	{
		sol::usertype<AnimatedModelComponent> animatedModelComponent = rootex.new_usertype<AnimatedModelComponent>(
		    "AnimatedModelComponent",
		    sol::base_classes, sol::bases<Component, RenderableComponent>(),
		    "animatedResourceFile", sol::property(&AnimatedModelComponent::getAnimatedResourceFile, &AnimatedModelComponent::setAnimatedResourceFile));
		animatedModelComponent["getAnimatedResourceFile"] = &AnimatedModelComponent::getAnimatedResourceFile;
		animatedModelComponent["setAnimatedResourceFile"] = &AnimatedModelComponent::setAnimatedResourceFile;

		animatedModelComponent["getCurrentAnimation"] = &AnimatedModelComponent::getCurrentAnimationName;
		animatedModelComponent["setAnimation"] = &AnimatedModelComponent::setAnimation;

		animatedModelComponent["transition"] = &AnimatedModelComponent::transition;
		animatedModelComponent["playOnce"] = &AnimatedModelComponent::playOnce;
		animatedModelComponent["blend"] = [](AnimatedModelComponent& self, const sol::table& names, const sol::table& weights, float transitionTime, float cadence) {
			Vector<String> clips;
			Vector<float> amounts;
			for (size_t i = 1; i <= names.size(); i++)
			{
				clips.push_back(names.get<String>(i));
				amounts.push_back(weights.get_or(i, 0.0f));
			}
			self.blend(clips, amounts, transitionTime, cadence);
		};
		animatedModelComponent["setOrientationWarp"] = &AnimatedModelComponent::setOrientationWarp;
		animatedModelComponent["setStrideScale"] = &AnimatedModelComponent::setStrideScale;
		animatedModelComponent["getStride"] = &AnimatedModelComponent::getStride;
		animatedModelComponent["getStepCount"] = &AnimatedModelComponent::getStepCount;
		// World position of a skeleton node, or nil
		animatedModelComponent["getBonePosition"] = [](AnimatedModelComponent& self, const String& name) -> sol::optional<Vector3> {
			Matrix bone;
			if (!self.getBoneTransform(name, bone))
			{
				return sol::nullopt;
			}
			return (bone * self.getTransformComponent()->getAbsoluteTransform()).Translation();
		};
		animatedModelComponent["setPoseShift"] = &AnimatedModelComponent::setPoseShift;
		animatedModelComponent["setPoseTurn"] = &AnimatedModelComponent::setPoseTurn;
		animatedModelComponent["setPoseLimb"] = &AnimatedModelComponent::setPoseLimb;
		animatedModelComponent["clearPose"] = &AnimatedModelComponent::clearPose;
		animatedModelComponent["setFootIK"] = &AnimatedModelComponent::setFootIK;
		animatedModelComponent["setLookTarget"] = &AnimatedModelComponent::setLookTarget;
		animatedModelComponent["clearLookTarget"] = &AnimatedModelComponent::clearLookTarget;
		animatedModelComponent["reachFor"] = &AnimatedModelComponent::reachFor;
		animatedModelComponent["setIKEnabled"] = [](AnimatedModelComponent&, bool enabled) { AnimatedModelComponent::SetIKEnabled(enabled); };
		animatedModelComponent["isIKEnabled"] = [](AnimatedModelComponent&) { return AnimatedModelComponent::IsIKEnabled(); };
		animatedModelComponent["hasEnded"] = &AnimatedModelComponent::hasEnded;
		animatedModelComponent["isTransitioning"] = &AnimatedModelComponent::isTransitioning;
		animatedModelComponent["getAnimationDuration"] = &AnimatedModelComponent::getAnimationDuration;
		animatedModelComponent["getCurrentTime"] = &AnimatedModelComponent::getCurrentTime;
		animatedModelComponent["setCurrentTime"] = &AnimatedModelComponent::setCurrentTime;
		animatedModelComponent["play"] = &AnimatedModelComponent::play;
		animatedModelComponent["stop"] = &AnimatedModelComponent::stop;
		animatedModelComponent["setPlaying"] = &AnimatedModelComponent::setPlaying;
		animatedModelComponent["setSpeedMultiplier"] = &AnimatedModelComponent::setSpeedMultiplier;
	}
	{
		sol::usertype<BoneAttachmentComponent> attachment = rootex.new_usertype<BoneAttachmentComponent>(
		    "BoneAttachmentComponent",
		    sol::base_classes, sol::bases<Component>());
		attachment["setBone"] = &BoneAttachmentComponent::setBone;
		attachment["setOffset"] = &BoneAttachmentComponent::setOffset;
		attachment["setShown"] = &BoneAttachmentComponent::setShown;
		attachment["isShown"] = &BoneAttachmentComponent::isShown;

		sol::usertype<PhysicsChainComponent> chain = rootex.new_usertype<PhysicsChainComponent>(
		    "PhysicsChainComponent",
		    sol::base_classes, sol::bases<Component>());
		chain["reset"] = &PhysicsChainComponent::reset;
		chain["impulse"] = &PhysicsChainComponent::impulse;
		chain["setShown"] = &PhysicsChainComponent::setShown;
		chain["getRoot"] = &PhysicsChainComponent::getRoot;
		chain["getTip"] = &PhysicsChainComponent::getTip;
	}
	{
		sol::usertype<ParticleEffectComponent> particleEffectComponent = rootex.new_usertype<ParticleEffectComponent>(
		    "ParticleEffectComponent",
		    sol::base_classes, sol::bases<Component>());
		particleEffectComponent["setPlaying"] = &ParticleEffectComponent::setPlaying;
		particleEffectComponent["setEffect"] = &ParticleEffectComponent::setEffect;
		particleEffectComponent["getEffectResource"] = &ParticleEffectComponent::getEffectResource;
		particleEffectComponent["setPlaying"] = &ParticleEffectComponent::setPlaying;
		particleEffectComponent["isPaused"] = &ParticleEffectComponent::isPaused;
		particleEffectComponent["isMoving"] = &ParticleEffectComponent::isMoving;
		particleEffectComponent["setMoving"] = &ParticleEffectComponent::setMoving;
	}
	{
		sol::usertype<CPUParticlesComponent> particles = rootex.new_usertype<CPUParticlesComponent>(
		    "CPUParticlesComponent",
		    sol::base_classes, sol::bases<Component>());
		particles["setScripted"] = &CPUParticlesComponent::setScripted;
		particles["setPoolSize"] = [](CPUParticlesComponent& self, int size) { self.expandPool(size); };
		particles["advance"] = &CPUParticlesComponent::advance;
		particles["clear"] = &CPUParticlesComponent::clear;
		particles["getLiveCount"] = &CPUParticlesComponent::getLiveCount;
		particles["burst"] = [](CPUParticlesComponent& self, const sol::table& t) {
			ParticleBurst b;
			auto number = [&](const char* key, float fallback) { return (float)t[key].get_or((double)fallback); };
			auto vec = [&](const char* key) {
				sol::optional<sol::table> v = t[key];
				return v ? Vector3((*v)[1].get_or(0.0f), (*v)[2].get_or(0.0f), (*v)[3].get_or(0.0f)) : Vector3::Zero;
			};
			auto color = [&](const char* key, Color fallback) {
				sol::optional<sol::table> v = t[key];
				return v ? Color((*v)[1].get_or(1.0f), (*v)[2].get_or(1.0f), (*v)[3].get_or(1.0f), (*v)[4].get_or(1.0f)) : fallback;
			};
			b.count = (int)number("count", 16);
			b.position = vec("pos");
			b.radius = number("radius", 0.0f);
			b.velocity = vec("vel");
			b.speedMin = number("speedMin", 1.0f);
			b.speedMax = number("speedMax", 4.0f);
			b.upBias = number("upBias", 0.0f);
			b.gravity = number("gravity", 0.0f);
			b.drag = number("drag", 0.0f);
			b.sizeMin = number("sizeMin", 0.05f);
			b.sizeMax = number("sizeMax", 0.1f);
			b.sizeEnd = number("sizeEnd", 0.0f);
			b.stretch = number("stretch", 0.0f);
			b.spin = number("spin", 0.0f);
			b.lifeMin = number("lifeMin", 0.3f);
			b.lifeMax = number("lifeMax", 0.6f);
			b.delay = number("delay", 0.0f);
			b.additive = number("add", 1.0f);
			b.shape = (int)number("shape", 0);
			b.colorBegin = color("color", b.colorBegin);
			b.colorEnd = color("color1", Color(b.colorBegin.x, b.colorBegin.y, b.colorBegin.z, 0.0f));
			self.burst(b);
		};
	}
	{
		sol::usertype<RenderUIComponent> renderUIComponent = rootex.new_usertype<RenderUIComponent>(
		    "RenderUIComponent",
		    sol::base_classes, sol::bases<Component>());
	}
	{
		sol::usertype<TextUIComponent> textUIComponent = rootex.new_usertype<TextUIComponent>(
		    "TextUIComponent",
		    sol::base_classes, sol::bases<Component, RenderUIComponent>());
		textUIComponent["setFont"] = &TextUIComponent::setFont;
		textUIComponent["setText"] = &TextUIComponent::setText;
	}
	{
		sol::usertype<UIComponent> ui = rootex.new_usertype<UIComponent>(
		    "UIComponent",
		    sol::base_classes, sol::bases<Component>(),
		    "document", sol::property(&UIComponent::getDocument));
		ui["setDocument"] = &UIComponent::setDocument;
		ui["getDocumentID"] = [](UIComponent* ui) { return ui->getDocument()->GetId(); };
	}
	{
		sol::usertype<AudioComponent> audioComponent = rootex.new_usertype<AudioComponent>(
		    "AudioComponent",
		    sol::base_classes, sol::bases<Component>());
		audioComponent["play"] = &AudioComponent::play;
		audioComponent["stop"] = &AudioComponent::stop;
		audioComponent["setPlaying"] = &AudioComponent::setPlaying;
		audioComponent["getBusName"] = &AudioComponent::getBusName;
		audioComponent["setBusName"] = &AudioComponent::setBusName;
		audioComponent["getVolume"] = &AudioComponent::getVolume;
		audioComponent["getPlaybackPosition"] = &AudioComponent::getPlaybackPosition;
		audioComponent["getDuration"] = &AudioComponent::getDuration;
		audioComponent["isPlaying"] = &AudioComponent::isPlaying;
		audioComponent["setVolume"] = &AudioComponent::setVolume;
	}
	{
		sol::usertype<ShortMusicComponent> shortMusicComponent = rootex.new_usertype<ShortMusicComponent>(
		    "ShortMusicComponent",
		    sol::base_classes, sol::bases<Component, AudioComponent>());
	}
	{
		sol::usertype<MusicComponent> musicComponent = rootex.new_usertype<MusicComponent>(
		    "MusicComponent",
		    sol::base_classes, sol::bases<Component, AudioComponent>());
		musicComponent["getAudioPath"] = &MusicComponent::getAudioPath;
		musicComponent["setSection"] = &MusicComponent::setSection;
	}
	{
		sol::usertype<TransformAnimationComponent> transformAnimationComponent = rootex.new_usertype<TransformAnimationComponent>(
		    "TransformAnimationComponent",
		    sol::base_classes, sol::bases<Component>());
		transformAnimationComponent["setPlaying"] = &TransformAnimationComponent::setPlaying;
		transformAnimationComponent["reset"] = &TransformAnimationComponent::reset;
		transformAnimationComponent["isPlaying"] = &TransformAnimationComponent::isPlaying;
		transformAnimationComponent["hasEnded"] = &TransformAnimationComponent::hasEnded;
	}
	{
		sol::usertype<CameraComponent> cameraComponent = rootex.new_usertype<CameraComponent>(
		    "CameraComponent",
		    sol::base_classes, sol::bases<Component>());
		cameraComponent["getViewMatrix"] = &CameraComponent::getViewMatrix;
		cameraComponent["getFoV"] = &CameraComponent::getFoV;
		cameraComponent["setFoV"] = [](CameraComponent& camera, float fov) {
			camera.setFoV(fov);
			RenderSystem::GetSingleton()->setPerCameraVSCBs();
		};
		cameraComponent["getProjectionMatrix"] = &CameraComponent::getProjectionMatrix;
		cameraComponent["getAbsolutePosition"] = &CameraComponent::getAbsolutePosition;
		// Changes only the post processing settings named in the table
		cameraComponent["setPostProcessing"] = [](CameraComponent& camera, const sol::table& t) {
			PostProcessingDetails p = camera.getPostProcessingDetails();
			auto flag = [&](const char* key, bool& value) { value = t[key].get_or(value); };
			auto number = [&](const char* key, float& value) { value = (float)t[key].get_or((double)value); };
			flag("isPostProcessing", p.isPostProcessing);
			flag("isBloom", p.isBloom);
			flag("isFXAA", p.isFXAA);
			flag("isToneMap", p.isToneMap);
			flag("isGaussianBlur", p.isGaussianBlur);
			flag("isASSAO", p.isASSAO);
			auto integer = [&](const char* key, int& value) { value = (int)t[key].get_or((double)value); };
			integer("assaoQualityLevel", p.assaoQualityLevel);
			integer("assaoBlurPassCount", p.assaoBlurPassCount);
			number("assaoRadius", p.assaoRadius);
			number("assaoShadowMultiplier", p.assaoShadowMultiplier);
			number("assaoShadowPower", p.assaoShadowPower);
			number("assaoShadowClamp", p.assaoShadowClamp);
			number("assaoHorizonAngleThreshold", p.assaoHorizonAngleThreshold);
			number("assaoDetailShadowStrength", p.assaoDetailShadowStrength);
			number("bloomThreshold", p.bloomThreshold);
			number("bloomSize", p.bloomSize);
			number("bloomBrightness", p.bloomBrightness);
			number("bloomValue", p.bloomValue);
			number("bloomBase", p.bloomBase);
			number("bloomSaturation", p.bloomSaturation);
			number("bloomBaseSaturation", p.bloomBaseSaturation);
			number("gradeStyle", p.gradeStyle);
			number("gradeCombat", p.gradeCombat);
			number("gradeImpact", p.gradeImpact);
			number("gradeGrain", p.gradeGrain);
			number("gradeStylise", p.gradeStylise);
			number("gradeInk", p.gradeInk);
			number("gradeHalftone", p.gradeHalftone);
			number("gradePaper", p.gradePaper);
			flag("isPlanarReflections", p.isPlanarReflections);
			flag("isLampShadows", p.isLampShadows);
			camera.setPostProcessingDetails(p);
		};
	}
	{
		sol::usertype<AudioListenerComponent> audioListenerComponent = rootex.new_usertype<AudioListenerComponent>(
		    "AudioListenerComponent",
		    sol::base_classes, sol::bases<Component>());
		audioListenerComponent["getVolume"] = &AudioListenerComponent::getVolume;
		audioListenerComponent["setVolume"] = &AudioListenerComponent::setVolume;
		audioListenerComponent["getPosition"] = &AudioListenerComponent::getPosition;
		audioListenerComponent["getUp"] = &AudioListenerComponent::getUp;
		audioListenerComponent["getAt"] = &AudioListenerComponent::getAt;
	}
	{
		sol::usertype<PointLightComponent> pointLightComponent = rootex.new_usertype<PointLightComponent>(
		    "PointLightComponent",
		    sol::base_classes, sol::bases<Component>());
		pointLightComponent["getDiffuseIntensity"] = &PointLightComponent::getDiffuseIntensity;
		pointLightComponent["setDiffuseIntensity"] = &PointLightComponent::setDiffuseIntensity;
		pointLightComponent["getDiffuseColor"] = &PointLightComponent::getDiffuseColor;
		pointLightComponent["setDiffuseColor"] = &PointLightComponent::setDiffuseColor;
		pointLightComponent["getAmbientColor"] = &PointLightComponent::getAmbientColor;
		pointLightComponent["setAmbientColor"] = &PointLightComponent::setAmbientColor;
		pointLightComponent["getRange"] = &PointLightComponent::getRange;
		pointLightComponent["setRange"] = &PointLightComponent::setRange;
	}
	{
		sol::usertype<StaticPointLightComponent> staticPointLightComponent = rootex.new_usertype<StaticPointLightComponent>(
		    "StaticPointLightComponent",
		    sol::base_classes, sol::bases<Component, PointLightComponent>());
	}
	{
		sol::usertype<SpotLightComponent> spotLightComponent = rootex.new_usertype<SpotLightComponent>(
		    "SpotLightComponent",
		    sol::base_classes, sol::bases<Component>());
		spotLightComponent["getDiffuseIntensity"] = &SpotLightComponent::getDiffuseIntensity;
		spotLightComponent["setDiffuseIntensity"] = &SpotLightComponent::setDiffuseIntensity;
		spotLightComponent["getDiffuseColor"] = &SpotLightComponent::getDiffuseColor;
		spotLightComponent["setDiffuseColor"] = &SpotLightComponent::setDiffuseColor;
		spotLightComponent["getAmbientColor"] = &SpotLightComponent::getAmbientColor;
		spotLightComponent["setAmbientColor"] = &SpotLightComponent::setAmbientColor;
		spotLightComponent["getRange"] = &SpotLightComponent::getRange;
		spotLightComponent["setRange"] = &SpotLightComponent::setRange;
	}
	{
		sol::usertype<DirectionalLightComponent> directionalLightComponent = rootex.new_usertype<DirectionalLightComponent>(
		    "DirectionalLightComponent",
		    sol::base_classes, sol::bases<Component>());
		directionalLightComponent["getDiffuseIntensity"] = &DirectionalLightComponent::getDiffuseIntensity;
		directionalLightComponent["setDiffuseIntensity"] = &DirectionalLightComponent::setDiffuseIntensity;
		directionalLightComponent["getDiffuseColor"] = &DirectionalLightComponent::getDiffuseColor;
		directionalLightComponent["setDiffuseColor"] = &DirectionalLightComponent::setDiffuseColor;
		directionalLightComponent["getAmbientColor"] = &DirectionalLightComponent::getAmbientColor;
		directionalLightComponent["setAmbientColor"] = &DirectionalLightComponent::setAmbientColor;
		directionalLightComponent["getCastShadows"] = &DirectionalLightComponent::getCastShadows;
		directionalLightComponent["setCastShadows"] = &DirectionalLightComponent::setCastShadows;
		directionalLightComponent["getShadowStrength"] = &DirectionalLightComponent::getShadowStrength;
		directionalLightComponent["setShadowStrength"] = &DirectionalLightComponent::setShadowStrength;
		directionalLightComponent["getShadowDistance"] = &DirectionalLightComponent::getShadowDistance;
		directionalLightComponent["setShadowDistance"] = &DirectionalLightComponent::setShadowDistance;
		directionalLightComponent["getShadowNormalBias"] = &DirectionalLightComponent::getShadowNormalBias;
		directionalLightComponent["setShadowNormalBias"] = &DirectionalLightComponent::setShadowNormalBias;
	}
	{
		sol::usertype<FogComponent> fogComponent = rootex.new_usertype<FogComponent>(
		    "FogComponent",
		    sol::base_classes, sol::bases<Component>());
		fogComponent["getColor"] = &FogComponent::getColor;
		fogComponent["setColor"] = &FogComponent::setColor;
		fogComponent["getNearDistance"] = &FogComponent::getNearDistance;
		fogComponent["setNearDistance"] = &FogComponent::setNearDistance;
		fogComponent["getFarDistance"] = &FogComponent::getFarDistance;
		fogComponent["setFarDistance"] = &FogComponent::setFarDistance;
	}
	{
		sol::usertype<Hit> hit = rootex.new_usertype<Hit>("Hit");
		hit["this"] = &Hit::thisOne;
		hit["that"] = &Hit::thatOne;
	}
	{
		sol::usertype<CollisionComponent> collisionComponent = rootex.new_usertype<CollisionComponent>(
		    "CollisionComponent",
		    sol::base_classes, sol::bases<Component>());
	}
	{
		sol::usertype<RigidBodyComponent> rigidBodyComponent = rootex.new_usertype<RigidBodyComponent>(
		    "RigidBodyComponent",
		    sol::base_classes, sol::bases<CollisionComponent, Component>(),
		    "velocity", sol::property(&RigidBodyComponent::getVelocity, &RigidBodyComponent::setVelocity),
		    "gravity", sol::property(&RigidBodyComponent::getGravity, &RigidBodyComponent::setGravity),
		    "offset", sol::property(&RigidBodyComponent::getOffset, &RigidBodyComponent::setOffset),
		    "angularFactor", sol::property(&RigidBodyComponent::getAngularFactor, &RigidBodyComponent::setAngularFactor),
		    "angularVelocity", sol::property(&RigidBodyComponent::getAngularVelocity, &RigidBodyComponent::setAngularVelocity),
		    "material", sol::property(&RigidBodyComponent::getMaterial),
		    "generatesHitEvents", sol::property(&RigidBodyComponent::isGeneratesHitEvents, &RigidBodyComponent::setGeneratedHitEvents),
		    "ccd", sol::property(&RigidBodyComponent::isCCD, &RigidBodyComponent::setCCD),
		    "moveable", sol::property(&RigidBodyComponent::isMoveable, &RigidBodyComponent::setMoveable),
		    "kinematic", sol::property(&RigidBodyComponent::isKinematic, &RigidBodyComponent::setKinematic),
		    "sleepable", sol::property(&RigidBodyComponent::canSleep, &RigidBodyComponent::setSleepable));

		rigidBodyComponent["getVelocity"] = &RigidBodyComponent::getVelocity;
		rigidBodyComponent["setVelocity"] = &RigidBodyComponent::setVelocity;

		rigidBodyComponent["applyForce"] = &RigidBodyComponent::applyForce;
		rigidBodyComponent["applyTorque"] = &RigidBodyComponent::applyTorque;
		rigidBodyComponent["setAxisLock"] = &RigidBodyComponent::setAxisLock;
		rigidBodyComponent["translate"] = &RigidBodyComponent::translate;
	}
	{
		sol::usertype<BoxColliderComponent> bcc = rootex.new_usertype<BoxColliderComponent>(
		    "BoxColliderComponent",
		    sol::base_classes, sol::bases<Component, CollisionComponent, RigidBodyComponent>());
	}
	{
		sol::usertype<SphereColliderComponent> scc = rootex.new_usertype<SphereColliderComponent>(
		    "SphereColliderComponent",
		    sol::base_classes, sol::bases<Component, CollisionComponent, RigidBodyComponent>());
	}
	{
		sol::usertype<CapsuleColliderComponent> ccc = rootex.new_usertype<CapsuleColliderComponent>(
		    "CapsuleColliderComponent",
		    sol::base_classes, sol::bases<Component, CollisionComponent, RigidBodyComponent>());
	}
	{
		sol::usertype<StaticMeshColliderComponent> smc = rootex.new_usertype<StaticMeshColliderComponent>(
		    "StaticMeshColliderComponent",
		    sol::base_classes, sol::bases<Component, CollisionComponent, RigidBodyComponent>());
		smc["setCollisionModel"] = &StaticMeshColliderComponent::setCollisionModel;
	}
	{
		sol::usertype<TriggerComponent> trigger = rootex.new_usertype<TriggerComponent>(
		    "TriggerComponent",
		    sol::base_classes, sol::bases<Component, CollisionComponent>());
		trigger["addEntryTarget"] = &TriggerComponent::addEntryTarget;
		trigger["removeEntryTarget"] = &TriggerComponent::removeEntryTarget;
		trigger["addExitTarget"] = &TriggerComponent::addEntryTarget;
		trigger["removeExitTarget"] = &TriggerComponent::removeEntryTarget;
		trigger["isEntryRepeat"] = &TriggerComponent::isEntryRepeat;
		trigger["isExitRepeat"] = &TriggerComponent::isExitRepeat;
		trigger["setDimensions"] = &TriggerComponent::setDimensions;
	}
}
