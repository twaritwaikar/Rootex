-- The rules of the rally combat: the enemy's blows fly to the player on the music; only a perfect press sends
-- one back, the enemy may bat it back again, harder, and perfect parries fill the ether, which the chosen skill is
-- cast with, on the beat. What the
-- player has in the air smashes a slower blow it crosses on its line, and flies on; the smashed blow comes on as
-- a ghost note, which does no harm and may be played for the meter and the skill. No engine calls. The playable
-- demo's rules, with the hype meter (hype.lua) and the smash on top.
--
--   local battle = Rally.new(data, { D = rally_data, chart = rally_charts.battle, enemy = "warden", chapter = 1,
--     plays = "tune", level = 1, xp = 0 })       -- data: data.lua; rank: overrides the enemy's own
--   battle:update(dt) -> events     battle:press(line, ahead) -> "perfect" | "early" | "late" | nil
--   battle:select(i) / :scroll(by)  the skill a cast takes; one is always chosen, the first at the start
--   battle:cast(ahead) -> "perfect" | "good" | "miss" | "short" (not the ether for it) | "full" (a heal at full
--                                health; of neither is anything spent) | nil
--
-- The clock is the song's time: the view sets it by what has been heard. A blow in the air is an entry of
-- battle.balls: { id, line, dir = "in" | "out", start, at (when it arrives), dmg, hurt, rally, heavy, twin,
-- skill (an index), ghost, done }. Events (every one of a hit carries hype, the meter):
--   intro, attack { part, balls }, parried { ball, taken }, mistimed { early, line }, sent { ball } (on its way
--   to the enemy), charged { skill, ether }, cast { skill, index, grade, early, ether }, short { skill, index, ether },
--   fired { skill, index, grade }, warded { blows }, mended { amount }, bounced { ball }
--   (the enemy bats it back), smashed { ball, by, f (where on the line, 0 the player's end, 1 the
--   enemy's) }, ghosted { ball } (a ghost note played), damage (as rules.lua's, with rally, skill, heavy), absorbed { ball, left },
--   defeat, victory, level_up, lost (why)
local here = debug and debug.getinfo(1, "S").source:match("^@(.*[/\\])")
local folder = here or "game/stealth/battle/"
local Hype = dofile(folder .. "hype.lua")

local Rally = {}
Rally.__index = Rally

-- the meter: what a perfect parry builds, what a miss takes, what a level is worth and where it stands
Rally.worth = Hype.worth
local climb, slip, standing = Hype.climb, Hype.slip, Hype.meter

-- What level n takes to leave
function Rally.xpNeeded(data, level)
	return data.tuning.xpBase + (level - 1) * data.tuning.xpStep
end

function Rally.new(data, opts)
	local D = opts.D
	local T = D.tuning
	local id = opts.enemy
	local def = assert(data.enemies[id], "unknown enemy " .. tostring(id))
	local chart = opts.chart
	local chapter = data.chapters[opts.chapter or 1]
	local own = chapter.harder and chapter.harder[id] or def.rank
	local hp = math.floor(def.hp * (def.boss and 1 or chapter.enemyScale or 1) + 0.5)
	local self = setmetatable({
		data = data, D = D, T = T, chart = chart, ownRank = own,
		random = opts.rng or math.random, latency = opts.latency or 0, rank = opts.rank or own,
		plays = opts.plays or "tune", events = {}, balls = {}, selected = 1, clock = 0, phase = "intro", log = "",
		next = 0, last = "", count = { turn = -1, here = 0, n = 0, last = -9 }, following = {}, ids = 0,
		hype = Hype.new(), run = 0, ward = 0, queue = {},
		player = { level = opts.level or 1, xp = opts.xp or 0, hp = T.hp, maxHp = T.hp },
		enemies = { { id = id, def = def, name = def.name, boss = def.boss or false, hp = hp, maxHp = hp } },
	}, Rally)
	self:store(0)
	-- two bar turns: where each starts and ends
	local beats, first = chart.beats, chart.first
	self.starts, self.ends = {}, {}
	for k = 0, #chart.lead - 1 do
		self.starts[k] = beats[first + 8 * k + 1]
		self.ends[k] = beats[first + 8 * (k + 1) + 1]
	end
	self.turns = #chart.lead
	local opening = opts.opening or "normal"
	self:emit("intro", { opening = opening, enemies = { id }, camera = "wide",
		splash = (opening == "ambush" and "AMBUSH") or (opening == "spotted" and "SPOTTED") or nil })
	return self
end

function Rally:emit(kind, fields)
	fields = fields or {}
	fields.type, fields.time = kind, self.clock
	self.events[#self.events + 1] = fields
end

function Rally:finished()
	return self.phase == "won" or self.phase == "lost"
end

function Rally:level()
	return self.D.levels[self.rank] or self.D.levels[1]
end

-- The meter as the events tell it
function Rally:meter()
	return standing(self)
end

-- What the meter's level does to damage taken: a high one is a risk too
function Rally:taken()
	local M, top, level = self.D.meter, #self.data.hype.multipliers, self.hype.level
	if level >= top then
		return M.parryMissTop / M.parryMiss
	end
	return 1 + (M.parryMissHigh / M.parryMiss - 1) * (level - 1) / (top - 2)
end

local function round(x)
	return math.floor(x + 0.5)
end

-- The time n beats after t, so that everything in flight lands on the music
function Rally:later(t, n)
	local beats = self.chart.beats
	local i = 1
	while i + 2 <= #beats and beats[i + 1] <= t do
		i = i + 1
	end
	local p = i + (t - beats[i]) / (beats[i + 1] - beats[i]) + n
	local k = math.max(1, math.min(#beats - 1, math.floor(p)))
	return beats[k] + (p - k) * (beats[k + 1] - beats[k])
end

-- The turn a time belongs to, counted from 0
function Rally:turnAt(t)
	local k = 0
	while k < self.turns - 1 and t >= self.ends[k] do
		k = k + 1
	end
	return k
end

-- The notes of a part ("tune", "drums" or an instrument) which fall in turn k
function Rally:partOf(name, k)
	local from, to, out = self.starts[k] - 0.05, self.ends[k] - 0.05, {}
	for _, n in ipairs(self.chart.parts[name] or {}) do
		if n[1] >= from and n[1] < to then
			out[#out + 1] = n
		end
	end
	return out
end

-- From everything playing while the enemy attacks: the busiest when the screen is clear, a quieter one the more
-- is already flying, and not the same one twice running
function Rally:choose(k, flying, last)
	local live, count = {}, {}
	for i, name in ipairs(self.D.instruments) do
		local n = #self:partOf(name, k)
		if n >= 2 then
			count[name] = n * 100 - i
			live[#live + 1] = name
		end
	end
	table.sort(live, function(a, b)
		return count[a] > count[b]
	end)
	if #live > 1 then
		for i, name in ipairs(live) do
			if name == last then
				table.remove(live, i)
				break
			end
		end
	end
	if #live == 0 then
		return "tune"
	end
	if flying <= 2 then
		return live[1]
	elseif flying == 3 then
		return live[(#live - 1) // 2 + 1]
	end
	return live[#live]
end

function Rally:push(ball)
	self.ids = self.ids + 1
	ball.id, ball.done = self.ids, false
	self.balls[#self.balls + 1] = ball
	return ball
end

-- Thins a list of notes to what this level asks, as blows
function Rally:blows(list, turnOf)
	local level, T, c, out = self:level(), self.T, self.count, {}
	local function add(t, line, heavy, turn)
		local amount = heavy and T.heavy or T.blow
		local ball = self:push({ line = line, dir = "in", start = t - T.flight, at = t, dmg = amount, hurt = amount,
			heavy = heavy, rally = 0, turn = turn })
		out[#out + 1] = ball
		return ball
	end
	for _, n in ipairs(list) do
		local turn = self:turnAt(n[1])
		if turn ~= c.turn then
			c.turn, c.here = turn, 0
		end
		if n[1] - c.last >= level.gap and c.here < T.most then
			c.last, c.here, c.n = n[1], c.here + 1, c.n + 1
			-- the chart's four pitch lines fold onto the level's one or two
			local rows, v = level.rows, n[2]
			v = (#rows == 1 or v < 2) and rows[1] or rows[2]
			local heavy = level.heavy > 0 and c.n % level.heavy == 0
			local first = add(n[1], v, heavy, turn)
			if level.twin > 0 and c.n % level.twin == 0 and not heavy then
				local second = add(n[1], v == rows[1] and rows[2] or rows[1], false, turn)
				first.twin, second.twin = second.id, first.id
			end
		end
	end
	return out
end

-- The enemy's attack of turn k
function Rally:plan(k, t)
	local flying = 0
	for _, b in ipairs(self.balls) do
		if not b.done and not b.ghost and t >= b.start then
			flying = flying + 1
		end
	end
	local part = self.plays
	if part == "own" then
		part = self:choose(k, flying, self.last)
		self.last = part
	end
	local shown = part == "tune" and self.chart.lead[k + 1] or part
	self.following[k] = shown
	local notes = self:partOf(part, k)
	-- the chart's tune was written for every other turn (tools/gen_rally_charts.py, from when the enemy rested the
	-- turns between): in the others the leading instrument's own notes are the tune
	if part == "tune" and #notes == 0 then
		notes = self:partOf(shown, k)
	end
	local balls = self:blows(notes)
	self:emit("attack", { part = shown, balls = balls, turn = k })
end

-- When an attack's first blow would leave
function Rally:due(k)
	return self.starts[k] - 0.05 - self.T.flight
end

-- The chosen skill
function Rally:skill()
	return self.selected
end

function Rally:select(i)
	if self.D.skills[i] then
		self.selected = i
	end
end

-- `by` places down the list, round from either end
function Rally:scroll(by)
	self.selected = (self.selected - 1 + by) % #self.D.skills + 1
end

-- Whether the enemy will bat a ball on its way to it: less likely the longer the rally runs. A skill thrown back
-- and parried again has no chance of its own left and always lands (as the demo plays)
function Rally:decide(ball)
	local level, chance = self:level(), nil
	if ball.skill then
		chance = ball.chance and ball.chance * level.answers / 0.65
	else
		chance = level.answers
	end
	ball.bats = chance ~= nil and self.random() < chance - self.T.tire * ball.rally
end

-- Puts n in the ether meter, as much as it holds
function Rally:store(n)
	self.ether = math.max(0, math.min(self.T.ether, n))
end

-- How far t is from the nearest beat (after it: positive), and that beat
function Rally:offBeat(t)
	local beats = self.chart.beats
	local i = 1
	while i < #beats and beats[i + 1] <= t do
		i = i + 1
	end
	local beat = beats[i]
	if beats[i + 1] and beats[i + 1] - t < t - beat then
		beat = beats[i + 1]
	end
	return t - beat, beat
end

-- Whether a cast of skill i would do nothing at all: healing alone, at full health
function Rally:idle(i)
	local skill = self.D.skills[i]
	return skill.heal ~= nil and skill.attack == nil and self.player.hp >= self.player.maxHp
end

-- The cast key, `ahead` seconds after the clock: the chosen skill, as well as the beat was kept
function Rally:cast(ahead)
	if self:finished() then
		return nil
	end
	local T = self.T
	local t = self.clock + (ahead or 0) - self.latency
	self:clash(t)
	local i = self:skill()
	local skill = self.D.skills[i]
	-- one which only heals has nothing to do at full health
	if self:idle(i) then
		self.log = "Your health is full."
		self:emit("short", { skill = skill, index = i, ether = self.ether, full = true })
		return "full"
	end
	if self.ether < skill.cost then
		self.log = "Not enough ether for " .. skill.name .. "."
		self:emit("short", { skill = skill, index = i, ether = self.ether })
		return "short"
	end
	local off, beat = self:offBeat(t)
	local grade = (math.abs(off) <= T.castPerfect and "perfect") or (math.abs(off) <= T.castGood and "good") or "miss"
	self:store(self.ether - skill.cost)
	self:emit("cast", { skill = skill, index = i, grade = grade, early = off < 0, ether = self.ether })
	if grade == "miss" then
		self.log = skill.name .. " fizzles: off the beat."
	else
		self:fire(i, t, grade, beat)
	end
	return grade
end

-- A skill cast at t, on `beat`
function Rally:fire(i, t, grade, beat)
	local skill = self.D.skills[i]
	local share = grade == "good" and self.T.good or 1
	local function part(n)
		return n and round(n * share)
	end
	self:emit("fired", { skill = skill, index = i, grade = grade or "perfect" })
	if skill.blows then
		local blows = part(skill.blows)
		self.ward = math.max(self.ward, blows)
		self.log = "WARD up for " .. self.ward .. " blows."
		self:emit("warded", { blows = self.ward })
		return
	end
	if skill.heal then
		local p = self.player
		local amount = math.min(part(skill.heal), p.maxHp - p.hp)
		p.hp = p.hp + amount
		self.log = skill.attack and ("DRAIN flies, +" .. amount .. " health.") or ("MEND +" .. amount .. ".")
		self:emit("mended", { amount = amount, skill = skill, index = i })
	end
	if skill.attack then
		local rows = self:level().rows
		local ball = self:push({ line = rows[math.floor(self.random() * #rows) % #rows + 1], dir = "out", start = t,
			at = self:later(beat or t, self.T.back), dmg = part(skill.attack), hurt = part(skill.attack),
			chance = skill.reflect,
			rally = 0, skill = i })
		self:decide(ball)
		if not skill.heal then
			self.log = skill.name:upper() .. " flies at " .. self.enemies[1].name .. "."
		end
		self:emit("sent", { ball = ball })
	end
end

-- A perfectly parried blow goes back, and fills the ether
function Rally:sendBack(b, t)
	local T, level = self.T, self:level()
	b.done = true
	climb(self)
	self:emit("parried", { ball = b, hype = self:meter() })
	local back = self:push({ line = b.line, dir = "out", start = b.at,
		at = self:later(b.at, math.max(T.fastest, T.back - level.quick * b.rally)), dmg = b.dmg, hurt = b.hurt,
		rally = b.rally + 1, heavy = b.heavy, skill = b.skill })
	self:decide(back)
	self:emit("sent", { ball = back })
	self:charge()
end

-- A ghost note met on the beat: nothing flies back, but it counts as a parry would
function Rally:playGhost(b, t)
	b.done = true
	climb(self)
	self:emit("ghosted", { ball = b, hype = self:meter() })
	self:charge()
end

-- One parry into the ether
function Rally:charge()
	self:store(self.ether + 1)
	self:emit("charged", { skill = self:skill(), ether = self.ether })
end

-- When what the player has in the air (`out`) crosses a blow coming the other way (`blow`) on the same line, if
-- it is the faster of the two: nil if it is not, or they do not meet before the blow is due at the player
function Rally.crossing(out, blow)
	local mine, theirs = out.at - out.start, blow.at - blow.start
	if mine >= theirs - 0.01 then
		return nil
	end
	-- each has come as far from its own end: (t - out.start) / mine = 1 - (t - blow.start) / theirs
	local t = (mine * theirs + out.start * theirs + blow.start * mine) / (mine + theirs)
	if t < out.start or t < blow.start or t >= blow.at - 1e-6 or t >= out.at - 1e-6 then
		return nil
	end
	return t
end

-- Everything which has met by t: the blow is gone, as if it had never been thrown, and the faster one flies on
function Rally:clash(t)
	for _, out in ipairs(self.balls) do
		if out.dir == "out" and not out.done then
			for _, b in ipairs(self.balls) do
				if b.dir == "in" and not b.done and not b.ghost and b.line == out.line then
					local met = Rally.crossing(out, b)
					if met and met <= t then
						b.ghost = true
						local name = out.skill and self.D.skills[out.skill].name or "Your return"
						self.log = name .. " smashes their blow."
						self:emit("smashed", { ball = b, by = out, f = (met - out.start) / (out.at - out.start),
								hype = self:meter() })
					end
				end
			end
		end
	end
end

-- The press of a line's arrow, `ahead` seconds after the clock
function Rally:press(line, ahead)
	if self:finished() then
		return nil
	end
	local T = self.T
	local t = self.clock + (ahead or 0) - self.latency
	self:clash(t)
	-- a real blow comes first, then a ghost: only a real one is ever early or late
	local near, ghost
	for _, b in ipairs(self.balls) do
		if not b.done and b.dir == "in" and b.line == line then
			local off = math.abs(t - b.at)
			if b.ghost then
				if off <= T.perfect and (not ghost or off < math.abs(t - ghost.at)) then
					ghost = b
				end
			elseif off <= T.window and (not near or off < math.abs(t - near.at)) then
				near = b
			end
		end
	end
	if ghost and not (near and math.abs(t - near.at) <= T.perfect) then
		near = ghost
	end
	if not near then
		return nil
	end
	if math.abs(t - near.at) > T.perfect then
		local early = t < near.at
		self.log = early and "Too early to parry." or "Too late to parry."
		self:emit("mistimed", { early = early, line = line, ball = near })
		return early and "early" or "late"
	end
	self.log = near.ghost and "Ghost note played." or "PERFECT: sent back!"
	-- one press takes everything landing on this line at the same moment; a blow sent back also takes any ghost
	-- close enough to it to be heard as one with it
	local together = {}
	for _, b in ipairs(self.balls) do
		if not b.done and b.dir == "in" and b.line == line
			and math.abs(b.at - near.at) <= ((b.ghost and not near.ghost) and T.window or T.together) + 1e-9 then
			together[#together + 1] = b
		end
	end
	for _, b in ipairs(together) do
		if b.ghost then
			self:playGhost(b, t)
		else
			self:sendBack(b, t)
		end
	end
	return "perfect"
end

-- A blow which was not sent back
function Rally:arrive(b)
	local name = self.enemies[1].name
	local after = b.rally > 0 and (" after " .. b.rally .. (b.rally > 1 and " returns" or " return")) or ""
	-- the cost is that of the level the miss was made at
	local amount, level = round((b.hurt + self.T.rally * b.rally) * self:taken()), self.hype.level
	slip(self)
	if self.ward > 0 then
		self.ward = self.ward - 1
		self.log = "Your ward took it" .. after .. "."
		self:emit("absorbed", { ball = b, left = self.ward, hype = self:meter() })
		return
	end
	local p = self.player
	local dealt = math.min(p.hp, amount)
	p.hp = p.hp - dealt
	self:store(math.floor(self.ether * self.T.shaken))
	self.log = "Hit" .. after .. "! -" .. dealt .. ", ether shaken."
	local top = level >= #self.data.hype.multipliers
	self:emit("damage", { who = 1, target = "player", amount = dealt, hp = p.hp, maxHp = p.maxHp, ball = b,
		rally = b.rally, heavy = b.heavy, skill = b.skill, top = top, hype = self:meter(),
		shake = math.min(0.75, 0.25 + 0.08 * b.rally + (b.heavy and 0.2 or 0) + (top and 0.2 or 0)) })
	if p.hp <= 0 then
		self:lose(name .. " takes you")
	end
end

-- Something of the player's reaches the enemy
function Rally:reach(b)
	if b.bats then
		local level, T = self:level(), self.T
		local back = {}
		for k, v in pairs(b) do
			back[k] = v
		end
		back.dir, back.start, back.bats, back.chance = "in", b.at, nil, nil
		back.at = self:later(b.at, math.max(T.fastest, T.back - level.quick * b.rally))
		self:push(back)
		self.log = "It throws it back!"
		self:emit("bounced", { ball = back })
		return
	end
	local foe = self.enemies[1]
	local top = self.hype.level >= #self.data.hype.multipliers
	local amount = math.min(foe.hp, round((b.dmg + self.T.rally * b.rally) * self:worth(self.hype.level)))
	foe.hp = foe.hp - amount
	local name = b.skill and self.D.skills[b.skill].name or "Your return"
	self.log = name .. " hits " .. foe.name .. ": " .. amount .. "." .. (b.rally > 1 and (" Rally of " .. b.rally .. "!") or "")
	self:emit("damage", { who = "player", target = 1, amount = amount, hp = foe.hp, maxHp = foe.maxHp, ball = b,
		rally = b.rally, skill = b.skill, heavy = b.heavy, top = top, hype = self:meter(),
		shake = math.min(0.75, 0.2 + 0.07 * b.rally + (b.skill and 0.15 or 0) + (top and 0.2 or 0)) })
	if foe.hp <= 0 then
		self:emit("defeat", { target = 1 })
		self:win()
	end
end

function Rally:lose(why)
	self.phase = "lost"
	self.log = why
	self.balls = {}
	self:emit("lost", { why = why, camera = "wide" })
end

function Rally:win()
	self.phase = "won"
	self.balls = {}
	local p = self.player
	local xp = self.enemies[1].def.xp
	p.xp = p.xp + xp
	self:emit("victory", { xp = xp, level = p.level, camera = "low_angle" })
	local T = self.data.tuning
	while p.level < T.maxLevel and p.xp >= Rally.xpNeeded(self.data, p.level) do
		p.xp = p.xp - Rally.xpNeeded(self.data, p.level)
		p.level = p.level + 1
		self:emit("level_up", { level = p.level, maxHp = p.maxHp })
	end
end

-- Plans the attacks which are due at t. Turns whose blows would already be too late are passed over
function Rally:feed(t)
	if not self.fed then
		self.fed = true
		while self.next < self.turns and self:due(self.next) < t do
			self.next = self.next + 2
		end
	end
	while self.next < self.turns and t >= self:due(self.next) do
		self:plan(self.next, t)
		self.next = self.next + 2
	end
end

function Rally:update(dt)
	self.clock = self.clock + (dt or 0)
	if not self:finished() and dt and dt > 0 then
		if self.phase == "intro" then
			self.phase = "player"
		end
		local T = self.T
		local t = self.clock - self.latency
		self:feed(t)
		self:clash(t)
		local list = {}
		for i, b in ipairs(self.balls) do
			list[i] = b
		end
		for _, b in ipairs(list) do
			if self:finished() then
				break
			end
			if not b.done then
				-- (a ghost is kept longer: a blow sent back after it may still take it)
				if b.dir == "in" and t > b.at + T.perfect + (b.ghost and T.window or 0) then
					b.done = true
					if not b.ghost then
						self:arrive(b)
					end
				elseif b.dir == "out" and t >= b.at then
					b.done = true
					self:reach(b)
				end
			end
		end
		local attacking = false
		for i = #self.balls, 1, -1 do
			local b = self.balls[i]
			if b.done then
				table.remove(self.balls, i)
			elseif b.dir == "in" and not b.ghost and t >= b.start then
				attacking = true
			end
		end
		if not self:finished() then
			self.phase = attacking and "enemy" or "player"
			-- the song is over and both stand: the one with the greater share left has it
			if t >= self.chart.duration - 0.5 then
				local mine, theirs = self.player, self.enemies[1]
				if mine.hp * theirs.maxHp > theirs.hp * mine.maxHp then
					self:emit("defeat", { target = 1 })
					self:win()
				else
					self:lose("The song ran out")
				end
			end
		end
	end
	local out = self.events
	self.events = {}
	return out
end

return Rally
