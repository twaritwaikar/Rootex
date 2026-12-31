-- Plays the game with a pretend pad (RaidInput.fake, scripts/input.lua) and nothing else: opening, menu,
-- exploring, pause, unplugging, a surprise attack, a fight by its skills and notes, the boss and the
-- conversation after it. Run from the opening with RTX_MENU=1 and RTX_CINEMATIC=1; look for
-- "[pad] RESULT PASS" in the log. It saves pictures through the feedback capture, under feedback/.
-- Set RTX_SAVE_DIR to an empty folder first: it starts a game in a slot, loads it and goes through deleting.
-- Only two things are not done with the pad: standing the player next to the warden and at the goal,
-- and lowering the boss's health.
local failures = 0
local function log(...)
	print("[pad] " .. table.concat({ ... }, " "))
end
local function check(ok, what)
	if not ok then
		failures = failures + 1
	end
	log(ok and "ok  " or "FAIL", what)
end

local dt = 0
local totalParried = 0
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
	while t < seconds do
		if fn() then
			return true
		end
		coroutine.yield()
		t = t + dt
	end
	check(false, "timed out waiting for " .. what)
	error("stopped")
end

local pad = {}
local function hold(name, value)
	pad[name] = value
end
local function tap(name)
	pad[name] = name == "rt" and 1 or true
	frames(2)
	pad[name] = nil
	frames(3)
end

local function shot(name)
	Feedback.open()
	frames(3)
	Feedback.text(name)
	local folder = Feedback.save()
	log("shot", name, tostring(folder))
	frames(3)
end

-- the button for a note: the face buttons and the d-pad turn about
local NOTE = { up = { "y", "up" }, left = { "x", "left" }, down = { "a", "down" }, right = { "b", "right" },
	parry = { "rb", "lb" } }

local function fight(d, label)
	local turns, grades, pressed, notesShot, parried = 0, {}, {}, false, 0
	while d.state == "battle" do
		local v = d.battleView
		local b = v.battle
		if v.show then
			wait(1.0)
			shot(label .. " victory")
			tap("a")
			waitFor(20, "the victory scene to end", function() return d.state ~= "battle" end)
		elseif v.menuOpen and b.phase == "command" and v.commandAge > 0.8 then
			turns = turns + 1
			if turns == 1 then
				local before = v.selected
				tap("down")
				check(v.selected ~= before, "d-pad moves the skill menu")
				hold("ly", 1)
				frames(3)
				hold("ly", nil)
				frames(3)
				check(v.selected == before, "left stick moves the skill menu back")
				shot(label .. " skill menu")
				tap("start")
				check(d.pause.open, "Start pauses while a skill is chosen")
				tap("b")
				check(not d.pause.open, "B resumes the fight")
			end
			tap("a")
			waitFor(3, "a skill to be taken", function() return not v.menuOpen or d.state ~= "battle" end)
		else
			local action = (b.phase == "player" and b.action) or (b.phase == "enemy" and b.attack)
			if action then
				for _, note in ipairs(action.notes) do
					if not pressed[note] and note.grade then
						pressed[note] = true
					end
					if not pressed[note] and b.clock >= note.time - 0.02 then
						pressed[note] = true
						local n = 0
						for _ in pairs(pressed) do
							n = n + 1
						end
						local button = NOTE[note.key][n % 2 + 1]
						-- every other enemy note is parried
						if b.phase == "enemy" and n % 2 == 0 then
							button = "rb"
						end
						pad[button] = true
						frames(1)
						pad[button] = nil
						grades[note.grade or "none"] = (grades[note.grade or "none"] or 0) + 1
						if button == "rb" and note.grade == "perfect" then
							parried = parried + 1
							totalParried = totalParried + 1
						end
					elseif not notesShot and not note.grade and note.time - b.clock < 0.6 then
						notesShot = true
						shot(label .. " notes")
					end
				end
			end
			coroutine.yield()
		end
	end
	log(label, "turns", turns, "perfect", grades.perfect or 0, "good", grades.good or 0, "miss", grades.miss or 0,
		"none", grades.none or 0, "parried", parried)
	check((grades.perfect or 0) + (grades.good or 0) > 0, label .. ": notes are hit with pad buttons")
end

local function run()
	waitFor(60, "the opening", function() return RaidInput and RaidOpening end)
	RaidInput.fake = pad
	wait(1.5)
	hold("a", true)
	waitFor(10, "holding A to skip the opening", function() return RaidMenu end)
	hold("a", nil)
	check(true, "holding A skips the opening")

	local menu = RaidMenu
	wait(2.0)
	assert(not dofile("game/stealth/scripts/save.lua").hasAny(), "RTX_SAVE_DIR must name an empty folder")
	local function goTo(label)
		for _ = 1, #menu.items do
			if menu.items[menu.selected].label == label then
				return true
			end
			tap("down")
		end
		check(false, "no row " .. label)
	end
	goTo("Settings")
	check(RaidInput.device == "pad", "the pad's glyphs are up after a button")
	shot("menu")
	tap("a")
	check(menu.page == "settings", "A opens Settings")
	goTo("Look speed")
	local look = RaidSettings.look
	tap("right")
	check(RaidSettings.look == look + 10, "d-pad changes a setting")
	tap("left")
	shot("settings")
	-- the graphics page, from the menu and later from the pause menu
	local function graphics(page, where)
		check(page.open, "A opens Graphics from " .. where)
		tap("down")
		for _ = 1, 4 do
			tap("down")
		end
		local ao = RaidGraphics.ao
		tap("right")
		check(RaidGraphics.ao ~= ao, "d-pad changes a graphics setting in " .. where)
		tap("left")
		check(RaidGraphics.ao == ao, "and back")
		shot("graphics " .. where)
		tap("b")
		check(not page.open, "B leaves Graphics")
	end
	goTo("Graphics")
	tap("a")
	graphics(menu.graphics, "the start menu")
	check(menu.page == "settings", "back on Settings")
	tap("b")
	check(menu.page == "main", "B goes back")
	goTo("New Game")
	tap("a")
	check(menu.page == "new", "A opens the save slots")
	shot("new game slots")
	tap("a")

	waitFor(120, "the level", function() return RaidDirector and RaidDirector.state == "intro" end)
	local d = RaidDirector
	wait(2.0)
	shot("opening card")
	tap("a")
	tap("a")
	waitFor(5, "the card to close", function() return d.state == "play" end)

	-- the stick
	local function walk(x, y, seconds)
		local px, pz = d.player.x, d.player.z
		hold("lx", x)
		hold("ly", y)
		wait(0.3)
		local sx, sz = d.player.x, d.player.z
		wait(seconds)
		local speed = math.sqrt((d.player.x - sx) ^ 2 + (d.player.z - sz) ^ 2) / seconds
		hold("lx", nil)
		hold("ly", nil)
		wait(0.3)
		d.player.x, d.player.z = px, pz
		return speed
	end
	for _, warden in ipairs(d.wardens) do
		warden.asleep = true
	end
	local still = walk(0.15, 0.1, 0.5)
	local half = walk(0, 0.55, 0.8)
	local full = walk(0, 1, 0.8)
	hold("ly", 1)
	wait(0.2)
	tap("ls")
	wait(0.3)
	check(d.player.running, "clicking the left stick runs")
	hold("ly", nil)
	wait(0.3)
	hold("rt", 1)
	local ran = walk(0, 1, 0.8)
	hold("rt", nil)
	log(string.format("speeds: inside the dead zone %.2f, half %.2f, full %.2f, right trigger %.2f",
		still, half, full, ran))
	check(still < 0.05, "the dead zone holds the player still")
	check(half > 0.1 and half < full * 0.85, "a half pushed stick walks slower")
	check(ran > full * 1.3, "the right trigger runs")
	local yaw, pitch = d.yaw, d.pitch
	hold("rx", 1)
	wait(0.6)
	hold("rx", nil)
	check(yaw - d.yaw > 0.8, "right stick turns the camera right")
	hold("ry", 1)
	wait(0.4)
	hold("ry", nil)
	check(d.pitch > pitch + 0.1, "right stick tilts the camera")
	hold("rx", 0.1)
	yaw = d.yaw
	wait(0.4)
	hold("rx", nil)
	check(math.abs(d.yaw - yaw) < 0.001, "camera dead zone")
	shot("exploring")

	tap("start")
	check(d.pause.open, "Start pauses")
	tap("down")
	local volume = RaidSettings.master
	tap("left")
	check(RaidSettings.master == volume - 10, "pause menu changes the volume")
	tap("right")
	shot("pause")
	for _ = 1, 5 do
		tap("down")
	end
	tap("a")
	graphics(d.pause.graphics, "the pause menu")
	check(d.pause.open, "back on the pause menu")
	tap("start")
	check(not d.pause.open, "Start resumes")
	hold("connected", false)
	frames(4)
	check(d.pause.open, "unplugging the pad in use pauses")
	hold("connected", nil)
	frames(4)
	tap("a")
	check(not d.pause.open, "plugged back in, A resumes")

	-- a surprise attack
	local warden = d.wardens[1]
	warden.asleep = false
	local fx, fz = -math.sin(warden.yaw), -math.cos(warden.yaw)
	d.player.x, d.player.z, d.player.yaw = warden.x - fx * 1.2, warden.z - fz * 1.2, warden.yaw
	d:placePlayer()
	frames(3)
	shot("surprise prompt")
	tap("x")
	waitFor(20, "the fight", function() return d.state == "battle" end)
	fight(d, "warden")
	waitFor(20, "to be back exploring", function() return d.state == "play" end)
	check(true, "the warden fight is won and left")
	check((RaidInput.rumbled or 0) > 0, "the pad rumbled")

	-- out to the menu by the pause menu, round the save pages, and on again from the slot
	wait(2.5)
	tap("start")
	check(d.pause.open, "Start pauses after a fight")
	tap("up")
	shot("pause main menu")
	tap("a")
	waitFor(60, "the start menu", function() return RaidMenu and RaidMenu ~= menu and RaidMenu.items end)
	menu = RaidMenu
	wait(2.0)
	check(menu.items[menu.selected].label == "Continue", "the menu offers Continue")
	goTo("Load Game")
	tap("a")
	check(menu.page == "load", "A opens Load Game")
	shot("load slots")
	goTo("Delete a Save")
	tap("a")
	check(menu.page == "delete", "A opens Delete a Save")
	tap("a")
	check(menu.page == "erase" and menu.items[menu.selected].label == "No, keep it", "deleting asks, No chosen")
	shot("delete question")
	tap("a")
	check(menu.page == "delete", "No goes back to the slots")
	tap("b")
	tap("b")
	check(menu.page == "main", "B backs out to the first page")
	goTo("Continue")
	local old = d
	tap("a")
	waitFor(120, "the loaded level", function()
		return RaidDirector and RaidDirector ~= old and RaidDirector.state == "intro"
	end)
	d = RaidDirector
	wait(2.0)
	tap("a")
	tap("a")
	waitFor(5, "the card to close", function() return d.state == "play" end)
	check(d.wardens[1].asleep, "Continue loads the checkpoint")

	-- the boss, and the conversation after
	for _, other in ipairs(d.wardens) do
		other.asleep = true
	end
	wait(1.0)
	local level = dofile("game/stealth/scripts/levels/raid.lua")
	d.player.x, d.player.z = level.goal[1], level.goal[2]
	waitFor(20, "the boss", function() return d.state == "battle" end)
	waitFor(60, "the boss's first turn", function() return d.battleView.menuOpen end)
	d.battleView.battle.enemies[1].hp = 1
	fight(d, "boss")
	waitFor(30, "the conversation", function() return d.state == "cutscene" end)
	wait(3.0)
	local choiceShot, lines = false, 0
	while d.state == "cutscene" do
		local node = d.node
		if node and node.choices and not choiceShot then
			choiceShot = true
			tap("a")
			wait(1.0)
			if d.node == node then
				if node.choices[2] then
					tap("down")
					check(d.picked == 2, "d-pad moves between answers")
					tap("up")
				end
				shot("choices")
				tap("a")
			end
		else
			tap("a")
		end
		lines = lines + 1
		wait(0.4)
		if lines > 60 then
			break
		end
	end
	check(totalParried > 0, "RB parries")
	check(choiceShot, "an answer was chosen with the pad")
	check(d.state ~= "cutscene", "the conversation ends")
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
