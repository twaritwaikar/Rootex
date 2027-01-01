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
		equal(D.skills[i].name .. " fired", seen.fire, math.ceil(700 / D.skills[i].damage))
		check("victory is told", seen.victory == 1 and seen.defeat == 1)
		equal("enemy is down", battle.enemies[1].hp, 0)
	end
	local battle = new()
	run(battle, 220)
	equal("doing nothing loses", battle.phase, "lost")
	equal("at 0 HP", battle.player.hp, 0)
end

print(string.format("%d checks, %d failures", checks, failures))
os.exit(failures == 0 and 0 or 1)
