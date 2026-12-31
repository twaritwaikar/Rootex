-- Plays an instrument duel with a pretend player and logs it. Run with run.ps1 -TestScript in
-- raid.scene.json (the Warden) or ch4_diamond.scene.json (Balthazar); needs the stems.
--   RTX_DUEL_LOG=<file>   what happened, and every slice told to the mixer (tools/testing/duel_sync.py)
--   RTX_DUEL_MISS=<n>     let every n-th note pass (default 7; 0: none)
--   RTX_DUEL_PAD=1        play with a pretend pad
--   RTX_DUEL_NOSTEMS=1    hide the stems: the fight must come out as the usual one ("duel false")
-- Look for "[duel] RESULT PASS" in the run's log.
local out = io.open(os.getenv("RTX_DUEL_LOG") or "duel_test.log", "w")
local MISS = tonumber(os.getenv("RTX_DUEL_MISS") or "7")
local PAD = os.getenv("RTX_DUEL_PAD") == "1"
local function note(...)
	local words = { ... }
	for i, w in ipairs(words) do
		words[i] = tostring(w)
	end
	out:write(table.concat(words, " ") .. "\n")
	out:flush()
end

if os.getenv("RTX_DUEL_NOSTEMS") == "1" then
	local open = io.open
	io.open = function(path, ...)
		if tostring(path):find("/stems/", 1, true) then
			return nil
		end
		return open(path, ...)
	end
end

local t, stepAt, state, started, hooked = 0, 0, "", false, nil
local count, turns, pressed, held, fake, passed = 0, 0, {}, {}, {}, false
-- what is let go on the next frame
local tapped = {}
local KEY = { beat = "RaidSpace", off = "RaidForward", click = "DuelClick" }
local BUTTON = { beat = "rb", off = "lb", click = "rt" }
local PICK = { "x", "y", "b", "lb", "rb" }

local function key(d, name, down)
	if PAD then
		-- the trigger is an axis
		fake[BUTTON[name]] = down and (name == "click" and 1 or true) or nil
	else
		d.held = d.held or {}
		d.held[KEY[name]] = down or nil
		if down then
			d.injected[KEY[name]] = true
		end
	end
end

local function skillFor(battle)
	local tag = battle.move.tag
	local want = tag == "charge" and 4 or tag == "heavy" and 5 or tag == "open" and 3 or tag == "guard" and 2
		or ((turns % 2 == 0) and 1 or 4)
	local options = battle:options()
	return options[want].enabled and want or 1
end

local function hook(view)
	if hooked == view then
		return
	end
	hooked = view
	note("duel", view.duel ~= nil, view.battle.enemies[1].name, view.battle.enemies[1].hp)
	local duel = view.duel
	if not duel then
		return
	end
	local event = duel.event
	duel.event = function(self, e)
		if e.type == "slice" then
			note("slice", e.kind, string.format("%.6f %.6f %.6f", e.at, e.from, e.len), e.part, e.gains[1], e.gains[2],
				self.chart == nil and "" or self.foe.track)
		elseif e.type == "turn_result" then
			note("result", e.log)
		elseif e.type == "note" then
			note("note", e.part, e.key, e.grade)
		elseif e.type == "move" then
			note("move", e.name, e.tag)
		elseif e.type == "victory" or e.type == "lost" then
			note("end", e.type, "peak", self.audio:getPeak(), "clipped", self.audio:getClipped())
		end
		return event(self, e)
	end
end

local function fight(d, dt)
	local view = d.battleView
	hook(view)
	local duel, battle = view.duel, view.battle
	if not duel then
		return
	end
	-- how far the battle's clock is from what has been heard
	if duel.playing and not duel.over and math.floor(t * 2) ~= math.floor((t - dt) * 2) then
		note("clock", string.format("%.3f heard %.3f peak %.3f clipped %d", battle.clock, duel.audio:getPosition(),
			duel.audio:getPeak(), duel.audio:getClipped()))
		passed = passed or battle.turn and battle.turn >= 3
	end
	for name, frames in pairs(tapped) do
		tapped[name] = frames > 0 and frames - 1 or nil
		if frames == 0 then
			key(d, name, false)
		end
	end
	if battle.phase == "command" then
		if not battle.pick and view.menuOpen and view.commandAge > 0.8 then
			turns = turns + 1
			local pick = skillFor(battle)
			if PAD then
				fake[PICK[pick]] = true
				fake.release = PICK[pick]
			else
				d.injected["RaidChoice" .. pick] = true
			end
			note("pick", pick)
		elseif PAD and fake.release then
			fake[fake.release], fake.release = nil, nil
		end
	end
	for _, n in ipairs(battle.notes) do
		-- a press is read on the next frame: half a frame ahead of the note
		if n.part ~= "listen" and not n.grade and not pressed[n] and battle.clock >= n.time - 0.012 then
			pressed[n] = true
			count = count + 1
			if MISS == 0 or count % MISS ~= 0 then
				key(d, n.key, true)
				if n.hold > 0 then
					held[n] = true
				else
					tapped[n.key] = 1
				end
			end
		end
	end
	for n in pairs(held) do
		if battle.clock >= n.time + n.hold - 0.02 then
			key(d, n.key, false)
			held[n] = nil
		end
	end
end

function update(deltaMilliseconds)
	local dt = deltaMilliseconds / 1000
	t = t + dt
	local d = RaidDirector
	if not d or not d.state then
		return
	end
	if PAD then
		RaidInput.fake = fake
	end
	if d.state ~= state then
		state, stepAt = d.state, t
		note("state", state)
	end
	if d.state == "intro" and t - stepAt > 1.5 then
		d.injected.RaidConfirm, stepAt = true, t
	elseif d.state == "play" and not started and t - stepAt > 2 then
		started, d.duel = true, true
		if os.getenv("RTX_DUEL_BOSS") == "1" then
			d:startBattle(nil, "normal")
		else
			local w = d.wardens[1]
			local fx, fz = -math.sin(w.yaw), -math.cos(w.yaw)
			d.player.x, d.player.z, d.player.yaw = w.x - fx * 1.6, w.z - fz * 1.6, w.yaw
			d:placePlayer()
			d:startBattle(w, "spotted")
		end
	elseif d.state == "battle" then
		fight(d, dt)
	end
	if passed and passed ~= "told" then
		passed = "told"
		print("[duel] RESULT PASS")
		note("RESULT PASS")
	end
end
