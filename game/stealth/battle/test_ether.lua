-- Headless tests of the ether combat's rules: texlua game/stealth/battle/test_ether.lua (or lua)
local here = arg and arg[0] and arg[0]:match("^(.*[/\\])") or "game/stealth/battle/"
local Ether = dofile(here .. "ether_rules.lua")
local D = dofile(here .. "ether_data.lua")
local Maps = dofile(here .. "ether_maps.lua")
local Beats = dofile(here .. "beatmaps.lua")["game/assets/music/boss.wav"]
local Data = dofile(here .. "data.lua")
local GRID = Ether.grid(Beats.beats, Beats.downbeat)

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

local function new(opts)
	local o = { D = D, maps = Maps.boss, grid = GRID, enemy = "warden", first = 8, uses = {} }
	for k, v in pairs(opts or {}) do
		o[k] = v
	end
	return Ether.new(Data, o)
end

-- Plays on in frames, pressing as a player would. play(note) -> false to let it pass
local function run(battle, seconds, play, seen)
	local DT = 1 / 120
	local held = {}
	local t = 0
	while t < seconds and not battle:finished() do
		t = t + DT
		for lane, note in pairs(held) do
			if battle.clock >= note.t + note.hold then
				battle:release(lane)
				held[lane] = nil
			end
		end
		for _, n in ipairs(battle.notes) do
			if not n.state and not n.tried and battle.clock >= n.t - DT / 2 then
				n.tried = true
				if play and play(n) then
					local got = battle:press(n.lane)
					if got == "hold" then
						held[n.lane] = n
					elseif got then
						battle:release(n.lane)
					end
				end
			end
		end
		for _, e in ipairs(battle:update(DT)) do
			if seen then
				seen(e)
			end
		end
	end
end

local function all()
	return true
end

-- the grid and the snapping
do
	check("the grid runs on the song's beats", math.abs(GRID[1] - Beats.beats[(Beats.downbeat - 1) % 4 + 1]) < 1e-9)
	equal("half beats between", GRID[3], Beats.beats[(Beats.downbeat - 1) % 4 + 2])
	local a, b = GRID[41], GRID[43]
	equal("a quarter note takes the nearest beat", Ether.slot(GRID, a + (b - a) * 0.4, 1), a)
	equal("and the next one from over half way", Ether.slot(GRID, a + (b - a) * 0.6, 1), b)
	equal("an eighth takes a half beat", Ether.slot(GRID, a + (b - a) * 0.4, 2), GRID[42])
	check("a sixteenth lands between", math.abs(Ether.slot(GRID, a + (b - a) * 0.26, 4) - (a + GRID[42]) / 2) < 1e-9)
	local out = Ether.snap(GRID, { { t = a, lane = 0, hold = 0 }, { t = a + 0.01, lane = 1, hold = 0 } }, 1)
	equal("notes on one step merge", #out, 1)
	out = Ether.snap(GRID, { { t = a, lane = 0, hold = 0 }, { t = a + 0.05, lane = 1, hold = b - a } }, 1)
	equal("the long one wins", out[1].hold > 0, true)
	out = Ether.snap(GRID, { { t = a, lane = 0, hold = GRID[49] - a }, { t = b, lane = 0, hold = 0 },
		{ t = b, lane = 1, hold = 0 } }, 1)
	equal("nothing of a lane falls inside a long note", #out, 2)
end

-- the numbers
do
	local battle = new()
	equal("player", battle.player.hp, 100)
	equal("enemy", battle.enemies[1].hp, 700)
	local want = { { 8, 60 }, { 16, 120 }, { 32, 280 } }
	for i, skill in ipairs(D.skills) do
		equal(skill.name .. " need", skill.need, want[i][1])
		equal(skill.name .. " damage", skill.damage, want[i][2])
	end
	equal("the song starts before the first bar", battle.start, GRID[8 * 8 + 1] - 2.6)
	equal("strike follows the drums", battle:track(1).name, "Drums")
	equal("rage the guitar", battle:track(2).name, "Guitar")
	equal("flood the choir", battle:track(3).name, "Choir")
	equal("the enemy the drums", battle:track(nil).name, "Drums")
	equal("another track can be chosen", new({ uses = { "Piano" } }):track(1).name, "Piano")
end

-- a bar the chosen track leaves empty borrows the drums'
do
	local battle = new({ uses = { "Piano" } })
	local borrowed, own = 0, 0
	for k = 8, 60 do
		local a, z, any = GRID[k * 8 + 1], GRID[k * 8 + 9], false
		for _, n in ipairs(battle:track(1).notes) do
			any = any or (n[1] >= a and n[1] < z - 0.5)
		end
		local notes = battle:barNotes(k, false, 1)
		if not any and #notes > 0 then
			borrowed = borrowed + 1
		elseif any then
			own = own + 1
		end
	end
	check("empty bars of the piano are filled", borrowed > 10)
end

-- difficulty thins one map; anger adds notes
do
	local counts = {}
	for _, per in ipairs({ 1, 2, 4, 8 }) do
		local battle, n, angry = new({ per = per }), 0, 0
		for k = 8, 40 do
			n = n + #battle:barNotes(k, false, 1)
			angry = angry + #battle:barNotes(k, true, 1)
		end
		counts[#counts + 1] = n
		check("anger adds notes at 1/" .. per * 4, angry >= n)
	end
	check("finer grids keep more", counts[1] < counts[2] and counts[2] < counts[3] and counts[3] <= counts[4])
end

-- a skill fires when its ether is full, and the enemy answers from the next bar leaving 1.7 s
do
	local battle = new()
	local fired, turnAt, notesBefore = nil, nil, 0
	run(battle, 60, function(n)
		return not n.foe
	end, function(e)
		if e.type == "note" and e.grade == "good" and not fired then
			notesBefore = notesBefore + 1
		elseif e.type == "fire" and not fired then
			fired = e.time
		elseif e.type == "turn" and e.foe and not turnAt then
			turnAt = { at = battle:barAt(battle.foeAt), now = e.time, forced = e.forced }
		end
	end)
	equal("eight notes fill Strike", notesBefore, 8)
	check("the enemy's turn follows", turnAt and not turnAt.forced)
	check("it leaves time to get ready", turnAt.at - turnAt.now >= 1.7)
	check("and no more than a bar over", turnAt.at - turnAt.now < 1.7 + 2)
end

-- the enemy's turn is two bars; each note let pass costs 4
do
	local battle = new()
	local misses, turns, lost = 0, 0, 0
	local before
	run(battle, 40, function(n)
		return not n.foe
	end, function(e)
		if e.type == "turn" and e.foe and not before then
			before = { from = battle.foeAt, hp = battle.player.hp }
			-- at the meter's bottom, where a miss costs the least
			battle.hype.level, battle.hype.progress, battle.run = 1, 0, 0
		elseif e.type == "note" and e.foe and e.grade == "miss" and turns == 0 then
			misses = misses + 1
		elseif e.type == "turn" and not e.foe and turns == 0 then
			turns = 1
			lost = before.hp - battle.player.hp
			equal("two bars", battle.clock > battle:barAt(before.from + 2), true)
		end
	end)
	check("notes were let pass", misses > 0)
	equal("4 for each miss", lost, 4 * misses)
end

-- parried: nothing is lost
do
	local battle = new()
	run(battle, 40, all)
	equal("no damage when all are met", battle.player.hp, 100)
end

-- a skill not filled in 14 bars: the enemy strikes first
do
	local battle = new()
	local forced
	run(battle, 60, nil, function(e)
		if e.type == "turn" and e.foe and not forced then
			forced = { bar = battle.foeAt, forced = e.forced }
		end
	end)
	check("forced", forced and forced.forced)
	equal("after 14 bars", forced.bar, 8 + 14)
end

-- Fervor: +5 a bar connected, +4 a note missed, -4 an enemy bar; at 100, 20 damage and back to 40
do
	local battle = new()
	battle:update(0.01)
	equal("the first bar", battle.fervor, 5)
	battle.fervor = 0
	local misses, bars, last = 0, 0, battle.lastBar
	run(battle, 12, nil, function(e)
		if e.type == "note" and not e.foe then
			misses = misses + 1
		end
	end)
	bars = battle.lastBar - last
	equal("bars and misses", battle.fervor, math.min(100, bars * 5 + misses * 4))
	battle = new()
	battle:update(0.01)
	-- to the middle of bar 7, then the enemy's turn begins and one bar line is crossed
	battle:update(GRID[7 * 8 + 5] - battle.clock)
	battle.foeAt, battle.fervor = 9, 50
	battle.turnStart = 11
	battle:update(GRID[8 * 8 + 3] - battle.clock)
	equal("an enemy bar takes 4", battle.fervor, 46)
	battle = new()
	battle:update(0.01)
	battle.foeAt, battle.turnStart = 9, 11
	run(battle, (GRID[11 * 8 + 1] - battle.clock) - 0.05, all)
	local hp = battle.player.hp
	battle.fervor = 100
	battle:update(0.1)
	equal("the lash: 20 damage", hp - battle.player.hp, 20)
	equal("and back to 40", battle.fervor, 40)
	equal("your turn again", battle.foeAt, nil)
end

-- long notes are held
do
	local battle = new()
	local function one(hold)
		battle.notes = { { t = battle.clock + 0.5, lane = 0, hold = hold, skill = 1 } }
		battle.gen = battle.bars
		battle.bars = 10000
		return battle.notes[1]
	end
	local note = one(1)
	battle:update(0.5)
	equal("a long note is taken", battle:press(0), "hold")
	equal("let go early, it is missed", battle:release(0), "miss")
	note = one(1)
	battle:update(0.5)
	battle:press(0)
	battle:update(0.85)
	equal("let go near its end, it is met", battle:release(0), "good")
	note = one(1)
	battle:update(0.5)
	battle:press(0)
	battle:update(1.2)
	equal("held through", note.state, "done")
	note = one(0)
	battle:update(0.5 + 0.11)
	equal("0.11 s late is met", battle:press(0), "good")
	note = one(0)
	battle:update(0.5 - 0.13)
	equal("0.13 s early is not", battle:press(0), nil)
	note = one(0)
	battle:update(0.45)
	equal("ahead counts into the press", battle:press(0, 0.05), "good")
	local late = new({ latency = 0.1 })
	late.notes = { { t = late.clock + 0.5, lane = 1, hold = 0, skill = 1 } }
	late:update(0.6)
	equal("latency is taken off presses", late:press(1), "good")
end

-- played through: every skill wins, and the log of events is whole
do
	for i = 1, 3 do
		local battle = new()
		battle:choose(i)
		local seen = {}
		run(battle, 220, all, function(e)
			seen[e.type] = (seen[e.type] or 0) + 1
		end)
		equal(D.skills[i].name .. " alone wins", battle.phase, "won")
		check(D.skills[i].name .. " fired, sooner with the hype meter", seen.fire >= 1
			and seen.fire < math.ceil(700 / D.skills[i].damage))
		check("victory is told", seen.victory == 1 and seen.defeat == 1)
		equal("enemy is down", battle.enemies[1].hp, 0)
	end
	local battle = new()
	run(battle, 220)
	equal("doing nothing loses", battle.phase, "lost")
	equal("at 0 HP", battle.player.hp, 0)
end

-- the hype meter: the other fights' steps and multipliers, climbed and lost the ether fight's way
do
	local steps, worth, M = Data.hype.steps, Data.hype.multipliers, D.meter
	local top = #worth
	local function perfect(battle, n)
		for _ = 1, n or 1 do
			battle:climb(true)
		end
		return battle
	end
	local function at(level, progress)
		local battle = new()
		battle.clock, battle.gen, battle.turnStart = GRID[65], 9999, 8
		battle.hype.level, battle.hype.progress = level, progress or 0
		return battle
	end
	-- lets a note (foe: a parry) pass
	local function miss(battle, foe)
		battle.player.hp, battle.phase = 100, "player"
		battle.notes = { { t = battle.clock + 0.2, lane = 0, hold = 0, foe = foe, skill = 1 } }
		local seen
		for _, e in ipairs(battle:update(0.2 + D.tuning.window + 0.01)) do
			seen = e.type == "note" and e or seen
		end
		return battle, seen
	end
	local function press(level, off)
		local battle = at(level)
		battle.notes = { { t = battle.clock + 0.5, lane = 0, hold = 0, skill = 1 } }
		battle:update(0.5 + off)
		battle:press(0)
		return battle
	end
	equal("a perfect press builds it", press(1, 0).hype.level, 2)
	equal("a good one holds it", press(3, D.tuning.perfect + 0.02).hype.progress, 0)
	equal("a level takes its step of perfects", press(3, 0).hype.progress, 1)
	equal("eight levels, as the other fights have", top, #steps + 1)

	-- from the top, one miss is one level
	for _, foe in ipairs({ false, true }) do
		local battle, seen = miss(at(top), foe)
		equal("one miss leaves the top", battle.hype.level, top - 1)
		equal("and the event says so", seen.hype.level, top - 1)
		miss(battle, foe)
		equal("the next does not drop again", battle.hype.level, top - 1)
	end
	-- below it, one miss only drains
	for level = 2, top - 1 do
		for _, progress in ipairs({ steps[level], steps[level] / 2, 0 }) do
			local battle, seen = miss(at(level, progress), false)
			equal("one miss at level " .. level .. " with " .. progress, battle.hype.level, level)
			check("it drains", seen.hype.progress < progress or progress == 0)
			check("and shows nothing under empty", seen.hype.progress >= 0)
		end
		local battle = at(level, steps[level])
		local misses = 0
		while battle.hype.level == level and misses < 20 do
			miss(battle, misses % 2 == 1)
			misses = misses + 1
		end
		equal("misses in a row to lose level " .. level .. " from full", misses, 5)
		equal("one level only", battle.hype.level, level - 1)
		equal("with its bar part filled", battle.hype.progress, M.refill * steps[level - 1])
		if level > 2 then
			miss(battle)
			equal("so that one more does not drop it again", battle.hype.level, level - 1)
		end
		battle = at(level)
		miss(battle)
		battle:climb(false)
		miss(battle)
		equal("misses apart, on an empty bar, lose nothing", battle.hype.level, level)
		miss(battle)
		equal("two in a row on it do", battle.hype.level, level - 1)
	end
	equal("the bottom is the bottom", miss(at(1)).hype.level, 1)

	local cost = { 4, 4, 5, 5, 5, 5, 6, 8 }
	for level = 1, top do
		local battle = miss(at(level, 1), true)
		equal("a parry missed at level " .. level .. " costs", 100 - battle.player.hp, cost[level])
		equal("an own note missed costs nothing", miss(at(level, 1)).player.hp, 100)
	end

	-- the top is only for a flawless run
	local need = M.flawless
	local total = 0
	for _, step in ipairs(steps) do
		total = total + step
	end
	check("as long as the other fights' top takes, at least", need >= total)
	equal("one short of the run is not there", perfect(new(), need - 1).hype.level, top - 1)
	equal("the whole run is", perfect(new(), need).hype.level, top)
	local battle = perfect(new(), need - 2)
	battle:climb(false)
	battle:climb(false)
	equal("a good note adds nothing to the run", battle.hype.level, top - 1)
	battle = perfect(at(1), need)
	miss(battle)
	equal("after a miss it takes the whole run again", perfect(battle, need - 1).hype.level, top - 1)
	equal("which gets it back", perfect(battle).hype.level, top)
	battle = at(1)
	local best = 1
	for _ = 1, 20 do
		perfect(battle, need - 1)
		best = math.max(best, battle.hype.level)
		miss(battle, true)
	end
	equal("broken runs never reach the top", best, top - 1)

	for _, level in ipairs({ 1, 4, top }) do
		for i, skill in ipairs(D.skills) do
			battle = at(level)
			battle.locked = i
			battle:fire()
			local amount = math.floor(skill.damage * (level == top and worth[top - 1] * M.damage or worth[level]) + 0.5)
			local hit
			for _, e in ipairs(battle:update(D.tuning.land + 0.01)) do
				hit = (e.type == "damage" and e.target == 1) and e or hit
			end
			equal(skill.name .. " at level " .. level, hit and hit.amount, math.min(700, amount))
		end
	end
	battle = new()
	local punch = {}
	for level = 1, top do
		battle.hype.level = level
		punch[level] = battle:meter().punch
		check("the multiplier rises at level " .. level, level == 1 or battle:worth(level) > battle:worth(level - 1))
	end
	check("the top is a jump of its own", battle:worth(top) - battle:worth(top - 1)
		> 3 * (battle:worth(top - 1) - battle:worth(top - 2)))
	check("and lands a clear step harder", punch[top] == 1 and punch[top - 1] < 0.6 and punch[1] == 0)
end

print(string.format("%d checks, %d failures", checks, failures))
os.exit(failures == 0 and 0 or 1)
