-- Plays a fight with a pretend player and logs it: blows parried (one pressed early and every 7th let
-- through), each of the five skills chosen in turn and cast on a beat until it has gone off, to victory. Before
-- that: one press of Space without the ether for it, one cast just off the beat (good) and one far off it (miss). Run with run.ps1 -TestScript in
-- any chapter's scene; needs that fight's song.
--   RTX_RALLY_LOG=<file>   what happened (default rally_test.log)
--   RTX_RALLY_PAD=1        play with a pretend pad
--   RTX_RALLY_LOSE=1       press nothing after the first parries: the fight must be lost
--   RTX_RALLY_FLAWLESS=1   miss nothing: the hype meter must reach ETHEREAL
--   RTX_RALLY_LEVEL=1..4   the enemy's level (default: the enemy's own)
--   RTX_RALLY_WARDEN=<n>   fight the nth patrol (default 1)
--   RTX_RALLY_BOSS=1       fight the chapter's boss
--   RTX_RALLY_HP=<n>       the enemy's health, to make the fight long enough for every skill
--   RTX_RALLY_PAUSE=1      open and close the pause menu in the middle of the fight
-- Look for "[rally] RESULT PASS" in the run's log.
local out = io.open(os.getenv("RTX_RALLY_LOG") or "rally_test.log", "w")
local PAD = os.getenv("RTX_RALLY_PAD") == "1"
local LOSE = os.getenv("RTX_RALLY_LOSE") == "1"
local FLAWLESS = os.getenv("RTX_RALLY_FLAWLESS") == "1"
local PAUSE = os.getenv("RTX_RALLY_PAUSE") == "1"
local LEVEL = tonumber(os.getenv("RTX_RALLY_LEVEL"))
local HP = tonumber(os.getenv("RTX_RALLY_HP"))
local WARDEN = tonumber(os.getenv("RTX_RALLY_WARDEN")) or 1
local BOSS = os.getenv("RTX_RALLY_BOSS") == "1"

local function note(...)
	local words = { ... }
	for i, w in ipairs(words) do
		words[i] = tostring(w)
	end
	out:write(table.concat(words, " ") .. "\n")
	out:flush()
end

local ARROW = { [0] = "RallyDown", [3] = "RallyUp" }
local FACE = { [0] = "a", [3] = "y" }

local t, stepAt, state, started, hooked, result = 0, 0, "", false, nil, nil
local tried, fake, tapped, fired = {}, {}, {}, {}
local holding, count, parried, top, together = 1, 0, 0, 1, 0
local castBeat, casts = nil, 0
-- how far after its beat each of the first casts is pressed: good, then a miss; the rest are on it
local LATE = { 0.1, 0.18 }
local shorted, grades = false, {}
local frames, worst, slow, sum = 0, 0, 0, 0
local pausedAt, pauseDone, clockAtPause

-- scrolls on until `skill` is the chosen one, a press at a time
local function choose(d, battle, skill)
	if battle:skill() == skill then
		return
	end
	if not PAD then
		d.injected.RaidRight = true
	elseif tapped.rb == nil and fake.rb == nil then
		fake.rb = true
		tapped.rb = 2
	end
end

local function press(d, line)
	if PAD then
		fake[FACE[line]] = true
		tapped[FACE[line]] = 2
	else
		d.injected[ARROW[line]] = true
	end
end

-- Space (pad: X) as a beat passes, once there is the ether for the chosen skill
local function cast(d, battle)
	local skill = battle:skill()
	if skill ~= holding then
		return
	end
	-- (a player does not try to mend at full health)
	if battle:idle(skill) then
		return
	end
	local function space()
		if PAD then
			fake.x = true
			tapped.x = 2
		else
			d.injected.RaidSpace = true
		end
	end
	if battle.ether < battle.D.skills[skill].cost then
		if not shorted and battle.clock > 5 then
			shorted = true
			space()
		end
		return
	end
	local t = battle.clock - battle.latency
	local late = LATE[casts + 1] or 0
	local off, beat = battle:offBeat(t - late)
	if off < -0.012 or off > 0.03 or beat == castBeat then
		return
	end
	castBeat = beat
	space()
end

local function hook(view)
	if hooked == view then
		return
	end
	hooked = view
	note("fight", view.battle.enemies[1].name, "enemy hp", view.battle.enemies[1].hp, "level", view.battle.rank,
		"player hp", view.battle.player.hp, "song", view.rally.track, view.rally.audio.silent and "SILENT" or "")
	if HP then
		local foe = view.battle.enemies[1]
		foe.hp, foe.maxHp = HP, HP
	end
	local event = view.rally.event
	view.rally.event = function(self, e)
		local battle = view.battle
		local at = string.format("%.3f", battle.clock)
		local level = battle.hype and battle.hype.level or 1
		top = math.max(top, level)
		if e.type == "attack" then
			note(at, "attack", "part", e.part, "blows", #e.balls)
		elseif e.type == "parried" then
			parried = parried + 1
			note(at, "parried", "line", e.ball.line, "rally", e.ball.rally, "level", level)
		elseif e.type == "mistimed" then
			note(at, "mistimed", e.early and "early" or "late")
		elseif e.type == "cast" then
			casts = casts + 1
			grades[e.grade] = true
			note(at, "cast", e.skill.name, e.grade, "ether left", e.ether)
		elseif e.type == "short" then
			grades.short = true
			note(at, "short of ether for", e.skill.name, "ether", e.ether)
		elseif e.type == "fired" then
			fired[e.skill.id] = true
			note(at, "fired", e.skill.name)
			holding = holding % 5 + 1
		elseif e.type == "damage" then
			note(at, "damage", e.target, e.amount, "left", e.hp, "level", level, e.top and "TOP" or "")
		elseif e.type == "bounced" or e.type == "warded" or e.type == "absorbed" or e.type == "mended" then
			note(at, e.type)
		elseif e.type == "victory" or e.type == "lost" then
			result = e.type
			note(at, "end", e.type, e.why or "", "peak", self.audio:getPeak(), "clipped", self.audio:getClipped(),
				"parried", parried, "player", battle.player.hp, "enemy", battle.enemies[1].hp)
			note("frames", frames, "mean ms", string.format("%.2f", sum / math.max(frames, 1) * 1000), "worst ms",
				string.format("%.1f", worst * 1000), "over 33 ms", slow)
		end
		return event(self, e)
	end
end

local function fight(d, dt)
	local view = d.battleView
	hook(view)
	local rally, battle = view.rally, view.battle
	if rally.playing and not rally.over and not d.pause.open then
		frames, sum, worst = frames + 1, sum + dt, math.max(worst, dt)
		slow = slow + (dt > 0.033 and 1 or 0)
		if math.floor(t / 2) ~= math.floor((t - dt) / 2) then
			note("clock", string.format("%.3f heard %.3f peak %.3f clipped %d phase %s balls %d", battle.clock,
				rally.audio:getPosition(), rally.audio:getPeak(), rally.audio:getClipped(), battle.phase, #battle.balls))
		end
	end
	for name, left in pairs(tapped) do
		tapped[name] = left > 0 and left - 1 or nil
		if left == 0 then
			fake[name] = nil
		end
	end
	if PAUSE and not pauseDone and rally.playing and battle.clock > 9 then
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
	if rally.over then
		return
	end
	local idle = LOSE and parried >= 4
	choose(d, battle, holding)
	if not idle then
		cast(d, battle)
	end
	for _, b in ipairs(battle.balls) do
		if b.dir == "in" and not b.done and not tried[b] then
			-- one blow in all is pressed too early, to see it told
			local early = not FLAWLESS and count == 2
			if battle.clock - battle.latency >= b.at - (early and 0.11 or 0.012) then
				tried[b] = true
				count = count + 1
				local miss = idle or (not FLAWLESS and count % 7 == 0)
				if not miss then
					-- one press takes whatever arrives on its line with it
					for _, o in ipairs(battle.balls) do
						if o ~= b and o.dir == "in" and o.line == b.line and math.abs(o.at - b.at) <= 0.05 then
							tried[o] = true
							together = together + 1
						end
					end
					press(d, b.line)
				end
			end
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
		local passed
		if result == "victory" and state ~= "battle" then
			local every = fired.fire and fired.lightning and fired.ward and fired.mend and fired.drain
			passed = not LOSE and (not HP or every) and (not FLAWLESS or top == 8)
				and (not HP or (grades.perfect and grades.short))
		elseif result == "lost" and state == "leaving" then
			passed = LOSE
		end
		if passed ~= nil then
			note("meter reached level", top, "pressed together", together, "casts", casts)
			print("[rally] RESULT " .. (passed and "PASS" or "FAIL"))
			note("RESULT", passed and "PASS" or "FAIL")
		end
	end
	if d.state == "intro" and t - stepAt > 1.5 then
		d.injected.RaidConfirm, stepAt = true, t
	elseif d.state == "play" and not started and t - stepAt > 2 then
		started = true
		if LEVEL then
			d.config.rally.level = LEVEL
		end
		if BOSS then
			d:startBattle(nil, "normal")
			return
		end
		local w = d.wardens[WARDEN]
		local fx, fz = -math.sin(w.yaw), -math.cos(w.yaw)
		d.player.x, d.player.z, d.player.yaw = w.x - fx * 1.6, w.z - fz * 1.6, w.yaw
		d:placePlayer()
		d:startBattle(w, "spotted")
	elseif d.state == "battle" then
		fight(d, dt)
	end
end
