-- The player's graphics settings: global, not part of a save, and laid over whatever a scene's camera
-- says (GraphicsSettings in the engine). game/startup.lua loads and applies them once; the Graphics page
-- of the menu (graphics_menu.lua) changes them. One table per run.
--
-- Kept in %LOCALAPPDATA%\SDSLabs\RootexGame\graphics.cfg. Test runs (RTX_TEST_SCRIPT) neither read nor
-- write it and RTX_NO_SAVE=1 doesn't write it; RTX_GRAPHICS_FILE names another file, which is used fully.
if RaidGraphics then
	return RaidGraphics
end

local Graphics = {}
RaidGraphics = Graphics

local WINDOWED, BORDERLESS, FULLSCREEN = 0, 1, 2
Graphics.WINDOWED, Graphics.BORDERLESS, Graphics.FULLSCREEN = WINDOWED, BORDERLESS, FULLSCREEN

-- Every setting: its default and the values it can take. width and height 0: a maximised window, or
-- the desktop's size in fullscreen
local DEFAULTS = { ao = 2, aa = 1, bloom = 1, shadows = 2, reflections = 1, collage = 1, vsync = 0, cap = 0,
	mode = WINDOWED, width = 0, height = 0 }
local VALUES = { ao = { 0, 1, 2 }, aa = { 0, 1 }, bloom = { 0, 1 }, shadows = { 0, 1, 2 }, reflections = { 0, 1 },
	collage = { 0, 1 }, vsync = { 0, 1 }, cap = { 0, 30, 60, 120, 144, 165, 240 }, mode = { 0, 1, 2 } }
local KEYS = { "ao", "aa", "bloom", "shadows", "reflections", "collage", "vsync", "cap", "mode", "width", "height" }
Graphics.VALUES = VALUES

-- What a quality preset sets; the rest is left as the player has it
local PRESETS = {
	{ name = "Low", ao = 0, aa = 0, bloom = 0, shadows = 1, reflections = 0 },
	{ name = "Medium", ao = 1, aa = 1, bloom = 1, shadows = 1, reflections = 1 },
	{ name = "High", ao = 2, aa = 1, bloom = 1, shadows = 2, reflections = 1 },
}
local PRESET_KEYS = { "ao", "aa", "bloom", "shadows", "reflections" }
Graphics.PRESETS = PRESETS

for key, value in pairs(DEFAULTS) do
	Graphics[key] = value
end

local chosen = os.getenv("RTX_GRAPHICS_FILE")
local appData = os.getenv("LOCALAPPDATA")
local FILE = chosen
if not FILE and not os.getenv("RTX_TEST_SCRIPT") and appData then
	FILE = appData .. "\\SDSLabs\\RootexGame\\graphics.cfg"
end
local WRITE = chosen or os.getenv("RTX_NO_SAVE") ~= "1"

local function valid(key, value)
	if not VALUES[key] then
		return value >= 0 and value <= 16384
	end
	for _, allowed in ipairs(VALUES[key]) do
		if allowed == value then
			return true
		end
	end
	return false
end

local file = FILE and io.open(FILE, "r")
if file then
	-- only "name = number" lines, so nothing in the file is ever run
	for name, value in file:read("*a"):gmatch("(%a+)%s*=%s*(%d+)") do
		value = tonumber(value)
		if DEFAULTS[name] and valid(name, value) then
			Graphics[name] = value
		end
	end
	file:close()
end

function Graphics.save()
	local out = FILE and WRITE and io.open(FILE, "w")
	if not out then
		return
	end
	for _, key in ipairs(KEYS) do
		out:write(string.format("%s = %d\n", key, Graphics[key]))
	end
	out:close()
end

-- Everything but the window, which only changes when asked (Graphics.display)
function Graphics.apply()
	RTX.Graphics.Set({
		ambientOcclusion = Graphics.ao,
		antiAliasing = Graphics.aa,
		bloom = Graphics.bloom,
		shadows = Graphics.shadows,
		reflections = Graphics.reflections,
		stylise = Graphics.collage,
		vsync = Graphics.vsync == 1,
		frameCap = Graphics.cap,
	})
end

function Graphics.display(mode, width, height)
	RTX.Graphics.SetDisplay(mode, width, height)
end

-- The preset which matches, or nil for a custom mix
function Graphics.preset()
	for i, preset in ipairs(PRESETS) do
		local same = true
		for _, key in ipairs(PRESET_KEYS) do
			same = same and Graphics[key] == preset[key]
		end
		if same then
			return i
		end
	end
end

function Graphics.usePreset(index)
	for _, key in ipairs(PRESET_KEYS) do
		Graphics[key] = PRESETS[index][key]
	end
	Graphics.apply()
	Graphics.save()
end

function Graphics.set(key, value)
	Graphics[key] = value
	Graphics.apply()
	Graphics.save()
end

-- All but the window, which the menu resets through its keep or revert question
function Graphics.reset()
	for key, value in pairs(DEFAULTS) do
		if key ~= "mode" and key ~= "width" and key ~= "height" then
			Graphics[key] = value
		end
	end
	Graphics.apply()
	Graphics.save()
end

-- The sizes offered for a display mode, each { width, height }
function Graphics.resolutions(mode)
	local list = { { 0, 0 } }
	if mode == BORDERLESS then
		return list
	end
	local monitor = RTX.Graphics.GetMonitorSize()
	for _, size in ipairs(RTX.Graphics.GetDisplayModes()) do
		local width, height = math.floor(size.x), math.floor(size.y)
		local fits = width <= monitor.x and height <= monitor.y
		-- a window as large as the screen is the maximised one
		if mode == WINDOWED then
			fits = width < monitor.x and height < monitor.y
		end
		if fits and width >= 1280 and height >= 720 then
			list[#list + 1] = { width, height }
		end
	end
	return list
end

Graphics.apply()
-- Test runs place their own window (RTX_WINDOW)
if not os.getenv("RTX_WINDOW") and (Graphics.mode ~= WINDOWED or Graphics.width > 0) then
	Graphics.display(Graphics.mode, Graphics.width, Graphics.height)
end

return Graphics
