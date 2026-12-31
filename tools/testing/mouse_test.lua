-- Turns the exploring camera with a pretend mouse (RTX.InjectMouseDelta), then points at and clicks every
-- screen which takes it (RTX.InjectMouseMove and InjectMouseButton), checking what the pointer is on each:
-- held (exploring, timed notes, where a left click parries: RTX.InjectMouseClick), a cursor kept in the window (card, conversation, choosing a skill) or free
-- (pause, graphics, debug panel, feedback, start menu), and that a resting cursor and stray clicks do
-- nothing. Test runs only: the real cursor is never touched. Run in raid.scene.json with RTX_SAVE_DIR set
-- to an empty folder; look for "[mouse] RESULT PASS" in the log.
local failures = 0
local function log(...)
	print("[mouse] " .. table.concat({ ... }, " "))
end
local function check(ok, what)
	if not ok then
		failures = failures + 1
	end
	log(ok and "ok  " or "FAIL", what)
end

local function frames(n)
	for _ = 1, n or 1 do
		coroutine.yield()
	end
end
local function waitFor(count, what, fn)
	for _ = 1, count do
		if fn() then
			return
		end
		coroutine.yield()
	end
	check(false, "timed out waiting for " .. what)
	error("stopped")
end

-- Moves the mouse and returns how far the camera turned and tilted
local function move(x, y)
	local d = RaidDirector
	local yaw, pitch = d.yaw, d.pitch
	RTX.InjectMouseDelta(x, y)
	frames(3)
	return d.yaw - yaw, d.pitch - pitch
end

-- What the pointer is, as the engine has it: "held", "window" or "free"
local function pointer()
	if RTX.IsMouseCaptured() then
		return (not RTX.IsMouseShown() and not RTX.IsMouseConfined()) and "held" or "mixed"
	end
	if not RTX.IsMouseShown() then
		return "hidden"
	end
	return RTX.IsMouseConfined() and "window" or "free"
end
local function is(mode, what)
	check(pointer() == mode, string.format("%s: pointer %s", what, pointer()))
end

-- Movement turns nothing
local function ignored(what, mode)
	local yaw, pitch = move(300, -120)
	check(pointer() == mode and yaw == 0 and pitch == 0,
		string.format("%s: %s, turned %.4f, tilted %.4f", what, pointer(), yaw, pitch))
end
local function still(what, mode)
	ignored(what, mode or "free")
end

-- Sweeps the cursor over the window until it is moved onto what has this hit; returns where
local function find(hit)
	for y = 6, 1200, 14 do
		for x = 6, 2000, 22 do
			RTX.InjectMouseMove(x, y)
			if RaidMouse.pendingHover == hit then
				return x, y
			end
		end
	end
	check(false, "nothing to point at for " .. hit)
	error("stopped")
end
local function press(x, y)
	RTX.InjectMouseMove(x, y)
	RTX.InjectMouseButton(x, y, true)
end
local function release(x, y)
	RTX.InjectMouseMove(x, y)
	RTX.InjectMouseButton(x, y, false)
end
local function click(x, y)
	press(x, y)
	release(x, y)
	frames(3)
end
-- What is moved onto may shift as it is chosen, so it is looked for again
local function settle(hit)
	frames(2)
	find(hit)
	frames(20)
	local x, y = find(hit)
	-- inside it rather than on its edge, which bobs with the beat
	x, y = x + 8, y + 12
	RTX.InjectMouseMove(x, y)
	frames(3)
	return x, y
end
local function clickOn(hit)
	local x, y = settle(hit)
	click(x, y)
	return x, y
end

local function near(value, expected)
	return math.abs(value - expected) < 1e-4
end

-- Clicks as the parry reads it, and tells whether the game got the click
local function parry()
	RTX.InjectMouseClick()
	frames(1)
	return RTX.WasMouseClicked()
end

local function explore()
	waitFor(3000, "the level", function() return RaidDirector and RaidDirector.state == "intro" end)
	local d = RaidDirector
	frames(10)
	still("opening card", "window")
	waitFor(600, "exploring", function()
		if d.state == "intro" then
			click(200, 200)
		end
		frames(5)
		return d.state == "play"
	end)
	for _, warden in ipairs(d.wardens) do
		warden.asleep = true
	end
	frames(10)
	return d
end

local function run()
	local d = explore()
	is("held", "exploring")
	click(300, 300)
	check(d.state == "play" and not d.pause.open, "a click while exploring does nothing")
	local rate = 0.0022 * (0.2 + RaidSettings.mouse / 100 * 1.6)

	local yaw, pitch = move(100, 0)
	check(near(yaw, -100 * rate) and pitch == 0, string.format("100 counts right: turned %.4f rad", yaw))
	yaw, pitch = move(-100, 0)
	check(near(yaw, 100 * rate), string.format("100 counts left: turned %.4f rad", yaw))
	yaw, pitch = move(0, -50)
	check(near(pitch, 50 * rate) and yaw == 0, string.format("50 counts up: tilted %.4f rad", pitch))
	move(0, 50)

	-- the same way in one frame or in ten
	local from = d.yaw
	for _ = 1, 10 do
		RTX.InjectMouseDelta(10, 0)
		frames(1)
	end
	frames(3)
	check(near(d.yaw - from, -100 * rate), string.format("10 frames of 10 counts: turned %.4f rad", d.yaw - from))

	move(0, -100000)
	local high = d.pitch
	move(0, 100000)
	log(string.format("tilt range %.3f to %.3f rad", d.pitch, high))
	check(high > d.pitch and move(0, 100) == 0 and select(2, move(0, 100)) == 0, "tilt stops at the limits")
	move(0, -100)

	local setting = RaidSettings.mouse
	RaidSettings.mouse = 100
	yaw = move(100, 0)
	check(near(yaw, -100 * 0.0022 * 1.8), string.format("Mouse speed 100: turned %.4f rad", yaw))
	RaidSettings.mouse = setting

	d.injected.RaidEscape = true
	frames(3)
	check(d.pause.open, "paused")
	still("pause menu")

	-- pointing, resting, and the arrows of a setting
	local x, y = find("pause:4")
	frames(3)
	check(d.pause.selected == 4, "moving onto a row chooses it: " .. d.pause.selected)
	d.injected.RaidDown = true
	frames(3)
	RTX.InjectMouseMove(x, y)
	RTX.InjectMouseMove(x + 1, y)
	frames(5)
	check(d.pause.selected == 5, "a resting cursor leaves the keys their row: " .. d.pause.selected)
	local volume = RaidSettings.master
	clickOn("less:2")
	check(RaidSettings.master == volume - 10, "the left arrow lowers the volume: " .. RaidSettings.master)
	clickOn("more:2")
	check(RaidSettings.master == volume, "the right arrow raises it again")

	-- the graphics page
	clickOn("pause:7")
	check(d.pause.graphics.open, "Graphics opens by a click")
	local Graphics = dofile("game/stealth/scripts/graphics.lua")
	x, y = find("gfx:4")
	frames(3)
	check(d.pause.graphics.selected == 4, "moving onto a graphics row chooses it")
	local vsync = Graphics.vsync
	clickOn("gfxmore:4")
	check(Graphics.vsync ~= vsync, "an arrow changes VSync")
	clickOn("gfx:4")
	check(Graphics.vsync == vsync, "a click on the row changes it back")
	clickOn("gfx:13")
	check(not d.pause.graphics.open and d.pause.open, "Back returns to pause")

	from = d.yaw
	clickOn("pause:1")
	check(not d.pause.open and d.state == "play", "Resume by a click")
	is("held", "resumed")
	check(d.yaw == from, "resumed without a jump")

	-- pressed on one screen, let go on another
	d.injected.RaidEscape = true
	frames(3)
	x, y = find("pause:9")
	frames(2)
	press(x, y)
	d.injected.RaidEscape = true
	frames(3)
	d.injected.RaidEscape = true
	frames(3)
	release(x, y)
	frames(3)
	check(d.pause.open and d.state == "play", "a press from before the menu closed takes nothing")

	-- the debug panel
	d.injected.RaidEscape = true
	frames(3)
	d.injected.RaidDebug = true
	frames(3)
	check(d.debug.open, "debug panel open")
	still("debug panel")
	click(x, y)
	press(x, y)
	d.injected.RaidDebug = true
	frames(3)
	release(x, y)
	frames(3)
	check(not d.debug.open and not d.pause.open and d.state == "play", "clicks in the debug panel do nothing else")
	is("held", "debug panel closed")

	Feedback.open()
	frames(3)
	still("feedback")
	press(x, y)
	Feedback.cancel()
	frames(3)
	release(x, y)
	frames(3)
	check(d.state == "play" and not d.pause.open, "a click in feedback does nothing else")
	is("held", "after feedback")

	d:startCapture()
	frames(3)
	ignored("conversation", "window")
	local function rolled()
		waitFor(900, "the line", function() return not d.ui:typing() end)
		frames(5)
	end
	local lines = 0
	for _ = 1, 40 do
		if d.node.choices then
			break
		end
		local node = d.node
		click(400, 150)
		if d.node ~= node then
			lines = lines + 1
		end
		frames(10)
	end
	check(lines > 0 and d.node.choices ~= nil, "clicks go through to the replies: " .. lines .. " lines")
	rolled()

	-- arrows and the wheel move the highlight, and leave the camera alone
	local count, yaw = #d.node.choices, d.yaw
	local function marked(i)
		return d.picked == i and d.hud.document:GetElementById("choice" .. (i - d.first + 1)):IsClassSet("picked")
	end
	check(marked(1), "the first reply is highlighted")
	d.injected.RaidDown = true
	frames(3)
	check(marked(2), "Down moves the highlight")
	d.injected.RaidUp = true
	frames(3)
	check(marked(1), "Up moves it back")
	RTX.InjectMouseWheel(1)
	frames(3)
	check(marked(2), "the wheel moves it: " .. d.picked)
	RTX.InjectMouseWheel(-1)
	frames(3)
	check(marked(1), "and back")
	check(d.yaw == yaw, "the camera stays")

	-- a list too long for the box scrolls
	local node = d.node
	local long = {}
	for i = 1, 5 do
		long[i] = { text = "reply " .. i, next = node.choices[(i - 1) % count + 1].next }
	end
	d:showLine({ speaker = node.speaker, line = node.line, choices = long, ink = node.ink })
	rolled()
	for _ = 1, 3 do
		d.injected.RaidDown = true
		frames(3)
	end
	check(marked(4) and d.first == 2, "the list scrolls down to the highlight: " .. d.picked .. " from " .. d.first)
	d.injected.RaidDown = true
	frames(3)
	d.injected.RaidDown = true
	frames(3)
	check(marked(1) and d.first == 1, "and wraps to the top")
	d.node, d.picked = node, 1
	d:showAnswers()
	rolled()

	local x, y = settle("choice:2")
	check(d.picked == 2, "moving onto a reply marks it")
	click(x, y)
	if d.node == node then
		click(x, y)
	end
	check(d.node ~= node, "a reply is picked by a click")

	d:restart()
	waitFor(3000, "the restart", function() return RaidDirector and RaidDirector ~= d end)
	d = explore()
	check(near(move(100, 0), -100 * rate), "turns again after a restart")

	d:engage(d.wardens[1], "ambush")
	frames(3)
	ignored("going into a fight", "held")
	waitFor(1200, "the fight", function() return d.state == "battle" end)
	waitFor(12000, "a skill to choose", function() return d.battleView.menuOpen end)
	local view = d.battleView
	-- the commands are fired out of the fighter and slam home
	waitFor(3000, "the commands to arrive", function() return view.commandAge > 1.5 end)
	ignored("choosing a skill", "window")
	local x, y = find("cmd:2")
	frames(3)
	check(view.selected == 2, "moving onto a skill chooses it: " .. view.selected)
	d.injected.RaidUp = true
	frames(3)
	RTX.InjectMouseMove(x, y)
	frames(5)
	check(view.selected == 1, "a resting cursor leaves the keys their skill: " .. view.selected)
	click(100, 100)
	check(view.menuOpen, "a click on nothing chooses nothing")
	d.injected.RaidEscape = true
	frames(3)
	check(d.pause.open, "paused in the fight")
	still("pause menu in a fight")
	check(not parry(), "no parry from a click in pause")
	clickOn("pause:1")
	check(not d.pause.open and view.menuOpen, "Resume takes no skill with it")
	x, y = settle("cmd:1")
	press(x, y)
	release(100, 100)
	frames(3)
	check(view.menuOpen, "let go elsewhere, no skill is taken")
	click(x, y)
	check(not view.menuOpen, "a click takes the skill")
	waitFor(600, "the notes", function() return view.battle.phase == "player" end)
	ignored("timed notes", "held")
	frames(30)
	check(parry(), "a click while notes play is the parry")
	frames(1)
	check(not RTX.WasMouseClicked(), "a click lasts one frame")
	-- notes can't be paused, but the debug panel and feedback can come up over them
	d.injected.RaidDebug = true
	frames(3)
	check(not parry(), "no parry from a click on the debug panel")
	d.injected.RaidDebug = true
	frames(3)
	Feedback.open()
	frames(3)
	check(not parry(), "no parry from a click in feedback")
	Feedback.cancel()
	frames(3)
	check(parry(), "parries again after the panel and feedback")

	d:load("game/stealth/scenes/menu.scene.json")
	waitFor(3000, "the menu", function() return RaidMenu and RaidMenu.items end)
	local menu = RaidMenu
	-- by the menu's own clock: its panel slams down, and each page's rows after it
	local function arrived()
		waitFor(3000, "the page", function() return menu.time > 1.5 and menu.pageAge > 1 end)
	end
	arrived()
	is("free", "start menu")
	local function row(label)
		for i, item in ipairs(menu.items) do
			if item.label == label then
				return i
			end
		end
	end
	clickOn("row:" .. row("Settings"))
	check(menu.page == "settings", "Settings by a click")
	arrived()
	local volume = RaidSettings.music
	clickOn("less:2")
	check(RaidSettings.music == volume - 10, "- lowers the music")
	clickOn("more:2")
	check(RaidSettings.music == volume, "+ raises it again")
	x, y = find("row:1")
	frames(3)
	check(menu.selected == 1, "moving onto a row chooses it")
	menu.injected.MenuDown = true
	frames(30)
	check(menu.selected == 2, "a resting cursor leaves the keys their row: " .. menu.selected)
	clickOn("row:" .. row("Graphics"))
	check(menu.graphics.open, "Graphics from the menu")
	clickOn("gfx:13")
	check(not menu.graphics.open, "and back")
	clickOn("row:" .. row("Back"))
	check(menu.page == "main", "Back by a click")
	arrived()
	clickOn("row:" .. row("New Game"))
	check(menu.page == "new", "New Game shows the slots")
	arrived()
	clickOn("row:" .. row("Back"))
	check(menu.page == "main", "and back again")
	arrived()
	clickOn("row:" .. row("Chapters"))
	arrived()
	clickOn("row:2")
	waitFor(3000, "chapter 2", function()
		return RaidDirector and RaidDirector ~= d and RaidDirector.state == "intro"
	end)
	frames(10)
	is("window", "the card of a chapter picked by a click")
end

local routine = coroutine.create(run)
function update()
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
