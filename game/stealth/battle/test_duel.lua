-- Headless tests of the instrument duel's rules: texlua game/stealth/battle/test_duel.lua (or lua)
local here = arg and arg[0] and arg[0]:match("^(.*[/\\])") or "game/stealth/battle/"
local Duel = dofile(here .. "duel_rules.lua")
local D = dofile(here .. "duel_data.lua")
local Charts = dofile(here .. "duel_charts.lua")
local Data = dofile(here .. "data.lua")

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

local function skill(id)
	for _, s in ipairs(D.skills) do
		if s.id == id then
			return s
		end
	end
end
local function move(tag, damage)
	return { tag = tag, damage = damage or 30 }
end

-- the demo's numbers
do
	local o = Duel.outcome(D, move("hit", 28), nil, 0.5, 0, 0)
	equal("half echoed, half the damage", o.taken, 14)
	equal("no skill deals nothing", o.dealt, 0)
	o = Duel.outcome(D, move("open", 18), skill("umbral_fang"), 1, 1, 0)
	equal("Fang on open doubles", o.dealt, 140)
	o = Duel.outcome(D, move("guard"), skill("umbral_fang"), 1, 1, 0)
	equal("guarded takes 20%", o.dealt, 14)
	equal("Strike gets through", Duel.outcome(D, move("guard"), skill("strike"), 1, 1, 0).dealt, 30)
	equal("Blood Thorn gets through", Duel.outcome(D, move("guard"), skill("blood_thorn"), 1, 1, 0).dealt, 52)
	equal("Snuff does not", Duel.outcome(D, move("guard"), skill("snuff"), 1, 1, 0).dealt, 6)
	equal("heavy hurts though echoed", Duel.outcome(D, move("heavy"), skill("strike"), 1, 1, 0).taken, 14)
	equal("a whole Veil stops heavy", Duel.outcome(D, move("heavy"), skill("veil"), 0, 1, 0).taken, 0)
	equal("half a Veil, half of it", Duel.outcome(D, move("heavy"), skill("veil"), 0, 0.5, 0).taken, 15)
	equal("charge bursts", Duel.outcome(D, move("charge"), skill("strike"), 1, 1, 0).taken, 22)
	equal("half a Snuff stops it", Duel.outcome(D, move("charge"), skill("snuff"), 1, 0.5, 0).taken, 0)
	equal("less does not", Duel.outcome(D, move("charge"), skill("snuff"), 1, 0.4, 0).taken, 22)
	equal("damage goes by notes hit", Duel.outcome(D, move("hit"), skill("blood_thorn"), 1, 0.5, 0).dealt, 26)
	equal("a run of 8", Duel.outcome(D, move("hit"), skill("strike"), 1, 1, 8).dealt, 38)
	equal("a run tops out at 3 steps", Duel.outcome(D, move("hit"), skill("strike"), 1, 1, 99).dealt, 53)
	equal("Veil heals by notes hit", Duel.outcome(D, move("hit"), skill("veil"), 1, 0.5, 0).heal, 15)
end

-- every move of every enemy has a slice with notes, and every skill's stem has two
for id, foe in pairs(D.enemies) do
	local chart = Charts[foe.track]
	check(id .. " has a chart", chart ~= nil)
	check(id .. " is an enemy of data.lua", Data.enemies[id] ~= nil)
	for _, m in ipairs(foe.moves) do
		local slice = chart.parts[m.on][m.slice]
		check(id .. " " .. m.name .. " has notes", slice and #slice.notes >= 4)
		check(m.name .. " has a known tag", D.tags[m.tag] ~= nil)
		check(m.name .. " is staged as a known attack", not m.anim or Data.attacks[m.anim] ~= nil)
	end
	for _, s in ipairs(D.skills) do
		check(id .. " track has two slices of " .. s.on, #chart.parts[s.on] >= 2)
	end
	for part, slices in pairs(chart.parts) do
		for _, slice in ipairs(slices) do
			for _, bar in ipairs({ 0, 1 }) do
				local n = 0
				for _, note in ipairs(slice.notes) do
					local b = note[1] < slice.len / 2 - 0.01 and 0 or 1
					n = n + (b == bar and 1 or 0)
				end
				check(id .. " " .. part .. " at most 6 a bar", n <= 6)
			end
		end
	end
end

local function new(enemy, opts)
	opts = opts or {}
	local seed = opts.seed or 1
	return Duel.new(Data, { data = D, charts = Charts, enemy = enemy, rng = function()
		seed = (seed * 16807) % 2147483647
		return seed / 2147483647
	end, latency = opts.latency })
end

-- Plays a fight at 60 frames a second. play(battle, note) -> whether to meet it
local function run(battle, seconds, pick, play, log)
	local events, held = {}, {}
	for _ = 1, math.floor(seconds * 60) do
		for _, e in ipairs(battle:update(1 / 60)) do
			events[#events + 1] = e
			if e.type == "command" and pick then
				local id = pick(battle)
				if id then
					battle:choose(id)
				end
			end
		end
		for _, n in ipairs(battle.notes) do
			if n.part ~= "listen" and not n.grade and not n.holding and battle.clock >= n.time - 0.008
				and play(battle, n) then
				battle:press(n.key)
				if n.holding then
					held[n] = true
				end
			end
		end
		for n in pairs(held) do
			if battle.clock >= n.time + n.hold then
				battle:release(n.key)
				held[n] = nil
			end
		end
		if battle:finished() then
			break
		end
	end
	return events
end

local function all()
	return true
end
local function none()
	return false
end
local function find(events, kind)
	local out = {}
	for _, e in ipairs(events) do
		if e.type == kind then
			out[#out + 1] = e
		end
	end
	return out
end

-- a turn's slices: choose, listen, echo, attack, attack, one after the other
do
	local b = new("warden")
	local events = run(b, 40, nil, none)
	local slices = find(events, "slice")
	local order = { "choose", "listen", "echo", "attack", "attack" }
	for i = 1, 10 do
		equal("step " .. i, slices[i].kind, order[(i - 1) % 5 + 1])
		if i > 1 then
			check("slices abut", math.abs(slices[i].at - slices[i - 1].at - slices[i - 1].len) < 1e-9)
			check("told ahead", slices[i].time <= slices[i].at - D.tuning.ahead + 0.02)
		end
	end
	equal("the echo is the listen's slice again", slices[3].from, slices[2].from)
	for i = 1, 5 do
		equal("one balance: featured, step " .. i, slices[i].gains[1], 0.8)
		equal("one balance: the rest, step " .. i, slices[i].gains[2], 0.6)
	end
end

-- a perfect player wins, is never hurt by plain or guarded moves, and gains the extra AP
for _, enemy in ipairs({ "warden", "balthazar" }) do
	local b = new(enemy)
	local events = run(b, 600, function(battle)
		local m = battle.upcoming
		local want = m.tag == "charge" and "snuff" or m.tag == "heavy" and "veil" or m.tag == "open" and "umbral_fang"
			or "blood_thorn"
		if not battle:choose(want) then
			return "strike"
		end
		return want
	end, all)
	equal(enemy .. " is beaten by a perfect player", b.phase, "won")
	equal(enemy .. ": every note met", #find(events, "note") > 0, true)
	for _, n in ipairs(find(events, "note")) do
		if n.grade ~= "good" then
			check(enemy .. " a note was missed", false)
			break
		end
	end
	equal(enemy .. " victory is told once", #find(events, "victory"), 1)
end

-- someone who presses nothing falls, and hurts nobody
do
	local b = new("warden")
	local events = run(b, 900, function() return "strike" end, none)
	equal("doing nothing loses", b.phase, "lost")
	equal("and leaves the enemy whole", b.enemies[1].hp, b.enemies[1].maxHp)
	check("the failed move is told", #find(events, "fail") > 0)
end

-- AP: the cost is paid at choosing, given back on a change, and each turn gives one (two for a perfect echo)
do
	local b = new("warden")
	while b.phase ~= "command" do
		b:update(1 / 60)
	end
	equal("starts with 3 AP", b.player.ap, 3)
	b:choose("umbral_fang")
	equal("Fang costs 3", b.player.ap, 0)
	check("may change to Snuff", b:choose("snuff"))
	equal("and gets 1 back", b.player.ap, 1)
	run(b, 18, nil, all)
	equal("a turn and a perfect echo give 2", b.player.ap, 3)
	b = new("warden")
	while b.phase ~= "command" do
		b:update(1 / 60)
	end
	b.phase = "enemy"
	check("no choosing outside the choose step", not b:choose("strike"))
end

-- the window, and latency
do
	for _, case in ipairs({ { 0.11, "good" }, { 0.13, nil }, { -0.11, "good" }, { -0.13, nil } }) do
		local b = new("warden", { latency = 0.05 })
		b.phase, b.step, b.counts = "enemy", { kind = "echo" }, { echo = { 0, 0 }, attack = { 0, 0 } }
		b.notes = { { time = 10, key = "beat", hold = 0, part = "echo" } }
		b.clock = 10 + 0.05 + case[1]
		equal("press " .. case[1] .. " off", b:press("beat"), case[2])
	end
	local b = new("warden")
	b.phase, b.step, b.counts, b.streak = "enemy", { kind = "echo" }, { echo = { 0, 0 }, attack = { 0, 0 } }, 5
	b.notes = { { time = 10, key = "beat", hold = 1, part = "echo" } }
	b.clock = 10
	equal("a held note is taken", b:press("beat"), "hold")
	b.clock = 10.5
	equal("let go too soon it is missed", b:release("beat"), "miss")
	equal("and the run breaks", b.streak, 0)
end

-- a phrase the player plays ends on a click: one on the echo, one on the attack's second slice, on the last
-- beat, and the blow lands on it
do
	local b = new("warden")
	local seen, clicks, impact = {}, {}, nil
	local events = run(b, 40, function()
		return "strike"
	end, function(battle, note)
		if note.turn == 1 and not seen[note] then
			seen[note] = true
			if note.key == "click" then
				clicks[#clicks + 1] = note
			end
		end
		return true
	end)
	for note in pairs(seen) do
		for _, click in ipairs(clicks) do
			if note ~= click and note.part == click.part and math.abs(note.time - click.time) < D.tuning.closing.clear then
				check("no note stands against the click", false)
			end
		end
	end
	local parts = {}
	for _, click in ipairs(clicks) do
		parts[click.part] = (parts[click.part] or 0) + 1
	end
	equal("one click ends the echo", parts.echo, 1)
	equal("one click ends the attack", parts.attack, 1)
	for _, click in ipairs(clicks) do
		if click.part == "attack" then
			equal("the blow lands on the click", find(events, "action")[1].impactAt, click.time)
		end
	end
end

print(string.format("%d checks, %d failures", checks, failures))
os.exit(failures == 0 and 0 or 1)
