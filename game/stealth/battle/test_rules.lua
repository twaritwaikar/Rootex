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

local function new(opts)
	opts.rng = opts.rng or random(7)
	return Rules.new(Data, opts)
end

-- Steps until pred(event) matches; returns that event and everything seen.
local function untilEvent(b, pred, seen)
	seen = seen or {}
	for _ = 1, 60 * 60 do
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

-- First tell of a spotted battle against a warden-type attacker
local function firstTell(enemy, seed)
	local b = new({ enemies = { enemy or "apprentice" }, opening = "spotted", rng = random(seed or 3) })
	local tell = untilEvent(b, ofType("tell"))
	return b, tell
end

test("dodge window", function()
	local w = Data.tuning.dodge
	for _, case in ipairs({ { -w.early - 0.02, false }, { -w.early + 0.01, true }, { 0, true },
		{ w.late - 0.01, true }, { w.late + 0.02, false } }) do
		local b, tell = firstTell()
		local seen = {}
		to(b, tell.impactAt + case[1], seen)
		local result = b:pressDodge()
		to(b, tell.impactAt + 0.2, seen)
		assert((result == "good") == case[2], "offset " .. case[1] .. " gave " .. tostring(result))
		assert((count(seen, "dodge") == 1) == case[2], "offset " .. case[1])
		assert((b.player.hp == b.player.maxHp) == case[2], "hp at offset " .. case[1])
	end
end)

test("parry window is tighter than dodge", function()
	local b, tell = firstTell()
	to(b, tell.impactAt - 0.15)
	assert(b:pressParry() == "miss")
	local b2, tell2 = firstTell()
	to(b2, tell2.impactAt - 0.15)
	assert(b2:pressDodge() == "good")
end)

test("mashing does not work", function()
	local b, tell = firstTell()
	local seen = {}
	while b.clock < tell.impactAt + 0.1 do
		b:pressDodge()
		to(b, b.clock + 0.1, seen)
	end
	assert(count(seen, "dodge") == 0 and b.player.hp < b.player.maxHp)
end)

test("parrying every hit counters", function()
	local b, tell = firstTell()
	local seen = {}
	to(b, tell.impactAt - 0.03, seen)
	assert(b:pressParry() == "good")
	local second = untilEvent(b, function(e)
		return e.type == "tell" and e.hit == 2
	end, seen)
	to(b, second.impactAt, seen)
	assert(b:pressParry() == "good")
	untilEvent(b, ofType("command"), seen)
	assert(count(seen, "parry") == 2 and count(seen, "counter") == 1)
	assert(b.enemies[1].hp < b.enemies[1].maxHp and b.player.hp == b.player.maxHp)
end)

test("big dt keeps event order", function()
	local b = new({ enemies = { "caster" }, opening = "spotted" })
	local events = b:update(30)
	local last = 0
	for _, e in ipairs(events) do
		assert(e.time >= last)
		last = e.time
	end
	assert(b.phase == "command" and count(events, "damage") == 3)
end)

test("perfect ring adds 25%", function()
	local function strike(press)
		local b = new({ enemies = { "warden" } })
		untilEvent(b, ofType("command"))
		assert(b:choose("strike"))
		local ring = untilEvent(b, ofType("ring"))
		if press then
			to(b, ring.impactAt - 0.02)
			assert(b:pressAttack() == "good")
			assert(b:pressAttack() == nil)
		end
		return untilEvent(b, ofType("damage"))
	end
	local plain, perfect = strike(false), strike(true)
	assert(perfect.perfect and perfect.splash == "PERFECT")
	assert(perfect.amount == math.floor(plain.amount * 1.25 + 0.5))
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
	local tell = untilEvent(b, ofType("tell"))
	to(b, tell.impactAt - Data.tuning.dodge.early - 0.05)
	assert(b:pressDodge() == "good")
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

local SKILL = {
	poor = { sd = 0.17, react = 0.85, parry = 0, ring = 0.3, ringSd = 0.16, feintRead = 0.1, smart = false },
	average = { sd = 0.085, react = 0.95, parry = 0.15, ring = 0.8, ringSd = 0.09, feintRead = 0.5, smart = true },
	good = { sd = 0.045, react = 1.0, parry = 0.6, ring = 1.0, ringSd = 0.05, feintRead = 0.85, smart = true },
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

local function fight(opts, bot, seed)
	local rng = random(seed * 977 + 13)
	opts.rng = random(seed)
	local b = Rules.new(Data, opts)
	local presses = {}
	local function press(at, fn)
		presses[#presses + 1] = { at = math.max(at, b.clock), fn = fn }
	end
	local stats = { turns = 0, breaks = 0, parries = 0 }
	while b.phase ~= "won" and b.phase ~= "lost" do
		assert(b.clock < 900, "fight does not end")
		for _, e in ipairs(b:update(DT)) do
			if e.type == "tell" and rng() < bot.react then
				local parry = rng() < bot.parry
				press(e.impactAt - 0.03 + gauss(rng, bot.sd), function()
					if parry then
						b:pressParry()
					else
						b:pressDodge()
					end
				end)
			elseif e.type == "feint" and rng() > bot.feintRead then
				press(e.at - 0.05, function()
					b:pressDodge()
				end)
			elseif e.type == "ring" and rng() < bot.ring then
				press(e.impactAt - 0.02 + gauss(rng, bot.ringSd), function()
					b:pressAttack()
				end)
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
	stats.won, stats.seconds, stats.hp = b.phase == "won", b.clock, b.player.hp / b.player.maxHp
	return stats
end

local RUNS = tonumber(arg and arg[1]) or 200

local function report(chapter, enemies, opening, level)
	local rates = {}
	local line = string.format("ch%d %-22s %-7s L%d", chapter, table.concat(enemies, "+"), opening, level)
	for _, name in ipairs({ "poor", "average", "good" }) do
		local wins, turns, seconds, breaks = 0, 0, 0, 0
		for seed = 1, RUNS do
			local s = fight({ chapter = chapter, enemies = enemies, opening = opening, level = level }, SKILL[name], seed)
			wins = wins + (s.won and 1 or 0)
			turns, seconds, breaks = turns + s.turns, seconds + s.seconds, breaks + s.breaks
		end
		rates[name] = wins / RUNS
		line = line .. string.format(" | %s %3.0f%% %4.1ft %3.0fs %.1fbrk", name:sub(1, 4), 100 * wins / RUNS,
			turns / RUNS, seconds / RUNS, breaks / RUNS)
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
				expect(r.poor >= 0.45, enemy .. " is too hard for a poor player")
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

-- Rhythm combat on a made-up grid of 150 BPM, beats at 0.13 + 0.4 n
local Rhythm = dofile(folder .. "rhythm.lua")
local GRID = {
	beatAt = function(_, t) return (t - 0.13) / 0.4 end,
	timeOf = function(_, b) return 0.13 + b * 0.4 end,
}
local function onBeat(t, step)
	local b = GRID:beatAt(t) / (step or 1)
	return math.abs(b - math.floor(b + 0.5)) < 1e-6
end

test("rhythm: enemy blows and feints fall on beats, never early", function()
	for id, a in pairs(Data.attacks) do
		local blows = Rhythm.blows(GRID, 3, a.hits)
		assert(onBeat(blows[1]) and blows[1] >= 3 + a.hits[1] - 1e-6, id)
		for i = 2, #blows do
			assert(onBeat(blows[i], 0.5) and blows[i] - blows[i - 1] >= 0.39, id)
		end
		for _, f in ipairs(a.feints or {}) do
			local t = Rhythm.feint(GRID, 3, f, blows[1])
			assert(onBeat(t, 0.5) and t < blows[1] - 0.39, id)
		end
	end
end)

test("rhythm: notes are graded and scale the blow", function()
	local function strike(offsets, keys)
		local b = new({ chapter = 1, enemies = { "warden" }, rhythm = { grid = GRID, latency = 0.03 } })
		local notes = untilEvent(b, function(e) return e.type == "command" end) and b:choose("strike")
		local list, seen = untilEvent(b, function(e) return e.type == "notes" end)
		notes = list.notes
		assert(onBeat(notes[1].time) and onBeat(notes[2].time))
		local grades, damage = {}, nil
		local index = 1
		for _ = 1, 600 do
			-- the press is heard 30 ms late: that is the latency
			if notes[index] and offsets[index] and b.clock + 1 / 60 >= notes[index].time + offsets[index] + 0.03 then
				grades[index] = b:pressAttack(keys and keys[index] or notes[index].key,
					notes[index].time + offsets[index] + 0.03 - b.clock)
				index = index + 1
			elseif notes[index] and not offsets[index] then
				index = index + 1
			end
			for _, e in ipairs(b:update(1 / 60)) do
				if e.type == "damage" and e.target ~= "player" then
					damage = e
				end
			end
		end
		return grades, damage
	end
	local grades, perfect = strike({ 0, 0.02 })
	assert(grades[1] == "perfect" and grades[2] == "perfect" and perfect.perfect)
	local g2, good = strike({ -0.09, 0.09 })
	assert(g2[1] == "good" and g2[2] == "good" and not good.perfect)
	local g3, wrong = strike({ 0, 0 }, { "up", "up" })
	assert(g3[1] == "miss" and g3[2] == "miss")
	local g4, late = strike({ 0.16, 0.16 })
	assert(g4[1] ~= "perfect" and g4[1] ~= "good" and g4[2] ~= "perfect" and g4[2] ~= "good")
	local _, none = strike({})
	assert(perfect.amount > good.amount and good.amount > wrong.amount)
	assert(wrong.amount == none.amount and late.amount == none.amount)
end)

test("rhythm: parry on the beat, with latency", function()
	local b = new({ chapter = 1, enemies = { "warden" }, opening = "spotted",
		rhythm = { grid = GRID, latency = 0.05 } })
	local tell = untilEvent(b, function(e) return e.type == "tell" end)
	assert(onBeat(tell.impactAt, 0.5))
	while b.clock + 1 / 60 < tell.impactAt + 0.05 do
		b:update(1 / 60)
	end
	assert(b:pressParry(tell.impactAt + 0.05 - b.clock) == "good")
	untilEvent(b, function(e) return e.type == "parry" end)
end)

test("rhythm: with the music's hits, notes and blows fall on them", function()
	local BeatClock = dofile(folder .. "beatclock.lua")
	local maps = dofile(folder .. "beatmaps.lua")
	for path, map in pairs(maps) do
		local clock = BeatClock.create(maps)
		clock.map = map
		local grid = {
			beatAt = function(_, t) return clock:beatAt(t) end,
			timeOf = function(_, b) return clock:timeOf(b) end,
			nextHit = function(_, t) return clock:nextHit(t) end,
		}
		assert(#map.bands == #map.hits, path)
		local isHit = {}
		for i, t in ipairs(map.hits) do
			isHit[math.floor(t * 1000 + 0.5)] = map.bands[i]
		end
		local function onHit(t)
			return isHit[math.floor(t % map.duration * 1000 + 0.5)]
		end
		-- also across the loop's end
		for _, start in ipairs({ 0, 20.3, map.duration - 1.2 }) do
			local notes = Rhythm.notes(grid, "eclipse", start, 1.1)
			assert(notes[1].time >= start + 1.1 - 1e-3 and #notes == #Rhythm.PATTERNS.eclipse, path)
			for i, note in ipairs(notes) do
				assert(onHit(note.time) == note.band and note.key == Rhythm.BAND_KEYS[note.band], path)
				assert(i == 1 or note.time - notes[i - 1].time >= 0.3 - 1e-6, path)
			end
			for _, a in pairs(Data.attacks) do
				local blows = Rhythm.blows(grid, start, a.hits)
				for i, t in ipairs(blows) do
					assert(onHit(t) and (i == 1 or t > blows[i - 1]), path)
				end
			end
		end
	end
end)

print(passed .. " tests passed")
