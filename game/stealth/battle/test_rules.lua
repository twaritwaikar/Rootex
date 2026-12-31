-- Headless battle tests: texlua game/stealth/battle/test_rules.lua  (or lua, from anywhere)
local folder = (arg and arg[0] or ""):match("^(.*[/\\])") or "./"
local Rules = dofile(folder .. "rules.lua")
local Data = dofile(folder .. "data.lua")

local DT = 1 / 60

local function random(seed)
	local state = seed % 2147483647
	if state == 0 then
		state = 1
	end
	return function()
		state = (state * 48271) % 2147483647
		return (state - 1) / 2147483646
	end
end

local function gauss(rng, sd)
	return sd * math.sqrt(-2 * math.log(1 - rng())) * math.cos(2 * math.pi * rng())
end

-- A made-up grid of 150 BPM, beats at 0.13 + 0.4 n
local Rhythm = dofile(folder .. "rhythm.lua")
local GRID = {
	beatAt = function(_, t) return (t - 0.13) / 0.4 end,
	timeOf = function(_, b) return 0.13 + b * 0.4 end,
}
local function new(opts)
	opts.rng = opts.rng or random(7)
	opts.rhythm = opts.rhythm or { grid = GRID, latency = 0 }
	opts.parries = opts.parries or false -- chance: only the tests of it want it
	return Rules.new(Data, opts)
end

-- Steps until pred(event) matches; returns that event and everything seen. The player's own notes are
-- played on the way, each a good one, unless b.idle
local function untilEvent(b, pred, seen)
	seen = seen or {}
	for _ = 1, 60 * 60 do
		if not b.idle and b.phase == "player" and b.action then
			for _, note in ipairs(b.action.notes) do
				if not note.grade and note.time <= b.clock then
					b:press(note.key, note.time + 0.07 - b.clock)
				end
			end
		end
		for _, e in ipairs(b:update(DT)) do
			seen[#seen + 1] = e
		end
		for _, e in ipairs(seen) do
			if pred(e) then
				return e, seen
			end
		end
	end
	error("event never happened (phase " .. b.phase .. ")")
end

local function ofType(kind)
	return function(e)
		return e.type == kind
	end
end

local function count(list, kind)
	local n = 0
	for _, e in ipairs(list) do
		if e.type == kind then
			n = n + 1
		end
	end
	return n
end

-- advance so that the clock is exactly `time`
local function to(b, time, seen)
	for _, e in ipairs(b:update(time - b.clock)) do
		if seen then
			seen[#seen + 1] = e
		end
	end
end

local passed = 0
local function test(name, fn)
	local ok, err = pcall(fn)
	if not ok then
		print("FAIL " .. name .. ": " .. tostring(err))
		os.exit(1)
	end
	passed = passed + 1
end

-- A spotted battle against `enemy`, up to the notes of its first attack
local function attacked(enemy, seed, opts)
	opts = opts or {}
	opts.enemies, opts.opening, opts.rng = { enemy or "apprentice" }, "spotted", random(seed or 3)
	local b = new(opts)
	local e, seen = untilEvent(b, ofType("notes"))
	return b, e.notes, seen
end

local Rhythm2 = dofile(folder .. "rhythm.lua")

-- Presses every note of the attack at its time plus `off`
local function defend(b, notes, seen, off, key)
	for _, note in ipairs(notes) do
		to(b, note.time + off, seen)
		b:press(key or note.key)
	end
	untilEvent(b, ofType("command"), seen)
end

test("a parry on the blow parries it, a loose one gets clear, anything else is damage", function()
	for _, case in ipairs({ { 0.0, "parry" }, { -0.08, "parry" }, { 0.03, "parry" }, { 0.06, "dodge" },
		{ -0.13, "dodge" }, { -0.2, "damage" }, { 0.09, "damage" }, { 0, "damage", "up" } }) do
		local b, notes, seen = attacked("warden")
		assert(notes[1].key == "parry")
		defend(b, notes, seen, case[1], case[3])
		assert(count(seen, case[2]) >= 1, "offset " .. case[1] .. " is no " .. case[2])
		assert((b.player.hp == b.player.maxHp) == (case[2] ~= "damage"), "hp at offset " .. case[1])
	end
end)

test("mashing does not work", function()
	local b, notes, seen = attacked("warden")
	while b.clock < notes[#notes].time + 0.2 do
		b:press("parry")
		for _, key in ipairs(Rhythm2.KEYS) do
			b:press(key)
		end
		to(b, b.clock + 0.05, seen)
	end
	assert(count(seen, "dodge") + count(seen, "parry") == 0 and b.player.hp < b.player.maxHp)
end)

test("parrying every note counters", function()
	local b, notes, seen = attacked("apprentice")
	defend(b, notes, seen, 0, "parry")
	assert(count(seen, "parry") == #notes and count(seen, "counter") == 1)
	assert(b.enemies[1].hp < b.enemies[1].maxHp and b.player.hp == b.player.maxHp)
	local c, cnotes, cseen = attacked("apprentice")
	defend(c, cnotes, cseen, -0.13)
	assert(count(cseen, "dodge") == #cnotes and count(cseen, "counter") == 0)
end)

test("big dt keeps event order", function()
	local b = new({ enemies = { "caster" }, opening = "spotted" })
	local events = b:update(30)
	local last = 0
	for _, e in ipairs(events) do
		assert(e.time >= last)
		last = e.time
	end
	assert(b.phase == "command")
end)

test("break, one more, eclipse, broken enemy loses its turn", function()
	local b = new({ enemies = { "warden" } }) -- weak to shadow, 110 break
	local seen = {}
	untilEvent(b, ofType("command"), seen)
	b.player.ap = 6
	assert(not b:choose("eclipse"))
	assert(b:choose("umbral_fang")) -- 60 of 130 break
	untilEvent(b, ofType("tell"), seen)
	seen = {}
	untilEvent(b, ofType("command"), seen)
	b.enemies[1].hp = 500
	assert(b:choose("umbral_fang")) -- 120 of 130
	seen = {}
	untilEvent(b, ofType("command"), seen)
	b.enemies[1].hp, b.player.ap = 500, 6
	assert(b:choose("umbral_fang")) -- broken
	seen = {}
	local command = untilEvent(b, ofType("command"), seen)
	assert(count(seen, "break") == 1 and count(seen, "one_more") == 1 and command.oneMore)
	assert(count(seen, "turn") == 0 and b.enemies[1].broken)
	b.enemies[1].hp = 500
	assert(b:choose("eclipse"))
	seen = {}
	untilEvent(b, ofType("command"), seen)
	assert(count(seen, "stun_skip") == 1 and count(seen, "attack") == 0)
	assert(not b.enemies[1].broken and b.enemies[1].brk == 0)
end)

test("broken enemy that is not eclipsed skips and recovers", function()
	local b = new({ enemies = { "warden" } })
	untilEvent(b, ofType("command"))
	b.enemies[1].brk = 100
	assert(b:choose("strike")) -- steel is not the warden's weakness
	untilEvent(b, ofType("tell"))
	assert(not b.enemies[1].broken and b.enemies[1].brk == 100)
	untilEvent(b, ofType("command"))
	b.player.ap = 6
	assert(b:choose("umbral_fang"))
	local seen = {}
	untilEvent(b, ofType("command"), seen) -- one more
	assert(b:choose("veil"))
	seen = {}
	untilEvent(b, ofType("command"), seen)
	assert(count(seen, "broken_skip") == 1 and count(seen, "recover") == 1 and count(seen, "attack") == 0)
end)

test("ambush: free hit, then the player's turn", function()
	local b = new({ enemies = { "warden" }, opening = "ambush" })
	local command, seen = untilEvent(b, ofType("command"))
	assert(seen[1].splash == "AMBUSH" and count(seen, "action") == 1 and count(seen, "damage") == 1)
	assert(count(seen, "attack") == 0 and not command.oneMore)
	assert(b.enemies[1].hp < b.enemies[1].maxHp and b.enemies[1].brk > 0)
end)

test("spotted: warden first; normal: player first", function()
	local _, seen = untilEvent(new({ opening = "spotted" }), ofType("command"))
	assert(count(seen, "attack") == 1)
	_, seen = untilEvent(new({}), ofType("command"))
	assert(count(seen, "attack") == 0)
end)

test("snuff costs the enemy one turn, not two in a row", function()
	local b = new({ chapter = 2, enemies = { "apprentice" } })
	untilEvent(b, ofType("command"))
	for i = 1, 2 do
		b.player.ap, b.enemies[1].hp = 6, 70
		assert(b:choose("snuff"))
		local seen = {}
		untilEvent(b, ofType("command"), seen)
		assert(count(seen, "stun_skip") == (i == 1 and 1 or 0), "use " .. i)
	end
end)

test("veil widens the next window", function()
	local b = new({ enemies = { "apprentice" } })
	untilEvent(b, ofType("command"))
	assert(b:choose("veil"))
	local seen = {}
	-- the veil needs its own keys hit
	local own = untilEvent(b, ofType("notes"))
	for _, note in ipairs(own.notes) do
		to(b, note.time, seen)
		b:press(note.key)
	end
	local notes
	local e = untilEvent(b, function(e) return e.type == "notes" and e.enemy end, seen)
	to(b, e.notes[1].time + Data.tuning.dodge.late * 1.25, seen)
	assert(b:press("parry") == "good")
end)

test("boss has a second phase that cannot be skipped", function()
	local b = new({ enemies = { "waking_ward" } })
	untilEvent(b, ofType("command"))
	b.enemies[1].hp, b.player.ap = 220, 6
	assert(b:choose("umbral_fang"))
	local seen = {}
	untilEvent(b, ofType("command"), seen)
	assert(count(seen, "phase") == 1 and b.enemies[1].phase == 2 and b.enemies[1].hp == 210)
end)

test("xp and level up", function()
	local b = new({ enemies = { "warden" }, xp = 20 })
	untilEvent(b, ofType("command"))
	b.enemies[1].hp = 1
	b:choose("strike")
	local _, seen = untilEvent(b, ofType("level_up"))
	assert(count(seen, "victory") == 1 and b.phase == "won")
	assert(b.player.level == 2 and b.player.xp == 5 and b.player.maxHp == 138)
end)

-- Bots ----------------------------------------------------------------------

-- ring: the share of notes a bot presses; sd, how far off it is (of its own and the enemy's alike); parry, the
-- share of the enemy's it times for the parry rather than pressing early to get clear
local SKILL = {
	poor = { ring = 0.75, sd = 0.16, parry = 0.1, smart = false },
	average = { ring = 0.85, sd = 0.085, parry = 0.3, smart = true },
	good = { ring = 0.97, sd = 0.045, parry = 0.6, smart = true },
}

local function decide(b, bot, rng)
	local options = {}
	for _, o in ipairs(b:options()) do
		options[o.id] = o.enabled and o or nil
	end
	if not bot.smart then
		-- a poor player mostly mashes Strike and remembers skills now and then
		if rng() < 0.5 then
			return "strike"
		end
		local list = {}
		for _, o in ipairs(b:options()) do
			if o.enabled then
				list[#list + 1] = o.id
			end
		end
		return list[math.floor(rng() * #list) + 1]
	end
	local target
	for i, e in ipairs(b.enemies) do
		if e.hp > 0 and (not target or e.broken or e.hp < b.enemies[target].hp) then
			target = i
		end
	end
	local e = b.enemies[target]
	local weak = Data.enemies[e.id].weak
	local function isWeak(id)
		for _, w in ipairs(weak) do
			if Data.skills[id].element == w then
				return true
			end
		end
	end
	if options.eclipse and e.broken then
		return "eclipse", target
	end
	if options.veil and b.player.hp < b.player.maxHp * 0.45 then
		return "veil"
	end
	for _, id in ipairs({ "umbral_fang", "blood_thorn", "snuff" }) do
		if options[id] and isWeak(id) then
			return id, target
		end
	end
	if isWeak("strike") and b.player.ap < 5 then
		return "strike", target
	end
	if options.umbral_fang and b.player.ap >= 5 then
		return "umbral_fang", target
	end
	return "strike", target
end

-- The fights of the balance runs are played on the battle track's drum hits, as in the game
local DRUMS
do
	local Clock = dofile(folder .. "beatclock.lua")
	local map = dofile(folder .. "beatmaps.lua")["game/assets/music/battle.wav"]
	local clock = setmetatable({ map = map }, { __index = Clock })
	DRUMS = {
		beatAt = function(_, t) return t * map.bpm / 60 end,
		timeOf = function(_, beat) return beat * 60 / map.bpm end,
		nextHit = function(_, t) return (clock:nextHit(t)) end,
		inBar = function(_, beat) return clock:inBar(beat) end,
	}
end

local function fight(opts, bot, seed)
	local rng = random(seed * 977 + 13)
	opts.rng = random(seed)
	-- the first numbers of a small seed are all near 0
	for _ = 1, 4 do
		opts.rng()
	end
	opts.rhythm = { grid = DRUMS, latency = 0 }
	local b = Rules.new(Data, opts)
	local blows, turned, countered = 0, 0, 0
	local presses = {}
	local function press(at, fn)
		presses[#presses + 1] = { at = math.max(at, b.clock), fn = fn }
	end
	local stats = { turns = 0, breaks = 0, parries = 0, oneShots = 0, kills = 0 }
	while b.phase ~= "won" and b.phase ~= "lost" do
		assert(b.clock < 900, "fight does not end")
		for _, e in ipairs(b:update(DT)) do
			if e.type == "damage" and e.target ~= "player" and b.action and b.phase == "player" then
				blows = blows + 1
				turned = turned + (e.parried and 1 or 0)
			elseif e.type == "turn" and e.counter then
				countered = countered + 1
			end
			if e.type == "notes" then
				for _, note in ipairs(e.notes) do
					if rng() < bot.ring then
						-- an enemy's: timed to parry, or early, to be sure of getting clear
						local key, early = note.key, 0.01
						if e.enemy then
							early = rng() < bot.parry and 0.02 or 0.1
						end
						press(note.time - early + gauss(rng, bot.sd), function()
							b:press(key)
						end)
					end
				end
			elseif e.type == "damage" and e.target ~= "player" then
				if e.hp <= 0 then
					stats.kills = stats.kills + 1
					-- an enemy which went from full health to none in one move
					local blows = (b.action and b.action.dealt) or e.amount
					if blows >= e.maxHp then
						stats.oneShots = stats.oneShots + 1
					end
				end
			elseif e.type == "turn" and e.who == "player" then
				stats.turns = stats.turns + 1
			elseif e.type == "break" then
				stats.breaks = stats.breaks + 1
			elseif e.type == "parry" then
				stats.parries = stats.parries + 1
			end
		end
		for i = #presses, 1, -1 do
			if presses[i].at <= b.clock then
				table.remove(presses, i).fn()
			end
		end
		if b.phase == "command" then
			assert(b:choose(decide(b, bot, rng)))
		end
	end
	stats.blows, stats.turned, stats.countered = blows, turned, countered
	stats.won, stats.seconds, stats.hp = b.phase == "won", b.clock, b.player.hp / b.player.maxHp
	return stats
end

local RUNS = tonumber(arg and arg[1]) or 200

local function report(chapter, enemies, opening, level)
	local rates = {}
	local line = string.format("ch%d %-22s %-7s L%d", chapter, table.concat(enemies, "+"), opening, level)
	for _, name in ipairs({ "poor", "average", "good" }) do
		local wins, turns, seconds, breaks, shots = 0, 0, 0, 0, 0
		local blows, turned, countered = 0, 0, 0
		for seed = 1, RUNS do
			local s = fight({ chapter = chapter, enemies = enemies, opening = opening, level = level }, SKILL[name], seed)
			blows, turned, countered = blows + s.blows, turned + s.turned, countered + s.countered
			wins = wins + (s.won and 1 or 0)
			shots = shots + (s.oneShots > 0 and 1 or 0)
			turns, seconds, breaks = turns + s.turns, seconds + s.seconds, breaks + s.breaks
		end
		if shots > 0 then
			line = line .. string.format(" 1shot %.0f%%", 100 * shots / RUNS)
		end
		rates[name] = wins / RUNS
		line = line .. string.format(" | %s %3.0f%% %4.1ft %3.0fs %.1fbrk", name:sub(1, 4), 100 * wins / RUNS,
			turns / RUNS, seconds / RUNS, breaks / RUNS)
		line = line .. string.format(" land %.0f%% ctr %.1f", 100 * (1 - turned / math.max(1, blows)), countered / RUNS)
	end
	print(line)
	return rates
end

test("whole fights end and balance is sensible", function()
	local problems = {}
	local function expect(ok, what)
		if not ok then
			problems[#problems + 1] = what
		end
	end
	for chapter, c in ipairs(Data.chapters) do
		for _, enemy in ipairs(c.enemies) do
			for _, opening in ipairs({ "ambush", "spotted" }) do
				local r = report(chapter, { enemy }, opening, c.level)
				expect(r.good >= 0.95, "good player loses to " .. enemy)
				-- no floor for a poor player: damage is the share of keys hit, and the wardens now beat one
				-- who misses a quarter of them
				expect(r.good >= r.poor)
			end
		end
		local boss = report(chapter, { c.boss }, "normal", c.level)
		expect(boss.good >= 0.85, "boss too hard for a good player: " .. c.boss)
		expect(boss.average >= 0.5, "boss too hard for an average player: " .. c.boss)
		expect(boss.poor <= 0.4, "boss too easy: " .. c.boss)
	end
	report(1, { "warden", "apprentice" }, "spotted", 1)
	assert(#problems == 0, table.concat(problems, "; "))
end)

local function onBeat(t, step)
	local b = GRID:beatAt(t) / (step or 1)
	return math.abs(b - math.floor(b + 0.5)) < 1e-6
end

test("rhythm: enemy blows and feints fall on beats, never early", function()
	for id, a in pairs(Data.attacks) do
		local blows = Rhythm.blows(GRID, id, 3, a.hits[1])
		assert(onBeat(blows[1]) and blows[1] >= 3 + a.hits[1] - 1e-6, id)
		for i = 2, #blows do
			assert(onBeat(blows[i]) and blows[i] - blows[i - 1] >= 0.79, id)
		end
		for _, f in ipairs(a.feints or {}) do
			local t = Rhythm.feint(GRID, 3, f, blows[1])
			assert(onBeat(t, 0.5) and t < blows[1] - 0.39, id)
		end
	end
end)

test("rhythm: damage is the share of notes hit, times what the hype level is worth", function()
	-- offsets of the presses from their notes; nil: not pressed
	local function play(skill, offsets, keys, level)
		local b = new({ chapter = 3, enemies = { "warden" }, rhythm = { grid = GRID, latency = 0.03 } })
		b.idle = true
		untilEvent(b, ofType("command"))
		b.enemies[1].hp, b.player.ap = 2000, 6
		local ap = b.player.ap
		b.hype.level = level or 1
		assert(b:choose(skill))
		local list, seen = untilEvent(b, ofType("notes"))
		for i, note in ipairs(list.notes) do
			assert(onBeat(note.time, 0.5))
			if offsets[i] then
				-- the press is heard 30 ms late: that is the latency
				to(b, note.time + offsets[i] + 0.03, seen)
				b:press(keys and keys[i] or note.key)
			end
		end
		untilEvent(b, ofType("tell"), seen)
		local damage = 0
		for _, e in ipairs(seen) do
			if e.type == "damage" and e.target ~= "player" then
				damage = damage + e.amount
			end
		end
		return damage, seen, b, ap
	end
	local base = Data.skills.strike.damage
	local function near(a, x)
		assert(math.abs(a - x) <= 1, a .. " is not " .. x)
	end
	-- a strike is four keys and the parry; five perfects stay on the third level
	local good = { 0.08, 0.08, 0.08, 0.08, 0.08 }
	near(play("strike", { 0, 0.02, 0, 0, 0.02 }), base * 1.4)
	near(play("strike", good), base)
	near(play("strike", { 0, 0.08, 0.08, 0.08, 0.08 }), base * 1.2)
	-- a key let pass drops the meter to the bottom before the blow lands
	near(play("strike", { 0 }), base / 5)
	near(play("strike", { nil, 0.08 }), base / 5)
	near(play("umbral_fang", { 0, 0.08, 0.08 }), Data.skills.umbral_fang.damage * 1.25 * 3 / 7)
	-- two blows add up to the same formula over the whole move
	near(play("blood_thorn", { 0, 0, 0.08, 0, 0.08, 0.08, 0.08, 0.08 }), Data.skills.blood_thorn.damage * 2 * 1.4)
	-- the meter is kept from one move to the next; the top level is worth more than a step
	near(play("strike", good, nil, 7), base * 2.2)
	near(play("strike", good, nil, 8), base * 2.95)
	-- every key missed: no blow, no effect, and the turn and its cost are gone, with nothing earned
	for _, skill in ipairs({ "strike", "umbral_fang", "veil" }) do
		local damage, seen, b, ap = play(skill, {})
		assert(damage == 0 and count(seen, "fail") == 1 and count(seen, "heal") == 0 and count(seen, "break") == 0)
		assert(b.player.ap == ap - Data.skills[skill].cost, skill .. " " .. b.player.ap)
		assert(count(seen, "attack") == 1 and not b.player.veiled and b.enemies[1].brk == 0)
	end
	local wrong = play("strike", { 0, 0, 0, 0, 0 }, { "up", "up", "up", "up", "up" })
	assert(wrong == 0)
end)

test("rhythm: a move is a wind-up of keys and a parry on each beat its blows land", function()
	for id, s in pairs(Data.skills) do
		local move = Rhythm.SHEET.moves[id]
		assert(#move.connect == s.hits, id)
		local notes = Rhythm.notes(GRID, id, 3, 1.1, 4)
		assert(#notes == #move.notes + s.hits and notes[1].time >= 4.1 - 1e-6, id)
		for i, note in ipairs(notes) do
			assert(onBeat(note.time), id)
			assert((note.key == "parry") == (i > #move.notes), id)
			assert(i == 1 or note.time - notes[i - 1].time >= (i > #notes - s.hits + 1 and 0.8 or 0.4) - 1e-6, id)
		end
	end
	for id, a in pairs(Data.attacks) do
		local notes = Rhythm.attack(GRID, id, 3, a.hits[1])
		assert(#notes == #a.hits, id)
		for i, note in ipairs(notes) do
			assert(note.key == "parry" and note.gesture == i and onBeat(note.time), id)
			assert(i == 1 or note.time - notes[i - 1].time >= 0.79, id)
		end
	end
end)

test("rhythm: a fight asks for only as many keys as its chapter allows", function()
	for chapter, c in ipairs(Data.chapters) do
		local limits = Rhythm.SHEET.limits[chapter]
		for _, fight in ipairs({ { c.enemies, limits.regular }, { { c.boss }, limits.boss } }) do
			local b = Rules.new(Data, { chapter = chapter, enemies = fight[1], rhythm = { grid = GRID, latency = 0 } })
			assert(b.keyLimit == fight[2], chapter)
			local used, n = {}, 0
			for _, skill in ipairs(c.skills) do
				for _, note in ipairs(Rhythm.notes(GRID, skill, 3, 1.1, b.keyLimit)) do
					if note.key ~= "parry" and not used[note.key] then
						used[note.key], n = true, n + 1
					end
				end
			end
			assert(n <= fight[2] and n >= 2, chapter .. ": " .. n)
		end
	end
end)

test("rhythm: a key is not a parry, nor a parry a key", function()
	local notes = { { time = 1.0, key = "left" }, { time = 1.4, key = "parry" } }
	assert(Rhythm.press(notes, "parry", 1.0) == notes[1] and notes[1].grade == "miss")
	assert(Rhythm.press(notes, "left", 1.4) == notes[2] and notes[2].grade == "miss")
end)

test("rhythm: parry on the beat, with latency", function()
	local b = new({ chapter = 1, enemies = { "warden" }, opening = "spotted",
		rhythm = { grid = GRID, latency = 0.05 } })
	local e = untilEvent(b, ofType("notes"))
	local note = e.notes[1]
	assert(onBeat(note.time, 0.5))
	while b.clock + 1 / 60 < note.time + 0.05 do
		b:update(1 / 60)
	end
	assert(b:press("parry", note.time + 0.05 - b.clock) == "perfect")
	untilEvent(b, function(e) return e.type == "parry" end)
end)

test("rhythm: on every track, each note is on a drum hit, its key the drum's", function()
	local BeatClock = dofile(folder .. "beatclock.lua")
	local maps = dofile(folder .. "beatmaps.lua")
	local keyOf = { "left", "down", "right" }
	for path, map in pairs(maps) do
		local clock = BeatClock.create(maps)
		clock.map = map
		assert(clock:drummed(), path)
		local grid = {
			beatAt = function(_, t) return clock:beatAt(t) end,
			timeOf = function(_, b) return clock:timeOf(b) end,
			nextHit = function(_, t) return clock:nextHit(t) end,
			drummed = function() return clock:drummed() end,
			track = function() return path end,
		}
		local function drumAt(t)
			local time, drum = clock:nextHit(t - 0.002)
			assert(math.abs(time - t) < 1e-3, path .. ": no drum at " .. t)
			return drum
		end
		for i = 2, #map.hits do
			assert(map.hits[i] - map.hits[i - 1] > 0.329, path)
		end
		-- all round the track and across the loop's end
		for k = 0, 80 do
			local start = k * map.duration / 80
			for id, s in pairs(Data.skills) do
				local notes = Rhythm.notes(grid, id, start, 1.1, 4)
				assert(notes[1].time >= start + 1.1 - 1e-3, path)
				for i, note in ipairs(notes) do
					local drum = drumAt(note.time)
					assert(note.key == "parry" or note.key == keyOf[drum], path .. " " .. id)
					assert(i == 1 or note.time - notes[i - 1].time > 0.329, path .. " " .. id)
					assert(i <= #notes - s.hits + 1 or note.time - notes[i - 1].time >= 0.75, path .. " " .. id)
				end
				-- folded where a fight allows two keys
				for _, note in ipairs(Rhythm.notes(grid, id, start, 1.1, 2)) do
					assert(note.key == "parry" or note.key == "left" or note.key == "down", path)
				end
			end
			for id, a in pairs(Data.attacks) do
				local list = Rhythm.attack(grid, id, start, a.hits[1])
				for i, note in ipairs(list) do
					drumAt(note.time)
					assert(note.time >= start + a.hits[1] - 1e-3, path)
					assert(i == 1 or note.time - list[i - 1].time >= 0.75, path)
				end
			end
		end
	end
end)

test("rhythm: where the drums rest the fight waits for them", function()
	-- a track of a minute whose drums play from 20 s to 30 s only, then one with none
	local hits = {}
	for t = 20, 30, 0.5 do
		hits[#hits + 1] = t
	end
	local Clock = dofile(folder .. "beatclock.lua")
	local beats = {}
	for i = 0, 119 do
		beats[#beats + 1] = i * 0.5
	end
	local function gridOf(map)
		local clock = setmetatable({ map = map }, { __index = Clock })
		return {
			beatAt = function(_, t) return clock:beatAt(t) end,
			timeOf = function(_, b) return clock:timeOf(b) end,
			nextHit = function(_, t) return clock:nextHit(t) end,
			drummed = function() return clock:drummed() end,
		}
	end
	local b = new({ enemies = { "warden" }, opening = "spotted",
		rhythm = { grid = gridOf({ duration = 60, beats = beats, hits = hits }), latency = 0 } })
	local e, seen = untilEvent(b, ofType("notes"))
	assert(e.notes[1].time >= 20 and count(seen, "swing") >= 3)
	for _, event in ipairs(seen) do
		if event.type == "attack" then
			assert(event.time > 17 and event.time < 20, "the enemy moved at " .. event.time)
		end
	end
	-- with no drums at all the notes are on the beat, or the fight would never go on
	local plain = gridOf({ duration = 60, beats = beats, hits = {} })
	local notes = Rhythm.notes(plain, "strike", 0, 1.1, 4)
	assert(notes[1].time == 1.5 and notes[1].key == "left" and notes[2].key == "down")
end)

test("rhythm: the sections a regular fight loops hold the drums from start to end", function()
	local BeatClock = dofile(folder .. "beatclock.lua")
	local maps = dofile(folder .. "beatmaps.lua")
	local map = maps["game/assets/music/battle.wav"]
	assert(#map.sections >= 4 and #map.sections <= 5)
	assert(not maps["game/assets/music/boss.wav"].sections and not maps["game/assets/music/boss_final.wav"].sections)
	local before = 0
	for _, s in ipairs(map.sections) do
		assert(s[1] >= before and s[2] - s[1] >= 29.9 and s[2] - s[1] <= 60.1)
		before = s[2]
		local part = BeatClock.section(map, s[1], s[2])
		assert(part.hits[1] < 0.08 and math.abs(part.beats[1] - 0.02) < 0.001)
		assert(#part.beats % 4 == 0)
		for i, hit in ipairs(part.hits) do
			local after = part.hits[i + 1] or part.hits[1] + part.duration
			assert(after - hit > 0.329 and after - hit <= 2.0)
		end
		-- notes go on across the loop's end, each on a hit of the track inside the section
		local clock = setmetatable({ map = part }, { __index = BeatClock })
		local grid = {
			beatAt = function(_, t) return clock:beatAt(t) end,
			timeOf = function(_, b) return clock:timeOf(b) end,
			nextHit = function(_, t) return clock:nextHit(t) end,
			drummed = function() return clock:drummed() end,
		}
		for k = 0, 40 do
			local start = part.duration * (0.7 + k / 40)
			for _, note in ipairs(Rhythm.notes(grid, "eclipse", start, 1.1, 4)) do
				local at = s[1] + note.time % part.duration
				local hit = setmetatable({ map = map }, { __index = BeatClock }):nextHit(at - 0.002)
				assert(math.abs(hit - at) < 0.002, at)
			end
		end
	end
end)

test("a fight's section is picked at random, never the one before", function()
	local Sfx = dofile(folder .. "sfx.lua")
	local rng = random(5)
	local function roll(n)
		return 1 + math.floor(rng() * n)
	end
	local last, seen = nil, {}
	for _ = 1, 200 do
		local pick = Sfx.pick(4, last, roll)
		assert(pick >= 1 and pick <= 4 and pick ~= last, pick)
		last, seen[pick] = pick, true
	end
	assert(seen[1] and seen[2] and seen[3] and seen[4])
	assert(Sfx.pick(1, 1, roll) == 1)
end)

test("free swings while the drums rest: light, not to be parried, spaced, over before the notes, never the last point", function()
	local Clock = dofile(folder .. "beatclock.lua")
	local hits, beats = {}, {}
	for t = 20, 40, 0.5 do
		hits[#hits + 1] = t
	end
	for i = 0, 119 do
		beats[#beats + 1] = i * 0.5
	end
	local r = Data.tuning.rest
	for id, a in pairs(Data.attacks) do
		assert(r.damage < a.damage / 2, id)
	end
	-- click: seconds from each contact, nil for none
	local function run(click, hp)
		local clock = setmetatable({ map = { duration = 60, beats = beats, hits = hits } }, { __index = Clock })
		local grid = {
			beatAt = function(_, t) return clock:beatAt(t) end,
			timeOf = function(_, b) return clock:timeOf(b) end,
			nextHit = function(_, t) return clock:nextHit(t) end,
			drummed = function() return true end,
		}
		local b = new({ enemies = { "warden" }, rhythm = { grid = grid, latency = 0 } })
		untilEvent(b, ofType("command"))
		b.player.hp = hp or b.player.hp
		local before, level = b.player.hp, b.hype.level
		assert(b:choose("strike"))
		local seen, contacts, list = {}, {}, nil
		for _ = 1, 40 * 120 do
			for _, e in ipairs(b:update(DT)) do
				seen[#seen + 1] = e
				if e.type == "swing" then
					contacts[#contacts + 1] = e.contactAt
				elseif e.type == "notes" then
					list = e.notes
				end
			end
			local contact = contacts[#contacts]
			if click and contact and b.swing and b.clock >= contact + click then
				b:press("parry")
			end
			if list then
				break
			end
		end
		return b, seen, contacts, list, before, level
	end
	local b, seen, contacts, notes, before, level = run(nil)
	assert(#contacts >= 3 and b.player.hp == before - r.damage * #contacts and b.hype.level == level)
	assert(count(seen, "note") == 0)
	for i = 2, #contacts do
		assert(contacts[i] - contacts[i - 1] >= r.gap - 1e-6)
	end
	assert(notes[1].time - contacts[#contacts] >= r.clear)
	-- a parry is for the blows on the drums: clicking, on the contact or anywhere near, changes nothing
	for _, off in ipairs({ -0.4, -0.05, 0 }) do
		local c, clicked, swings = run(off)
		assert(c.player.hp == before - r.damage * #swings and #swings == #contacts and count(clicked, "note") == 0, off)
	end
	b = run(nil, 8)
	assert(b.player.hp == 1 and b.phase == "player")
end)

test("an enemy parries by level, less a faultless move", function()
	local b = new({ enemies = { "warden" } })
	local e = b.enemies[1]
	local function chance(above, perfect)
		e.level = b.player.level + above
		return b:parryChance(e, perfect)
	end
	assert(chance(-2) == 0.15 and chance(0) == 0.5 and chance(1) == 0.6 and chance(9) == 0.7)
	assert(math.abs(chance(0, true) - 1 / 3) < 1e-9)
	for chapter, c in ipairs(Data.chapters) do
		assert(c.enemyLevels[c.boss] > c.level, chapter)
		for _, id in ipairs(c.enemies) do
			assert(c.enemyLevels[id] <= c.level, chapter .. " " .. id)
		end
	end
end)

test("a move parried whole does a chip and is countered, harder than it was", function()
	local tried = 0
	for id, skill in pairs(Data.skills) do
		if skill.damage and not skill.finisher and id ~= "ambush" then
			local b = new({ chapter = 4, enemies = { "warden" }, parries = true, rng = function() return 0 end })
			local seen = {}
			untilEvent(b, ofType("command"), seen)
			b.skills, b.player.ap, b.player.hp = { id }, 6, 1000
			local hp = b.enemies[1].hp
			assert(b:choose(id))
			local move = b.action.notes
			seen = {}
			local counter = untilEvent(b, function(e) return e.type == "attack" end, seen)
			assert(count(seen, "parried") == skill.hits and count(seen, "break") == 0 and count(seen, "stun") == 0)
			assert(hp - b.enemies[1].hp <= skill.damage * 2 * skill.hits and b.enemies[1].brk == 0, id)
			assert(counter.hits >= skill.hits + 1, id)
			local notes = b.attack.notes
			local function mean(list)
				return (list[#list].time - list[1].time) / (#list - 1)
			end
			assert(mean(notes) < mean(move), id .. " " .. mean(notes) .. " " .. mean(move))
			local total = 0
			for _, note in ipairs(notes) do
				total = total + note.damage
			end
			assert(total > Data.attacks.feint_heavy.damage * b.enemies[1].scale, id)
			seen = {}
			untilEvent(b, ofType("turn"), seen) -- the move ends and the enemy takes its own turn
			assert(count(seen, "damage") == #notes, id)
			tried = tried + 1
		end
	end
	assert(tried >= 4)
end)

test("a counter parried whole is answered, and no parry from the Broken or the unaware", function()
	local b = new({ enemies = { "warden" }, parries = true, rng = function() return 0 end })
	local seen = {}
	untilEvent(b, ofType("command"), seen)
	assert(b:choose("strike"))
	local e = untilEvent(b, ofType("notes"), {})
	e = untilEvent(b, function(x) return x.type == "notes" and x.enemy end, {})
	seen = {}
	defend(b, e.notes, seen, 0)
	assert(count(seen, "parry") == #e.notes and count(seen, "counter") == 1)
	b.enemies[1].broken, b.enemies[1].hp = true, 200
	assert(b:choose("strike"))
	seen = {}
	untilEvent(b, ofType("damage"), seen)
	assert(count(seen, "parried") == 0)
	local c = new({ enemies = { "warden" }, parries = true, opening = "ambush", rng = function() return 0 end })
	seen = {}
	untilEvent(c, ofType("command"), seen)
	assert(count(seen, "parried") == 0)
end)

test("the hype meter takes more perfects for every level, holds on a good and drops on a miss", function()
	local Hype = dofile(folder .. "hype.lua")
	local steps, multipliers = Data.hype.steps, Data.hype.multipliers
	assert(#Hype.ACTS == 8 and #Hype.LEVELS == 8 and Hype.LEVELS[1] == "BOOOOOOOO" and Hype.LEVELS[8] == "METRONOME")
	assert(#steps == 7 and #multipliers == 8)
	local meter, reached = Hype.new(), {}
	for perfect = 1, 40 do
		local level = meter.level
		Hype.grade(meter, "perfect", steps)
		if meter.level ~= level then
			reached[#reached + 1] = perfect
		end
		local at, progress = meter.level, meter.progress
		Hype.grade(meter, "good", steps)
		assert(meter.level == at and meter.progress == progress)
	end
	assert(table.concat(reached, " ") == "1 3 6 10 15 21 28" and meter.level == 8, table.concat(reached, " "))
	Hype.grade(meter, "miss", steps)
	assert(meter.level == 1 and meter.progress == 0)
	Hype.grade(meter, "perfect", steps)
	Hype.grade(meter, "perfect", steps)
	assert(meter.level == 2 and meter.progress == 1)
	Hype.grade(meter, "miss", steps)
	assert(meter.level == 1 and meter.progress == 0)
end)

print(passed .. " tests passed")
