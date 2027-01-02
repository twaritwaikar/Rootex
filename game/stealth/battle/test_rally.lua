-- Headless tests of the rally combat's rules: texlua battle/test_rally.lua (or lua)
local here = arg and arg[0] and arg[0]:match("^(.*[/\\])") or "game/stealth/battle/"
local Rally = dofile(here .. "rally_rules.lua")
local D = dofile(here .. "rally_data.lua")
local Charts = dofile(here .. "rally_charts.lua")
local Data = dofile(here .. "data.lua")
local chart = Charts.boss

local failures, checks = 0, 0
local function check(what, ok)
	checks = checks + 1
	if not ok then
		failures = failures + 1
		print("FAIL: " .. what)
	end
end
local function equal(what, got, want)
	check(what .. ": got " .. tostring(got) .. ", wanted " .. tostring(want), got == want)
end
local function near(what, got, want, slack)
	check(what .. ": got " .. tostring(got) .. ", wanted " .. tostring(want), math.abs(got - want) <= (slack or 1e-6))
end

local function new(opts)
	local o = { D = D, chart = chart, enemy = "warden", rank = 1 }
	for k, v in pairs(opts or {}) do
		o[k] = v
	end
	return Rally.new(Data, o)
end

-- a battle with nothing of its own planned, and one blow of our making
local function bare(opts)
	local b = new(opts)
	b.next, b.fed = 1e9, true
	b.events = {}
	b.clock = 10
	b.phase = "player"
	return b
end
local function blow(b, at, line, extra)
	local ball = { line = line or 0, dir = "in", start = at - 1.6, at = at, dmg = 6, hurt = 6, rally = 0 }
	for k, v in pairs(extra or {}) do
		ball[k] = v
	end
	return b:push(ball)
end
local function types(events)
	local n = {}
	for _, e in ipairs(events) do
		n[e.type] = (n[e.type] or 0) + 1
	end
	return n
end
local function find(events, kind, target)
	for _, e in ipairs(events) do
		if e.type == kind and (not target or e.target == target) then
			return e
		end
	end
end
local function run(b, seconds, out)
	out = out or {}
	local DT = 1 / 200
	for _ = 1, math.floor(seconds / DT + 0.5) do
		for _, e in ipairs(b:update(DT)) do
			out[#out + 1] = e
		end
	end
	return out
end
local HP = D.tuning.hp
local never, always = function() return 1 end, function() return 0 end

-- Health, blows and the press ------------------------------------------------
do
	local b = bare()
	equal("your health", b.player.hp, 300)
	equal("the Warden's", b.enemies[1].hp, 300)
	blow(b, 11)
	b.clock = 11 - 0.1
	equal("early is not a parry", b:press(0), "early")
	b.clock = 11 + 0.1
	equal("nor is late", b:press(0), "late")
	b.clock = 11 - 0.2
	equal("far off, nothing is said", b:press(0), nil)
	b.clock = 11 + 0.069
	equal("another line has nothing", b:press(3), nil)
	equal("within 70 ms is perfect", b:press(0), "perfect")
	local back = b.balls[#b.balls]
	equal("it flies back", back.dir, "out")
	equal("one exchange old", back.rally, 1)
	near("from where it arrived", back.start, 11)
	near("for two beats", back.at, b:later(11, 2))
	check("two beats are about 0.87 s here", math.abs(back.at - back.start - 0.873) < 0.02)

	b = bare()
	blow(b, 11)
	local events = run(b, 1.2)
	equal("an unparried blow hits", b.player.hp, HP - 6)
	equal("and says so", types(events).damage, 1)
	b = bare()
	blow(b, 11, 0, { hurt = 12, dmg = 12, heavy = true, rally = 2 })
	run(b, 1.2)
	equal("a heavy one in a rally", b.player.hp, HP - 12 - 8)
end

-- One press takes everything on its line at the same moment ------------------
do
	local b = bare({ rng = never })
	blow(b, 11, 0)
	blow(b, 11.049, 0)
	blow(b, 11.02, 3)
	blow(b, 11.12, 0)
	b:select(1)
	b.clock = 11
	equal("perfect", b:press(0), "perfect")
	equal("both of the moment fill the ether", b.ether, 2)
	local out, left = 0, 0
	for _, x in ipairs(b.balls) do
		if not x.done then
			out = out + (x.dir == "out" and 1 or 0)
			left = left + (x.dir == "in" and 1 or 0)
		end
	end
	equal("both go back", out, 2)
	equal("the other line and the later blow stay", left, 2)
	-- the press is judged by the nearest: one 50 ms after it goes with it even if itself outside 70 ms
	b = bare({ rng = never })
	blow(b, 11, 0)
	blow(b, 11.04, 0)
	b.clock = 10.94
	b:press(0)
	equal("taken together from an early press", b:meter().level >= 1 and b.run, 2)
end

-- The faster one smashes what it meets ---------------------------------------
do
	local function out(b, line, start, flight, extra)
		local ball = { line = line, dir = "out", start = start, at = start + flight, dmg = 10, rally = 1, bats = false }
		for k, v in pairs(extra or {}) do
			ball[k] = v
		end
		return b:push(ball)
	end
	-- a return of 0.8 s and a blow of 1.6 s, both on their way: they meet where each has come as far from its end
	local mine, theirs = { start = 10, at = 10.8 }, { start = 9.6, at = 11.2 }
	local met = Rally.crossing(mine, theirs)
	near("they meet", met, 10.4)
	near("where the two are", (met - mine.start) / 0.8, 1 - (met - theirs.start) / 1.6)
	equal("the slower never smashes", Rally.crossing({ start = 10, at = 11.8 }, theirs), nil)
	equal("nor one as fast", Rally.crossing({ start = 10, at = 11.6 }, theirs), nil)
	equal("one which has passed is not met", Rally.crossing({ start = 11.3, at = 12 }, theirs), nil)

	-- the user's case: a return is on its way when the enemy sends another
	local b = bare({ rng = never })
	blow(b, 11)
	b.clock = 11
	b:press(0)
	local back = b.balls[#b.balls]
	local second = blow(b, 12.9, 0, { heavy = true, hurt = 12 })
	local other = blow(b, 20, 3)
	b:select(1)
	b.events = {}
	local ether, level, progress, run_, hp = b.ether, b.hype.level, b.hype.progress, b.run, b.player.hp
	local events = run(b, back.at - b.clock - 0.02)
	local smash = find(events, "smashed")
	check("it is smashed", smash and smash.ball == second and smash.by == back and second.ghost and not second.done)
	check("somewhere along the line", smash and smash.f > 0 and smash.f < 1)
	near("where both were", smash.f, 1 - (back.start + smash.f * (back.at - back.start) - second.start) / 1.6, 1e-6)
	check("mine flies on", not back.done)
	check("the other line is untouched", not other.done)
	equal("no damage", b.player.hp, hp)
	equal("no ether from a smash", b.ether, ether)
	check("the smash itself counts nothing on the meter",
		b.hype.progress == progress and b.hype.level == level and b.run == run_)
	equal("which is told", smash.hype.level, b.hype.level)
	local flying = #b.balls
	b.clock = second.at
	equal("the ghost is played", b:press(0), "perfect")
	local played = find(b.events, "ghosted")
	check("which is told", played and played.ball == second and second.done)
	equal("nothing flies back", #b.balls, flying)
	equal("it fills the ether", b.ether, ether + 1)
	check("and counts on the meter: one of two, so a level", progress == 1 and b.hype.level == level + 1)
	equal("and on the run", b.run, run_ + 1)
	b.events = {}
	equal("no miss for it", types(run(b, 0.2)).damage, 1) -- (my return landing on them)
	equal("I am not hurt", b.player.hp, hp)
	check("mine landed", b.enemies[1].hp < b.enemies[1].maxHp)

	-- a slower return smashes nothing
	b = bare()
	out(b, 0, 10, 1.6)
	blow(b, 11)
	equal("a slow one goes by", types(run(b, 0.9)).smashed, nil)

	-- a skill's projectile smashes the same way, as many as it meets
	b = bare({ rng = never })
	b:fire(1, b.clock)
	local fire = b.balls[#b.balls]
	local a, c = blow(b, 10.9, fire.line), blow(b, 11.4, fire.line)
	b.events = {}
	local events = run(b, fire.at - b.clock + 0.02)
	equal("Fire smashes both", types(events).smashed, 2)
	check("they are ghosts", a.ghost and c.ghost)
	equal("and lands", types(events).damage, 1)
	equal("unhurt", b.player.hp, HP)

	-- one press and twins: a smashed twin leaves its partner to be parried
	b = bare({ rng = never })
	out(b, 0, 10, 0.8)
	local low, high = blow(b, 11.2, 0), blow(b, 11.2, 3)
	low.twin, high.twin = high.id, low.id
	run(b, 0.6)
	check("one twin smashed", low.ghost and not high.ghost)
	b.clock = 11.2
	equal("the other still parries", b:press(3), "perfect")

	-- the edge: the crossing would be at the moment the blow is already due
	b = bare({ rng = never })
	local due = blow(b, 11)
	equal("leaving as it arrives meets nothing", Rally.crossing({ start = 11, at = 11.8 }, due), nil)
	out(b, 0, 11, 0.8)
	b.clock = 11
	equal("it is still there to parry", b:press(0), "perfect")
	b = bare()
	due = blow(b, 11)
	out(b, 0, 11, 0.8)
	local events = run(b, 2)
	equal("or to be hit by", types(events).damage, 2) -- theirs on me, mine on them
	equal("not smashed", types(events).smashed, nil)
	equal("I am hit", b.player.hp, HP - 6)
	b = bare()
	due = blow(b, 11)
	out(b, 0, 10.99, 0.8)
	events = run(b, 1.2)
	equal("just before it is due, it is smashed", types(events).smashed, 1)
	equal("and I am not hit", b.player.hp, HP)
	-- a long frame which steps over both the meeting and the arrival still smashes
	b = bare()
	blow(b, 11)
	out(b, 0, 10.2, 0.8)
	local list = b:update(1.2)
	equal("smashed in one long frame", types(list).smashed, 1)
	equal("unhurt by it", b.player.hp, HP)
end

-- Ghost notes ----------------------------------------------------------------
do
	local function ghost(b, at, line)
		return blow(b, at, line, { ghost = true })
	end
	-- let go, or pressed off the beat: nothing at all
	local b = bare({ rng = never })
	b.hype.level, b.hype.progress, b.run, b.ward, b.ether = 3, 1, 5, 2, 2
	ghost(b, 11)
	b.clock = 11 - 0.1
	equal("early on a ghost is nothing", b:press(0), nil)
	b.clock = 11 + 0.1
	equal("nor is late", b:press(0), nil)
	local events = run(b, 0.3)
	local n = types(events)
	check("nothing is told", not (n.mistimed or n.damage or n.absorbed or n.ghosted))
	check("nothing is lost", b.player.hp == HP and b.ward == 2 and b.ether == 2 and b.run == 5
		and b.hype.level == 3 and b.hype.progress == 1)
	equal("and it is gone", #b.balls, 0)
	-- it is not smashed again
	b = bare({ rng = never })
	local g = ghost(b, 11)
	b:push({ line = 0, dir = "out", start = 10, at = 10.8, dmg = 0, rally = 1, bats = false })
	equal("no second smash", types(run(b, 0.9)).smashed, nil)
	-- a real blow is not swallowed by a ghost which is nearer the press
	b = bare({ rng = never })
	ghost(b, 11)
	local real = blow(b, 11.06)
	b.clock = 11.01
	equal("perfect", b:press(0), "perfect")
	check("the real one goes back", real.done)
	-- a ghost on the beat counts though a real blow is close by but not yet
	b = bare({ rng = never })
	g = ghost(b, 11)
	real = blow(b, 11.12)
	b.clock = 11
	equal("the ghost is taken", b:press(0), "perfect")
	check("and the real one stays", g.done and not real.done)
	-- one press takes a ghost and a blow of the same moment, and both fill the ether
	b = bare({ rng = never })
	g, real = ghost(b, 11), blow(b, 11.02)
	b.clock = 11
	b:press(0)
	check("both are taken", g.done and real.done)
	equal("both fill", b.ether, 2)
	-- the press which sends a blow back plays a ghost close before or after it; played as the fight runs, so a
	-- ghost before the blow has to be kept long enough
	for _, gap in ipairs({ -0.14, -0.12, -0.08, -0.04, 0, 0.04, 0.08, 0.12, 0.14 }) do
		for _, off in ipairs({ -0.065, 0, 0.065 }) do
			b = bare({ rng = never })
			real, g = blow(b, 11), ghost(b, 11 + gap)
			local played, DT = 0, 1 / 200
			while b.clock < 11 + off - DT / 2 do
				played = played + (types(b:update(DT)).ghosted or 0)
			end
			b.clock = 11 + off
			b:press(0)
			played = played + (types(b.events).ghosted or 0)
			check(string.format("one press takes both, ghost %+.2f, pressed %+.3f", gap, off), real.done and played == 1)
		end
	end
	b = bare({ rng = never })
	real, g = blow(b, 11), ghost(b, 11.16)
	local other = ghost(b, 11.05, 3)
	b.clock = 11
	b:press(0)
	check("a ghost further off, or on another line, stays", real.done and not g.done and not other.done)
	-- a press which takes a ghost leaves a blow further off than a moment to its own press
	b = bare({ rng = never })
	g, real = ghost(b, 11), blow(b, 11.1)
	b.clock = 11
	b.events = {}
	b:press(0)
	check("the ghost alone, with nothing said against the blow", g.done and not real.done and not types(b.events).mistimed)
	b.clock = 11.1
	equal("and the blow is still there", b:press(0), "perfect")
	check("sent back", real.done)
	-- real blows group as before
	b = bare({ rng = never })
	local first, second = blow(b, 11), blow(b, 11.08)
	b.clock = 11
	b:press(0)
	check("two blows 80 ms apart take two presses", first.done and not second.done)
	-- a ghost fills the ether and sets nothing off by itself
	b = bare({ rng = never })
	b.ether = D.skills[1].cost - 1
	ghost(b, 11)
	b.clock = 11
	b:press(0)
	check("nothing goes off", b.ether == D.skills[1].cost and not types(b.events).fired)
end

-- Rallies --------------------------------------------------------------------
do
	local b = bare({ rng = always })
	blow(b, 11)
	b.clock = 11
	b:press(0)
	local back = b.balls[#b.balls]
	check("a return can be batted back", back.bats)
	local events = run(b, back.at - b.clock + 0.02)
	local again = find(events, "bounced")
	check("it is", again ~= nil)
	equal("no damage yet", b.enemies[1].hp, b.enemies[1].maxHp)
	b.clock = again.ball.at
	b:press(0)
	local third = b.balls[#b.balls]
	equal("rally grows", third.rally, 2)
	local before = b.enemies[1].hp
	third.bats = false
	run(b, third.at - b.clock + 0.02)
	equal("a return hits harder each exchange: 6 + 2 x 4, times the meter's level", before - b.enemies[1].hp,
		math.floor(14 * b:worth(b.hype.level) + 0.5))

	-- the chance falls 7 points an exchange
	for rally, answers in ipairs({ 0.18, 0.11, 0.04 }) do
		local x = bare({ rng = function() return answers - 0.001 end })
		local ball = { rally = rally, dir = "out" }
		x:decide(ball)
		check("novice bats at rally " .. rally, ball.bats)
		x.random = function() return answers + 0.001 end
		x:decide(ball)
		check("and not past it", not ball.bats)
	end

	-- flights: 2 beats, faster each exchange on higher ranks, never under 1
	for rank, beats in pairs({ [1] = { 2, 2, 2, 2, 2 }, [2] = { 2, 1.75, 1.5, 1.25, 1 },
		[4] = { 2, 1.7, 1.4, 1.1, 1 } }) do
		local x = bare({ rank = rank, rng = never })
		for i, n in ipairs(beats) do
			local ball = blow(x, 11, 0, { rally = i - 1 })
			x.clock = 11
			x:press(0)
			local out = x.balls[#x.balls]
			near("rank " .. rank .. " exchange " .. i, out.at, x:later(11, n))
			ball.done, out.done = true, true
		end
	end

	-- a skill thrown back and parried again always lands
	local x = bare({ rng = always })
	x:fire(1, x.clock, "perfect")
	local fireball = x.balls[#x.balls]
	check("fire can be reflected", fireball.bats)
	local bounced = find(run(x, fireball.at - x.clock + 0.02), "bounced")
	x.clock = bounced.ball.at
	x:press(bounced.ball.line)
	check("once parried again it cannot", not x.balls[#x.balls].bats)
end

-- Skills and the ether they are cast with ------------------------------------
do
	local function parry(b, n)
		for _ = 1, n do
			local at = b.clock + 0.2
			blow(b, at)
			b.clock = at
			b:press(0)
			b.events, b.balls = {}, {}
		end
	end
	-- the first beat a little after the clock, and a cast `off` seconds from it
	local function cast(b, i, off, ether)
		b:select(i)
		b.ether = ether or D.tuning.ether
		local _, beat = b:offBeat(b.clock + 1)
		b.clock = beat + (off or 0)
		b.events = {}
		return b:cast(0), beat
	end

	local b = bare({ rng = never })
	equal("empty at the start", b.ether, 0)
	parry(b, 3)
	equal("one a parry", b.ether, 3)
	parry(b, D.tuning.ether)
	equal("it holds so much and no more", b.ether, D.tuning.ether)
	check("and no skill goes off by itself", b.ward == 0 and #b.balls == 0)

	for i, skill in ipairs(D.skills) do
		local name = skill.name
		check(name .. " can be paid for", skill.cost >= 1 and skill.cost <= D.tuning.ether)
		for _, case in ipairs({ { "perfect", 0, 1 }, { "perfect", -0.065, 1 }, { "good", 0.11, D.tuning.good },
			{ "good", -0.11, D.tuning.good }, { "miss", 0.17, 0 }, { "miss", -0.17, 0 } }) do
			local grade, off, share = case[1], case[2], case[3]
			local what = name .. " " .. grade .. string.format(" (%+.2f)", off)
			b = bare({ rng = never })
			b.player.hp = 100
			local got, beat = cast(b, i, off)
			equal(what, got, grade)
			equal(what .. " spends", b.ether, D.tuning.ether - skill.cost)
			local n = types(b.events)
			check(what .. " is told", find(b.events, "cast").grade == grade and (n.fired or 0) == (share > 0 and 1 or 0))
			local function part(x)
				return math.floor(x * share + 0.5)
			end
			if skill.heal then
				equal(what .. " heals", b.player.hp, 100 + part(skill.heal))
			end
			if skill.blows then
				equal(what .. " wards", b.ward, part(skill.blows))
			end
			local flying = b.balls[1]
			if skill.attack and share > 0 then
				check(what .. " sends a beat across", flying and flying.dir == "out" and flying.skill == i)
				equal(what .. " its damage", flying.dmg, part(skill.attack))
				near(what .. " lands on the music", flying.at, b:later(beat, D.tuning.back))
			else
				equal(what .. " sends nothing", #b.balls, 0)
			end
		end
		b = bare({ rng = never })
		b.player.hp = 100
		equal(name .. " without the ether", cast(b, i, 0, skill.cost - 1), "short")
		check(name .. " costs nothing then", b.ether == skill.cost - 1 and #b.balls == 0 and b.ward == 0)
	end

	-- healing alone is refused at full health, and costs nothing; one which also strikes is not
	b = bare({ rng = never })
	equal("mend at full health", cast(b, 4, 0), "full")
	check("costs nothing", b.ether == D.tuning.ether and not find(b.events, "cast"))
	check("and is told", find(b.events, "short").full)
	equal("drain still strikes", cast(b, 5, 0), "perfect")
	-- a poor ward takes nothing from a better one
	b = bare()
	cast(b, 3, 0)
	cast(b, 3, 0.11)
	equal("the ward stays", b.ward, 3)
	-- one skill is always chosen, the first at the start
	b = bare()
	equal("the first at the start", b:skill(), 1)
	b:scroll(1)
	equal("scrolled down", b:skill(), 2)
	b:scroll(-2)
	equal("round to the last", b:skill(), #D.skills)
	b:scroll(1)
	equal("round to the first", b:skill(), 1)
	b:select(9)
	equal("no such skill", b:skill(), 1)
	-- a hit cuts the ether by a quarter; a ward takes the blow and the ether with it
	b.ether = 8
	blow(b, b.clock + 0.1)
	run(b, 0.3)
	equal("shaken", b.ether, 6)
	b.ward, b.ether = 1, 4
	local hp = b.player.hp
	blow(b, b.clock + 0.1)
	local events = run(b, 0.3)
	equal("absorbed", types(events).absorbed, 1)
	equal("unhurt", b.player.hp, hp)
	equal("unshaken", b.ether, 4)
	equal("the ward is spent", b.ward, 0)
	-- mend does not overfill
	b = bare()
	b.player.hp = HP - 20
	b:fire(4, b.clock, "perfect")
	equal("full", b.player.hp, HP)
	-- the latency and the part of a frame count as they do for a parry
	b = bare({ latency = 0.1 })
	b.ether = 10
	local _, beat = b:offBeat(11)
	b.clock = beat + 0.1 - 0.008
	equal("timed by what is heard", b:cast(0.008), "perfect")
end

-- The hype meter (hype.lua) ---------------------------------
do
	local top = #Data.hype.multipliers
	local sum = 0
	for _, s in ipairs(Data.hype.steps) do
		sum = sum + s
	end
	equal("the steps add up to the flawless run", sum, D.meter.flawless)
	check("ETHEREAL within a fight", D.meter.flawless >= 12 and D.meter.flawless <= 16)
	local function perfect(b, n)
		for _ = 1, n do
			local at = b.clock + 0.2
			blow(b, at)
			b.clock = at
			b:press(0)
			b.balls = {}
		end
		return b
	end
	local function miss(b)
		blow(b, b.clock + 0.1)
		run(b, 0.25)
		return b
	end
	local b = perfect(bare({ rng = never }), D.meter.flawless - 1)
	equal("one short", b.hype.level, top - 1)
	perfect(b, 1)
	equal("ETHEREAL", b.hype.level, top)
	miss(b)
	equal("one miss drops one level", b.hype.level, top - 1)
	perfect(b, D.meter.flawless - 1)
	equal("the run begins again", b.hype.level, top - 1)
	perfect(b, 1)
	equal("and gets it back", b.hype.level, top)
	b = perfect(bare({ rng = never }), 4)
	local level = b.hype.level
	miss(b)
	equal("below the top a miss only drains", b.hype.level, level)
	miss(b)
	equal("and empty, a level is lost", b.hype.level, level - 1)
	-- a ghost note played counts as a perfect parry does, up to ETHEREAL; a miss still ends the run
	local function smash(x)
		x:push({ line = 0, dir = "out", start = x.clock, at = x.clock + 0.8, dmg = 0, rally = 1, bats = false })
		local g = blow(x, x.clock + 1)
		run(x, 0.5)
		x.clock = g.at
		x:press(0)
		x.balls = {}
		return x
	end
	b = perfect(bare({ rng = never }), D.meter.flawless - 2)
	smash(b)
	equal("a ghost is one of the twelve", b.run, D.meter.flawless - 1)
	equal("not yet", b.hype.level, top - 1)
	smash(b)
	equal("a ghost reaches ETHEREAL", b.hype.level, top)
	b = smash(smash(bare({ rng = never })))
	check("two ghosts climb a level", b.hype.level == 2 and b.hype.progress == 0)
	miss(b)
	equal("a miss after them begins the run again", b.run, 0)

	b = perfect(bare({ rng = never }), 5)
	b.ward = 3
	local before = b.hype.progress
	miss(b)
	check("a warded blow is still a miss", b.hype.progress < before and b.run == 0)

	-- dealt: the game's multipliers, the top 1.5 times the one below; taken: 1, about 1.4, 2
	local x = bare()
	x.hype.level = top - 1
	near("below the top", x:worth(top - 1), 2.2)
	near("the top", x:worth(top), 2.2 * 1.5)
	near("taken there", x:taken(), 1.375)
	x.hype.level = top
	near("taken at the top", x:taken(), 2)
	x.hype.level = 1
	near("and at the bottom", x:taken(), 1)
	for _, case in ipairs({ { 1, 6, 30 }, { top - 1, 8, 66 }, { top, 12, 99 } }) do
		local y = bare({ rng = never })
		y.hype.level = case[1]
		blow(y, y.clock + 0.1)
		run(y, 0.25)
		equal("a blow at level " .. case[1], HP - y.player.hp, case[2])
		y = bare({ rng = never })
		y.hype.level = case[1]
		y:fire(1, y.clock)
		run(y, 2)
		equal("Fire at level " .. case[1], y.enemies[1].maxHp - y.enemies[1].hp, case[3])
	end
	-- a reflected skill scales too
	local y = bare({ rng = always })
	y:fire(1, y.clock)
	y.hype.level = top
	local events = run(y, 4)
	equal("reflected Fire at ETHEREAL", HP - y.player.hp, 60)
	local e = find(events, "damage", "player")
	check("which is told", e.top and e.hype.level == top - 1)
	local m = perfect(bare({ rng = never }), 2):meter()
	check("two perfect parries climb a level", m.level == 2 and m.progress == 0)
end

-- The enemy's attacks --------------------------------------------------------
do
	local b = new()
	equal("turns", b.turns, 76)
	equal("the enemy follows the tune", b.plays, "tune")
	-- and rests no turn: the chart's tune covers every other one, the leading instrument the rest
	for _, k in ipairs({ 2, 3, 4, 5, 6, 7 }) do
		local x = new({ rng = never })
		x:plan(k, x:due(k))
		local attack = x.events[#x.events]
		check("the tune has blows at turn " .. k, x.chart.lead[k + 1] == "drums" or #attack.balls > 0)
	end
	-- the choosing: busiest when clear, quietest when crowded, never twice running
	for k = 2, 40, 2 do
		local live = {}
		for _, name in ipairs(D.instruments) do
			local n = #b:partOf(name, k)
			if n >= 2 then
				live[#live + 1] = n
			end
		end
		table.sort(live)
		if #live > 0 then
			equal("busiest at turn " .. k, #b:partOf(b:choose(k, 0, ""), k), live[#live])
			equal("quietest at turn " .. k, #b:partOf(b:choose(k, 4, ""), k), live[1])
		end
		local first = b:choose(k, 0, "")
		check("not twice running at " .. k, #live < 2 or b:choose(k, 0, first) ~= first)
	end
	for rank, level in ipairs(D.levels) do
		for _, plays in ipairs({ "own", "tune", "drums", "guitar" }) do
			local x = new({ rank = rank, plays = plays, rng = never })
			local all, per = {}, {}
			for k = 0, x.turns - 1, 2 do
				x:plan(k, x:due(k))
				x.balls = {}
			end
			for _, e in ipairs(x.events) do
				if e.type == "attack" then
					local heavy, n = 0, 0
					for _, ball in ipairs(e.balls) do
						all[#all + 1] = ball
						local second = ball.twin and ball.twin < ball.id
						n = n + (second and 0 or 1)
					end
					per[#per + 1] = n
				end
			end
			local ok, last, count, heavies, twins = true, -9, 0, 0, 0
			local rows = {}
			for _, r in ipairs(level.rows) do
				rows[r] = true
			end
			for _, ball in ipairs(all) do
				local second = ball.twin and ball.twin < ball.id
				if second then
					twins = twins + 1
				else
					ok = ok and ball.at - last >= level.gap - 1e-9 and rows[ball.line]
					last, count = ball.at, count + 1
					heavies = heavies + (ball.heavy and 1 or 0)
				end
			end
			local what = "rank " .. rank .. " " .. plays
			check(what .. ": blows on its lines, no closer than " .. level.gap, ok and count > 20)
			local most = 0
			for _, n in ipairs(per) do
				most = math.max(most, n)
			end
			check(what .. ": at most 6 blows an attack", most <= 6)
			equal(what .. ": every 5th heavy", heavies, level.heavy > 0 and count // level.heavy or 0)
			check(what .. ": twins", level.twin == 0 and twins == 0 or twins > 0)
			for _, ball in ipairs(all) do
				ok = ok and (ball.line == 0 or ball.line == 3)
				if ball.twin then
					for _, o in ipairs(all) do
						if o.id == ball.twin then
							ok = ok and o.line == 3 - ball.line and o.at == ball.at
						end
					end
				end
			end
			check(what .. ": two lines, a twin on both", ok and #level.rows <= 2)
		end
	end
end

-- Whole fights ---------------------------------------------------------------
local function fight(opts, play, skill)
	local b = new(opts)
	if skill then
		b:select(skill)
	end
	local DT, events = 1 / 120, {}
	local tried = {}
	while not b:finished() and b.clock < chart.duration + 2 do
		-- a player who parries casts as soon as there is the ether, on the beat
		if skill and b.ether >= D.skills[skill].cost and math.abs(b:offBeat(b.clock)) <= DT then
			b:cast(0)
		end
		for _, e in ipairs(b:update(DT)) do
			events[#events + 1] = e
		end
		for _, x in ipairs(b.balls) do
			if x.dir == "in" and not x.done and not tried[x] and b.clock >= x.at - DT / 2 then
				tried[x] = true
				if play(x) then
					b:press(x.line)
				end
			end
		end
	end
	return b, events
end
do
	math.randomseed(7)
	for rank = 1, 4 do
		local b, events = fight({ rank = rank }, function() return true end, 1)
		equal("perfect play wins rank " .. rank, b.phase, "won")
		equal("unhurt", b.player.hp, HP)
		check("with a victory and xp", find(events, "victory") and find(events, "victory").xp > 0)
		print(string.format("  rank %d, perfect, on Fire: won at %.0f s, %d parries", rank, b.clock,
			types(events).parried))
		local c = fight({ rank = rank }, function() return false end)
		equal("no parries loses rank " .. rank, c.phase, "lost")
		equal("at nothing", c.player.hp, 0)
	end
	local b = new()
	b.clock = chart.duration - 0.6
	b.next, b.fed = 1e9, true
	b.enemies[1].hp = 100
	run(b, 0.3)
	equal("at the song's end the healthier wins", b.phase, "won")
end

-- Every fight of the game ----------------------------------------------------
do
	for c, chapter in ipairs(Data.chapters) do
		local list = { chapter.boss }
		for _, id in ipairs(chapter.enemies) do
			list[#list + 1] = id
		end
		for _, id in ipairs(list) do
			local def = Data.enemies[id]
			local own = assert(Charts[def.track], "no chart for " .. def.track)
			local b = Rally.new(Data, { D = D, chart = own, enemy = id, chapter = c })
			local what = "chapter " .. c .. " " .. id
			equal(what .. ": its level", b.rank, chapter.harder and chapter.harder[id] or def.rank)
			equal(what .. ": its health", b.enemies[1].hp,
				math.floor(def.hp * (def.boss and 1 or chapter.enemyScale or 1) + 0.5))
			equal(what .. ": overridden", Rally.new(Data, { D = D, chart = own, enemy = id, chapter = c, rank = 2 }).rank, 2)
			-- played perfectly, Fire chosen: won well inside the song, with blows early enough not to be a wait
			math.randomseed(11)
			local DT, tried, first = 1 / 60, {}, nil
			b:select(1)
			while not b:finished() and b.clock < own.duration + 2 do
				b:update(DT)
				for _, x in ipairs(b.balls) do
					first = first or x.at
					if x.dir == "in" and not x.done and not tried[x] and b.clock >= x.at - DT / 2 then
						tried[x] = true
						b:press(x.line)
					end
				end
			end
			equal(what .. ": perfect play wins", b.phase, "won")
			print(string.format("  %s (%s, level %d, %d HP): first blow at %.0f s, won at %.0f s of %.0f", what, def.track,
				b.rank, b.enemies[1].maxHp, first, b.clock, own.duration))
		end
	end
	local b = Rally.new(Data, { D = D, chart = Charts.battle, enemy = "warden", opening = "ambush" })
	equal("an ambush is told", b:update(0)[1].splash, "AMBUSH")
	-- at the song's end the greater share of health wins, not the greater number
	local x = Rally.new(Data, { D = D, chart = Charts.boss_final, enemy = "balthazar", chapter = 4 })
	x.next, x.fed = 1e9, true
	x.clock = Charts.boss_final.duration - 0.6
	x.player.hp, x.enemies[1].hp = 150, 300
	for _ = 1, 60 do
		x:update(1 / 120)
	end
	equal("three quarters against half", x.phase, "won")
end

print(string.format("%d checks, %d failures", checks, failures))
os.exit(failures == 0 and 0 or 1)
