-- Plays the ether combat with a pretend player and logs it: notes hit and held, each skill used in turn,
-- parries let through on the first enemy turn (and every 5th note after), to victory. Run with run.ps1
-- -TestScript in raid.scene.json; needs the boss stems.
--   RTX_ETHER_LOG=<file>   what happened (default ether_test.log)
--   RTX_ETHER_PAD=1        play with a pretend pad
--   RTX_ETHER_LOSE=1       press nothing once Strike has fired: the fight must be lost
--   RTX_ETHER_FLAWLESS=1   miss nothing: the hype meter must reach ETHEREAL
--   RTX_ETHER_PAUSE=1      open and close the pause menu in the middle of the first turn
-- Look for "[ether] RESULT PASS" in the run's log.
local out = io.open(os.getenv("RTX_ETHER_LOG") or "ether_test.log", "w")
local PAD = os.getenv("RTX_ETHER_PAD") == "1"
local LOSE = os.getenv("RTX_ETHER_LOSE") == "1"
local PAUSE = os.getenv("RTX_ETHER_PAUSE") == "1"
local FLAWLESS = os.getenv("RTX_ETHER_FLAWLESS") == "1"
local top = 1

local function note(...)
	local words = { ... }
	for i, w in ipairs(words) do
		words[i] = tostring(w)
	end
	out:write(table.concat(words, " ") .. "\n")
	out:flush()
end

local KEY = { [0] = "RaidForward", [1] = "RaidSpace" }
local BUTTON = { [0] = "rb", [1] = "a" }
local PICK = { "left", "up", "right" }

local t, stepAt, state, started, hooked = 0, 0, "", false, nil
local fires, enemyTurns, count, result = 0, 0, 0, nil
local tried, held, fake, tapped = {}, {}, {}, {}
local frames, worst, slow, sum = 0, 0, 0, 0
local pausedAt, pauseDone, clockAtPause

local function key(d, lane, down)
	if PAD then
		fake[BUTTON[lane]] = down or nil
	else
		d.held = d.held or {}
		d.held[KEY[lane]] = down or nil
		if down then
			d.injected[KEY[lane]] = true
		end
	end
end

local function choose(d, i)
	if PAD then
		fake[PICK[i]] = true
		tapped[PICK[i]] = 2
	else
		d.injected["RaidChoice" .. i] = true
	end
end

local function hook(view)
	if hooked == view then
		return
	end
	hooked = view
	note("ether", view.ether ~= nil, "duel", view.duel ~= nil, view.battle.enemies[1].name, view.battle.enemies[1].hp,
		view.battle.player.hp)
	if not view.ether then
		return
	end
	local event = view.ether.event
	view.ether.event = function(self, e, sfx)
		local battle = view.battle
		local at = string.format("%.3f", battle.clock - battle.start)
		if e.type == "note" then
			top = math.max(top, e.hype and e.hype.level or 1)
			note(at, "note", e.foe and "enemy" or "own", e.lane, e.grade, "lead", self.lead, "meter",
				e.hype and string.format("%d %.1f", e.hype.level, e.hype.progress) or "")
		elseif e.type == "fire" then
			fires = fires + 1
			note(at, "fire", e.skill.name, e.amount)
			if fires < 3 then
				choose(RaidDirector, fires + 1)
			end
		elseif e.type == "turn" then
			enemyTurns = enemyTurns + (e.foe and 1 or 0)
			note(at, "turn", e.foe and "enemy" or "player", e.forced and "forced" or "", "bar", tostring(battle.foeAt))
		elseif e.type == "damage" then
			note(at, "damage", e.target, e.amount, "left", e.hp, "fervor", battle.fervor)
		elseif e.type == "victory" or e.type == "lost" then
			result = e.type
			note(at, "end", e.type, e.why or "", "peak", self.audio:getPeak(), "clipped", self.audio:getClipped(),
				"fires", fires, "player", battle.player.hp, "enemy", battle.enemies[1].hp)
			note("frames", frames, "mean ms", string.format("%.2f", sum / math.max(frames, 1) * 1000), "worst ms",
				string.format("%.1f", worst * 1000), "over 33 ms", slow)
		end
		return event(self, e, sfx)
	end
end

local function fight(d, dt)
	local view = d.battleView
	hook(view)
	local ether, battle = view.ether, view.battle
	if not ether then
		return
	end
	if ether.playing and not ether.over and not d.pause.open then
		frames, sum, worst = frames + 1, sum + dt, math.max(worst, dt)
		slow = slow + (dt > 0.033 and 1 or 0)
		if math.floor(t / 2) ~= math.floor((t - dt) / 2) then
			note("clock", string.format("%.3f heard %.3f peak %.3f clipped %d lead %s", battle.clock - battle.start,
				ether.audio:getPosition(), ether.audio:getPeak(), ether.audio:getClipped(), ether.lead))
		end
	end
	for name, left in pairs(tapped) do
		tapped[name] = left > 0 and left - 1 or nil
		if left == 0 then
			fake[name] = nil
		end
	end
	if PAUSE and not pauseDone and ether.playing and battle.clock - battle.start > 6 then
		if not pausedAt then
			pausedAt, clockAtPause = t, battle.clock
			d.injected.RaidEscape = true
		elseif t - pausedAt > 3 then
			note("paused", tostring(d.pause.open), "clock moved", string.format("%.3f", battle.clock - clockAtPause))
			d.injected.RaidEscape = true
			pauseDone = true
		end
		return
	end
	for _, n in ipairs(battle.notes) do
		if not n.state and not tried[n] and battle.clock >= n.t - 0.012 then
			tried[n] = true
			count = count + 1
			local miss = not FLAWLESS and (n.foe and (enemyTurns == 1 or count % 5 == 0)) or (LOSE and fires > 0)
			if not miss then
				key(d, n.lane, true)
				if n.hold > 0 then
					held[n] = true
				else
					tapped["lane" .. n.lane] = nil
					held[n] = "tap"
				end
			end
		end
	end
	for n, kind in pairs(held) do
		if kind == "tap" then
			held[n] = "up"
		elseif kind == "up" or battle.clock >= n.t + n.hold - 0.05 or n.dead then
			key(d, n.lane, false)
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
		note("state", state, "at", string.format("%.1f", t))
		if result == "victory" and state == "play" then
			local passed = not LOSE and fires >= 3 and (not FLAWLESS or top == 8)
			note("meter reached level", top)
			print("[ether] RESULT " .. (passed and "PASS" or "FAIL"))
			note("RESULT", passed and "PASS" or "FAIL")
		elseif result == "lost" and state == "leaving" then
			print("[ether] RESULT " .. (LOSE and "PASS" or "FAIL"))
			note("RESULT", LOSE and "PASS" or "FAIL")
		end
	end
	if d.state == "intro" and t - stepAt > 1.5 then
		d.injected.RaidConfirm, stepAt = true, t
	elseif d.state == "play" and not started and t - stepAt > 2 then
		started, d.ether, d.duel = true, true, true
		local w = d.wardens[1]
		local fx, fz = -math.sin(w.yaw), -math.cos(w.yaw)
		d.player.x, d.player.z, d.player.yaw = w.x - fx * 1.6, w.z - fz * 1.6, w.yaw
		d:placePlayer()
		d:startBattle(w, "spotted")
	elseif d.state == "battle" then
		fight(d, dt)
	end
end
