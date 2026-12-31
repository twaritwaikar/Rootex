-- Works the Graphics page by keys and by a pretend pad: every row both ways, the keep or revert
-- question, Reset to defaults and Back. Look for "[gfx] RESULT PASS" in the log; "[gfx] shot <name>
-- <folder>" says where each picture went (the feedback capture, under feedback/).
--
-- Run it from the start menu with RTX_MENU=1, and again in a level's scene for the pause menu.
-- Set RTX_SAVE_DIR to an empty folder. GFX_STEPS picks what runs (default "rows,display,reset"):
--   rows     each setting, checked against graphics.cfg
--   display  window modes and sizes, through Keep and Revert. It never asks for exclusive fullscreen
--   reset    Reset to defaults and Back
--   effects  in a level: a picture of the scene with each effect on and off
--   keep     leaves a mix of settings behind for a later run with "kept"
--   kept     those settings are still there, from the file and on the page
--   scene    Low shadows set in the menu survive loading a level and coming back
local failures = 0
local function log(...)
	print("[gfx] " .. table.concat({ ... }, " "))
end
local function check(ok, what)
	if not ok then
		failures = failures + 1
	end
	log(ok and "ok  " or "FAIL", what)
end

local dt = 0
local function frames(n)
	for _ = 1, n or 1 do
		coroutine.yield()
	end
end
local function wait(seconds)
	local t = 0
	while t < seconds do
		coroutine.yield()
		t = t + dt
	end
end
local function waitFor(seconds, what, fn)
	local t = 0
	while not fn() do
		if t > seconds then
			check(false, "timed out waiting for " .. what)
			error("stopped")
		end
		coroutine.yield()
		t = t + dt
	end
end

local function shot(name)
	Feedback.open()
	frames(3)
	Feedback.text(name)
	local folder = Feedback.save()
	log("shot", name, tostring(folder))
	frames(3)
end

local usePad = false
-- the same press for both menus: the start menu's names, or the level's
local KEYS = {
	up = { "MenuUp", "RaidUp", "up" },
	down = { "MenuDown", "RaidDown", "down" },
	left = { "MenuLeft", "NavLeft", "left" },
	right = { "MenuRight", "NavRight", "right" },
	take = { "MenuConfirm", "RaidConfirm", "a" },
	back = { "MenuBack", "RaidEscape", "b" },
}
local function tap(name)
	local key = KEYS[name]
	if usePad then
		RaidInput.fake = { [key[3]] = true }
		frames(2)
		RaidInput.fake = {}
	elseif RaidMenu then
		RaidMenu.injected[key[1]] = true
	else
		RaidDirector.injected[key[2]] = true
	end
	frames(4)
end

local function page()
	if RaidMenu then
		return RaidMenu.graphics
	end
	return RaidDirector.pause.graphics
end

local ROW = { quality = 1, mode = 2, resolution = 3, vsync = 4, cap = 5, ao = 6, aa = 7, bloom = 8,
	shadows = 9, reflections = 10, collage = 11, reset = 12, back = 13 }

local function goTo(row)
	for _ = 1, 20 do
		if page().selected == ROW[row] then
			return
		end
		tap("down")
	end
	error("no row " .. row)
end

local function openPage()
	if RaidMenu then
		local function pick(label)
			for _ = 1, 10 do
				local item = RaidMenu.items[RaidMenu.selected]
				if item.label == label then
					tap("take")
					return
				end
				tap("down")
			end
			error("no menu row " .. label)
		end
		if not RaidMenu.items[1] or RaidMenu.items[#RaidMenu.items].label ~= "Back" then
			pick("Settings")
		end
		pick("Graphics")
	else
		if not RaidDirector.pause.open then
			tap("back")
		end
		check(RaidDirector.pause.open, "the pause menu opens")
		-- Graphics is third from the end: go to the top row, then up round the list
		for _ = 1, 20 do
			if RaidDirector.pause.selected == 1 then
				break
			end
			tap("down")
		end
		for _ = 1, 3 do
			tap("up")
		end
		tap("take")
	end
	wait(0.5)
	check(page().open, "the Graphics page opens")
end

local function file()
	local handle = io.open(os.getenv("RTX_SAVE_DIR") .. "\\graphics.cfg", "rb")
	local values = {}
	if handle then
		for name, value in handle:read("*a"):gmatch("(%a+) = (%d+)") do
			values[name] = tonumber(value)
		end
		handle:close()
	end
	return values
end

local function size()
	local s = RTX.Graphics.GetWindowSize()
	return string.format("%dx%d", s.x, s.y)
end

-- each setting all the way round, both ways
local function rows(where)
	local keys = { "vsync", "cap", "ao", "aa", "bloom", "shadows", "reflections", "collage" }
	for _, key in ipairs(keys) do
		goTo(key)
		local start = RaidGraphics[key]
		for _, direction in ipairs({ "right", "left" }) do
			for i = 1, #RaidGraphics.VALUES[key] do
				local before = RaidGraphics[key]
				tap(direction)
				check(RaidGraphics[key] ~= before and file()[key] == RaidGraphics[key],
					string.format("%s %s %s: %d -> %d, saved", where, key, direction, before, RaidGraphics[key]))
				wait(0.3)
				if direction == "right" then
					shot(string.format("%s-%s-%d", where, key, RaidGraphics[key]))
				end
			end
			check(RaidGraphics[key] == start, where .. " " .. key .. " comes round " .. direction)
		end
	end
	goTo("quality")
	for _, direction in ipairs({ "right", "left" }) do
		for _ = 1, 3 do
			tap(direction)
			local index = RaidGraphics.preset()
			check(index ~= nil and file().shadows == RaidGraphics.shadows,
				where .. " quality " .. direction .. ": " .. tostring(index and RaidGraphics.PRESETS[index].name))
			wait(0.5)
			shot(string.format("%s-quality-%s-%s", where, direction, tostring(index)))
		end
	end
end

local function display(where)
	goTo("mode")
	-- Borderless, kept
	tap("right")
	check(page().mode == 1 and RaidGraphics.mode == 0, where .. " mode is only picked until Enter")
	tap("take")
	wait(1.0)
	check(page().asking ~= nil, where .. " borderless asks to be kept")
	log(where, "borderless", size())
	shot(where .. "-borderless-ask")
	tap("left")
	tap("take")
	check(RaidGraphics.mode == 1 and file().mode == 1, where .. " borderless is kept and saved")
	wait(0.5)
	shot(where .. "-borderless-kept")
	-- back to a window, reverted by Back
	tap("left")
	check(page().mode == 0, where .. " mode goes left")
	tap("take")
	wait(1.0)
	tap("back")
	wait(1.0)
	check(RaidGraphics.mode == 1 and page().mode == 1 and not page().asking, where .. " Back reverts")
	shot(where .. "-reverted")
	-- a window, left to time out
	tap("left")
	tap("take")
	waitFor(20, "the question to time out", function() return not page().asking end)
	check(RaidGraphics.mode == 1, where .. " the question times out and reverts")
	-- kept
	tap("left")
	tap("take")
	wait(1.0)
	tap("left")
	tap("take")
	wait(0.5)
	check(RaidGraphics.mode == 0 and file().mode == 0, where .. " windowed is kept")
	log(where, "windowed", size())
	-- Display and back again leaves nothing to apply
	tap("right")
	tap("left")
	check(not page():displayChanged(), where .. " Display right then left changes nothing")

	goTo("resolution")
	local sizes = RaidGraphics.resolutions(0)
	log(where, "window sizes offered", tostring(#sizes))
	for _, step in ipairs({ "left", "right", "right" }) do
		tap(step)
		if page():displayChanged() then
			local wanted = page().width
			tap("take")
			wait(1.0)
			log(where, "resolution", page().width .. "x" .. page().height, "window", size())
			check(wanted == 0 or size() == page().width .. "x" .. page().height, where .. " the window has that size")
			shot(string.format("%s-size-%d", where, page().width))
			tap("left")
			tap("take")
			wait(0.5)
			check(RaidGraphics.width == wanted and file().width == wanted, where .. " the size is saved")
			shot(string.format("%s-size-%d-kept", where, wanted))
		end
	end
	-- a kept size survives a look at Display
	goTo("mode")
	tap("right")
	tap("left")
	check(not page():displayChanged(), where .. " Display and back keeps the chosen size")
end

local function reset(where)
	goTo("bloom")
	tap("right")
	goTo("cap")
	tap("right")
	goTo("reset")
	tap("take")
	wait(0.5)
	if page().asking then
		tap("left")
		tap("take")
	end
	local g = RaidGraphics
	check(g.ao == 2 and g.aa == 1 and g.bloom == 1 and g.shadows == 2 and g.reflections == 1 and g.collage == 1
		and g.vsync == 0 and g.cap == 0 and g.mode == 0 and g.width == 0, where .. " Reset to defaults")
	check(file().bloom == 1 and file().cap == 0 and file().mode == 0, where .. " the defaults are saved")
	wait(1.0)
	shot(where .. "-reset")
	goTo("back")
	tap("take")
	check(not page().open, where .. " the Back row closes the page")
	wait(0.3)
	shot(where .. "-back")
	openPage()
	tap("back")
	check(not page().open, where .. " Esc or B closes the page")
	openPage()
end

local EFFECTS = { ao = 2, aa = 1, bloom = 1, shadows = 2, reflections = 1, collage = 1 }

local function effects()
	wait(6.0)
	-- hold the level still under the pause menu, and take the menu off the picture
	tap("back")
	RaidDirector.hud:show("pause", false)
	for _, key in ipairs({ "ao", "aa", "bloom", "shadows", "reflections", "collage" }) do
		for _, value in ipairs(RaidGraphics.VALUES[key]) do
			RaidGraphics.set(key, value)
			wait(0.6)
			shot(string.format("fx-%s-%d", key, value))
		end
		RaidGraphics.set(key, EFFECTS[key])
	end
	-- the same settings twice: how much two pictures differ by themselves
	for i = 1, 2 do
		wait(0.6)
		shot("fx-still-" .. i)
	end
end

local MIX = { ao = 1, aa = 0, bloom = 0, shadows = 1, reflections = 0, collage = 0, vsync = 1, cap = 60 }

local function run()
	wait(3.0)
	RaidInput.fake = {}
	local steps = os.getenv("GFX_STEPS") or "rows,display,reset"
	local where = RaidMenu and "menu" or "pause"
	for step in steps:gmatch("%a+") do
		if step == "effects" then
			effects()
		elseif step == "keep" then
			for key, value in pairs(MIX) do
				RaidGraphics.set(key, value)
			end
			check(file().cap == 60, "the mix is saved")
		elseif step == "kept" then
			for key, value in pairs(MIX) do
				check(RaidGraphics[key] == value, key .. " is " .. value .. " after a restart")
			end
			openPage()
			shot(where .. "-kept")
		elseif step == "scene" then
			openPage()
			goTo("shadows")
			tap("left")
			local low = RaidGraphics.shadows
			shot("scene-menu")
			RTX.LoadScene("game/stealth/scenes/raid.scene.json", {})
			waitFor(30, "the level", function() return RaidDirector and not RaidMenu end)
			wait(5.0)
			check(RaidGraphics.shadows == low, "shadows are kept in the level")
			openPage()
			shot("scene-level")
			goTo("shadows")
			tap("right")
			wait(1.0)
			shot("scene-level-changed")
			tap("back")
			RTX.LoadScene("game/stealth/scenes/menu.scene.json", {})
			waitFor(30, "the menu", function() return RaidMenu and RaidMenu.items end)
			wait(3.0)
			openPage()
			shot("scene-menu-again")
		else
			for _, pad in ipairs({ false, true }) do
				usePad = pad
				local name = where .. (pad and "-pad" or "-keys")
				if not page() or not page().open then
					openPage()
				end
				if step == "rows" then
					rows(name)
				elseif step == "display" then
					display(name)
				else
					reset(name)
				end
			end
			usePad = false
		end
	end
end

local routine = coroutine.create(run)
function update(ms)
	dt = math.min(ms / 1000, 0.05)
	if coroutine.status(routine) == "dead" then
		return
	end
	local ok, problem = coroutine.resume(routine)
	if not ok then
		check(false, tostring(problem))
	end
	if coroutine.status(routine) == "dead" then
		log("RESULT", failures == 0 and "PASS" or ("FAIL " .. failures))
	end
end
