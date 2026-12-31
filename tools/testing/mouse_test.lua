-- Turns the exploring camera with a pretend mouse (RTX.InjectMouseDelta, test runs only), clicks it
-- (RTX.InjectMouseClick), and checks that nothing else does: the mouse is held but does nothing in a fight and a conversation, and is free on the
-- opening card, in pause and feedback, with the debug panel's cursor and in the start menu. The real cursor
-- is never touched. Run in raid.scene.json with RTX_SAVE_DIR set to an
-- empty folder; look for "[mouse] RESULT PASS" in the log.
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

local function ignored(what, held)
	local yaw, pitch = move(300, -120)
	check(RTX.IsMouseCaptured() == held and yaw == 0 and pitch == 0,
		string.format("%s: %s, turned %.4f, tilted %.4f", what, held and "held" or "free", yaw, pitch))
end
local function still(what)
	ignored(what, false)
end

local function near(value, expected)
	return math.abs(value - expected) < 1e-4
end

-- Clicks, and tells whether the game got the click
local function click()
	RTX.InjectMouseClick()
	frames(1)
	return RTX.WasMouseClicked()
end

local function explore()
	waitFor(3000, "the level", function() return RaidDirector and RaidDirector.state == "intro" end)
	local d = RaidDirector
	frames(10)
	still("opening card")
	waitFor(600, "exploring", function()
		if d.state == "intro" then
			d.injected.RaidConfirm = true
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
	check(RTX.IsMouseCaptured(), "exploring captures the mouse")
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
	d.injected.RaidEscape = true
	from = d.yaw
	frames(5)
	check(not d.pause.open and RTX.IsMouseCaptured() and d.yaw == from, "resumed without a jump")

	RTX.SetMouseShown(true)
	still("cursor shown (debug panel)")
	RTX.SetMouseShown(false)
	from = d.yaw
	frames(3)
	check(RTX.IsMouseCaptured() and d.yaw == from, "captured again without a jump")

	Feedback.open()
	frames(3)
	still("feedback")
	Feedback.cancel()
	frames(3)
	check(RTX.IsMouseCaptured(), "captured after feedback")

	d:startCapture()
	frames(3)
	ignored("conversation", true)

	d:restart()
	waitFor(3000, "the restart", function() return RaidDirector and RaidDirector ~= d end)
	d = explore()
	check(near(move(100, 0), -100 * rate), "turns again after a restart")

	d:engage(d.wardens[1], "ambush")
	frames(3)
	ignored("going into a fight", true)
	waitFor(1200, "the fight", function() return d.state == "battle" end)
	frames(60)
	ignored("fight", true)
	waitFor(3000, "a skill to choose", function() return d.battleView.menuOpen end)
	check(click(), "a click in the fight is the parry")
	frames(1)
	check(not RTX.WasMouseClicked(), "a click lasts one frame")
	d.injected.RaidEscape = true
	frames(3)
	check(d.pause.open, "paused in the fight")
	still("pause menu in a fight")
	check(not click(), "no parry from a click in pause")
	d.injected.RaidEscape = true
	frames(5)
	check(not d.pause.open, "resumed the fight")
	check(not RTX.WasMouseClicked(), "the click in pause is not kept")
	RTX.SetMouseShown(true)
	frames(2)
	check(not click(), "no parry from a click on the debug panel")
	RTX.SetMouseShown(false)
	frames(2)
	Feedback.open()
	frames(3)
	check(not click(), "no parry from a click in feedback")
	Feedback.cancel()
	frames(3)
	ignored("fight again", true)

	d:load("game/stealth/scenes/menu.scene.json")
	waitFor(3000, "the menu", function() return RaidMenu and RaidMenu.items end)
	frames(30)
	check(not RTX.IsMouseCaptured(), "the start menu leaves the mouse free")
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
