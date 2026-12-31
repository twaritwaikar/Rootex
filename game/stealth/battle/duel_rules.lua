-- The rules of the instrument duel: a turn is five two-bar slices of the track (choose, listen, echo,
-- attack, attack). Echoing the enemy's phrase is the defence; the two attack slices are the skill
-- chosen. Pure Lua like rules.lua, and it answers to the same calls, so that view.lua can stage either.
--
--   local battle = Duel.new(Data, { data = duel_data, charts = duel_charts, enemy = "warden",
--                                   level = 1, xp = 0, latency = 0, rng = math.random })
--   battle:update(dt) -> events     the clock is the music's: seconds of its stream
--   battle:choose(id) -> true | false, reason      while phase is "command"; may be changed
--   battle:press(key, ahead) -> "good" | "miss" | "hold" | nil   key: "beat", "off" (the beat) or "click"
--                                                                (ends a phrase)
--   battle:release(key, ahead) -> "good" | "miss" | nil              a held note
--   battle:options(), battle.phase ("intro"|"command"|"enemy"|"player"|"won"|"lost"), battle.player,
--   battle.enemies[1], battle.pick, battle.move, battle.step { kind, at, len }, battle.streak, battle.log,
--   battle.notes { {time, key, hold, part = "listen"|"echo"|"attack", grade, holding} }
--
-- Events, besides rules.lua's intro, turn, command, action, damage, heal, fail, stun, defeat, victory,
-- level_up and lost:
--   slice        kind, at, len, from, part, gains {featured, rest}    what to play, and when
--   step         kind, len, at                 that slice has begun
--   move         move, name, tag, len          the enemy shows its phrase (the listen step)
--   note         index, grade, key, part       a note was met or let pass
--   strike       move, at                      the enemy's blow, which lands at `at`
--   turn_result  echo, attack, dealt, taken, why {words}, log
local here = debug and debug.getinfo(1, "S").source:match("^@(.*[/\\])")
local Rules = dofile((here or "game/stealth/battle/") .. "rules.lua")

local Duel = {}
Duel.__index = Duel

local function round(x)
	return math.floor(x + 0.5)
end

-- data: data.lua (enemies' names and xp, levels); opts.data: duel_data.lua
function Duel.new(data, opts)
	local D = opts.data
	local T = D.tuning
	local id = opts.enemy
	local foe = assert(D.enemies[id], "no duel against " .. tostring(id))
	local def = assert(data.enemies[id], "unknown enemy " .. id)
	local level = opts.level or 1
	local self = setmetatable({
		data = data, D = D, T = T, chart = assert(opts.charts[foe.track], "no chart of " .. foe.track),
		rng = opts.rng or math.random, latency = opts.latency or 0,
		clock = 0, queue = {}, events = {}, phase = "intro", notes = {}, streak = 0, log = "",
		player = { level = level, xp = opts.xp or 0, hp = T.player.hp, maxHp = T.player.hp,
			ap = T.player.startAp, maxAp = T.player.maxAp },
		enemies = { { id = id, def = def, foe = foe, name = def.name, boss = def.boss or false,
			hp = foe.hp, maxHp = foe.hp, brk = 0, breakMax = 0, broken = false, stunned = false } },
		nextAt = T.lead, stepIndex = 0, turn = 0,
	}, Duel)
	self:emit("intro", { opening = opts.opening or "normal", enemies = { id }, camera = "wide" })
	return self
end

function Duel:emit(kind, fields)
	fields = fields or {}
	fields.type, fields.time = kind, self.clock
	self.events[#self.events + 1] = fields
end

function Duel:at(time, fn)
	local i = #self.queue + 1
	while i > 1 and self.queue[i - 1].at > time do
		i = i - 1
	end
	table.insert(self.queue, i, { at = time, fn = fn })
end

function Duel:finished()
	return self.phase == "won" or self.phase == "lost"
end

function Duel:skill(id)
	for i, s in ipairs(self.D.skills) do
		if s.id == id then
			return s, i
		end
	end
end

-- The slice `index` of the stem `part`
function Duel:slice(part, index)
	local list = self.chart.parts[part]
	return list[(index - 1) % #list + 1]
end

function Duel:chooseMove()
	local moves = self.enemies[1].foe.moves
	local move
	repeat
		move = moves[1 + math.floor(self.rng() * #moves) % #moves]
	until move ~= self.upcoming or #moves < 2
	return move
end

-- Tells the next slice, which starts at self.nextAt, and schedules what happens in it
function Duel:queueStep()
	local T, turn = self.T, self.D.turn
	local at = self.nextAt
	local i = self.stepIndex % #turn + 1
	local kind = turn[i]
	local part, slice, notes, move, skill
	if kind == "choose" then
		self.upcoming = self:chooseMove()
		part = self.chart.bed.part
		slice = self:slice(part, self.chart.bed.index)
	elseif kind == "listen" or kind == "echo" then
		move = self.upcoming
		part = move.on
		slice = self:slice(part, move.slice)
		notes = slice.notes
	else
		-- the pick is made: choosing closed steps ago
		skill = self.pick and self:skill(self.pick)
		part = skill and skill.on or self.D.brace
		-- the attack steps of a turn play the stem's first two slices
		local first = 1
		while turn[first] ~= "attack" do
			first = first + 1
		end
		slice = self:slice(part, i - first + 1)
		notes = skill and slice.notes or nil
	end
	self.nextAt = at + slice.len
	self.stepIndex = self.stepIndex + 1
	self:emit("slice", { kind = kind, at = at, len = slice.len, from = slice.from, part = part,
		gains = T.gains })

	-- a phrase's last slice (the echo, which the listen step shows first; the attack's second) ends on a click
	local final = kind == "attack" and turn[i % #turn + 1] == "choose"
	local close
	if notes and (kind == "listen" or kind == "echo" or final) then
		close = slice.len * T.closing.beat / T.closing.of
	end
	local function add(time, key, hold)
		self.notes[#self.notes + 1] = { time = at + time, key = key, hold = hold, part = kind, slicePart = part,
			turn = self.turn }
	end
	for _, n in ipairs(notes or {}) do
		if not close or n[1] < close - T.closing.clear then
			-- a hold does not outlast its slice, nor run into the click
			local hold = math.min(n[3], slice.len - n[1] - T.hit, close and close - T.closing.clear - n[1] or slice.len)
			add(n[1], n[2] == "S" and "beat" or "off", hold > 0 and hold or 0)
		end
	end
	if close then
		add(close, "click", 0)
	end

	self:at(at, function()
		self:enter(kind, slice, at, i)
	end)
	-- the last attack step: the blow is started so that it lands on the closing click
	if final and skill then
		local last = at + close
		self:at(math.max(at, last - skill.wind), function()
			self:emit("action", { who = "player", action = skill.id, name = skill.name,
				target = skill.heal and "player" or 1, camera = "over_shoulder", impactAt = last,
				impacts = { last }, duration = last - self.clock + 0.5 })
		end)
	end
end

function Duel:enter(kind, slice, at, index)
	if self:finished() then
		return
	end
	if kind == "choose" and self.turn > 0 then
		-- once every note of the turn has been judged
		self:at(at + self.T.hit + self.latency + 0.01, function()
			self:resolve()
			if not self:finished() then
				self:begin(kind, slice, at)
			end
		end)
		return
	end
	self:begin(kind, slice, at)
end

function Duel:begin(kind, slice, at)
	self.step = { kind = kind, at = at, len = slice.len }
	if kind == "choose" then
		self.turn = self.turn + 1
		self.move = self.upcoming
		self.pick = nil
		self.counts = { echo = { 0, 0 }, attack = { 0, 0 } }
		self.phase = "command"
		self:addAp(0)
		self:emit("turn", { who = "player", camera = "over_shoulder" })
		self:emit("command", { camera = "over_shoulder" })
	elseif kind == "listen" then
		self.phase = "enemy"
		self:emit("move", { move = self.move, name = self.move.name, tag = self.move.tag, len = slice.len })
	elseif kind == "echo" then
		self.phase = "enemy"
	else
		self.phase = "player"
	end
	self:emit("step", { kind = kind, len = slice.len, at = at })
end

function Duel:addAp(delta)
	local p = self.player
	p.ap = math.max(0, math.min(p.maxAp, p.ap + delta))
end

function Duel:options()
	local list = {}
	-- what is already chosen can be taken back
	local chosen = self.pick and self:skill(self.pick)
	local have = self.player.ap + (chosen and chosen.cost or 0)
	for _, s in ipairs(self.D.skills) do
		list[#list + 1] = { id = s.id, name = s.name, cost = s.cost, desc = s.desc, enabled = s.cost <= have,
			reason = s.cost > have and "Not enough AP" or nil, chosen = s.id == self.pick,
			target = s.heal and "self" or "enemy" }
	end
	return list
end

function Duel:choose(id)
	if self.phase ~= "command" then
		return false, "not your turn"
	end
	local s = self:skill(id)
	if not s then
		return false, "unknown action"
	end
	local chosen = self.pick and self:skill(self.pick)
	local back = chosen and chosen.cost or 0
	if s.cost > self.player.ap + back then
		return false, "Not enough AP"
	end
	self:addAp(back - s.cost)
	self.pick = id
	return true
end

-- Notes ----------------------------------------------------------------------

-- The hype meter as the run of notes has it: its level, and how far to the next in data.lua's steps
function Duel:hype()
	local h = self.T.hype
	local level = 1 + math.min(h.levels - 1, math.floor(self.streak / h.notes))
	local steps = self.data.hype.steps[level]
	return { level = level, progress = level < h.levels and (self.streak % h.notes) / h.notes * steps or 0 }
end

function Duel:breakRun()
	if self.streak > 0 then
		self.streak = 0
		self:emit("gauge", { hype = self:hype() })
	end
end

function Duel:judge(index, note, grade)
	note.grade, note.holding = grade, nil
	self.streak = grade == "good" and self.streak + 1 or 0
	local count = self.counts and self.counts[note.part]
	if count and grade == "good" then
		count[1] = count[1] + 1
	end
	self:emit("note", { index = index, grade = grade, key = note.key, part = note.part,
		slicePart = note.slicePart, hype = self:hype(),
		perfect = grade == "good" and (note.off or 1) <= self.T.perfect })
end

-- The share of the turn's notes of `part` ("echo" | "attack") met; nil when there were none
function Duel:share(part)
	local total = 0
	for _, n in ipairs(self.notes) do
		if n.part == part and n.turn == self.turn then
			total = total + 1
		end
	end
	return total > 0 and self.counts[part][1] / total or nil
end

function Duel:press(key, ahead)
	if self:finished() then
		return nil
	end
	local now = self.clock + (ahead or 0) - self.latency
	local best, at
	for i, n in ipairs(self.notes) do
		if n.part ~= "listen" and not n.grade and not n.holding and n.key == key and math.abs(n.time - now) < self.T.hit
			and (not best or math.abs(n.time - now) < math.abs(best.time - now)) then
			best, at = n, i
		end
	end
	if not best then
		-- a press at nothing breaks the run, while there are notes to play
		if self.phase == "enemy" and self.step.kind == "echo" or self.phase == "player" then
			self:breakRun()
		end
		return nil
	end
	best.off = math.abs(best.time - now)
	if best.hold > 0 then
		best.holding = true
		return "hold"
	end
	self:judge(at, best, "good")
	return "good"
end

function Duel:release(key, ahead)
	local now = self.clock + (ahead or 0) - self.latency
	for i, n in ipairs(self.notes) do
		if n.holding and n.key == key then
			local grade = now > n.time + n.hold - self.T.holdSlack and "good" or "miss"
			self:judge(i, n, grade)
			return grade
		end
	end
end

function Duel:update(dt)
	if self:finished() then
		self.clock = self.clock + (dt or 0)
		local out = self.events
		self.events = {}
		return out
	end
	local target = self.clock + (dt or 0)
	while not self:finished() do
		-- the next of: something scheduled, and telling the next slice
		local tell = self.nextAt - self.T.ahead
		local item = self.queue[1]
		if item and item.at <= target and item.at <= tell then
			table.remove(self.queue, 1)
			self.clock = math.max(self.clock, item.at)
			item.fn()
		elseif tell <= target then
			self.clock = math.max(self.clock, tell)
			self:queueStep()
		else
			break
		end
	end
	self.clock = target
	-- holds which have lasted, and notes let pass
	local now = self.clock - self.latency
	for i, n in ipairs(self.notes) do
		if not n.grade and n.part ~= "listen" and not self:finished() then
			if n.holding and now >= n.time + n.hold then
				self:judge(i, n, "good")
			elseif not n.holding and now > n.time + self.T.hit then
				self:judge(i, n, "miss")
			end
		end
	end
	local out = self.events
	self.events = {}
	return out
end

-- The turn's end --------------------------------------------------------------

-- What the turn does, from the move, the skill and the shares of notes met
function Duel.outcome(D, move, skill, echo, attack, streak)
	local T = D.tuning
	local hit = skill and attack or 0
	local dealt = skill and skill.damage or 0
	local taken = round(move.damage * (1 - echo))
	local why = {}
	if move.tag == "open" and skill and skill.id == "umbral_fang" then
		dealt = dealt * T.openFactor
		why[#why + 1] = "caught open"
	end
	if move.tag == "guard" and skill and not skill.breaksGuard then
		dealt = round(dealt * T.guardFactor)
		why[#why + 1] = "guarded"
	end
	if move.tag == "heavy" then
		if skill and skill.blocksHeavy then
			taken = round(taken * (1 - hit))
			why[#why + 1] = "veiled"
		else
			taken = taken + T.heavyExtra
			why[#why + 1] = "the weight gets through"
		end
	end
	local snuffed = false
	if move.tag == "charge" then
		if skill and skill.stopsCharge and hit >= T.chargeShare then
			snuffed = true
			why[#why + 1] = "charge snuffed"
		else
			taken = taken + T.chargeExtra
			why[#why + 1] = "the charge bursts"
		end
	end
	local run = 1 + T.streak.bonus * math.min(T.streak.most, math.floor(streak / T.streak.step))
	dealt = round(dealt * hit * run)
	local heal = skill and skill.heal and round(skill.heal * hit) or 0
	return { dealt = dealt, taken = taken, heal = heal, why = why, snuffed = snuffed }
end

function Duel:resolve()
	local p, e = self.player, self.enemies[1]
	local move, skill = self.move, self.pick and self:skill(self.pick)
	local echo, attack = self:share("echo") or 0, self:share("attack") or 0
	local out = Duel.outcome(self.D, move, skill, echo, attack, self.streak)
	self.log = string.format("Echoed %d%%. You dealt %d, took %d%s", round(echo * 100), out.dealt, out.taken,
		#out.why > 0 and " (" .. table.concat(out.why, ", ") .. ")" or "")
	self:emit("turn_result", { echo = echo, attack = attack, dealt = out.dealt, taken = out.taken, why = out.why,
		log = self.log })
	self:addAp(self.T.player.apPerTurn + (echo == 1 and self.T.player.apPerEcho or 0))
	-- the turn's notes are done with
	for i = #self.notes, 1, -1 do
		if self.notes[i].turn == self.turn then
			table.remove(self.notes, i)
		end
	end

	if skill and attack == 0 then
		self:emit("fail", { who = "player", target = skill.heal and "player" or 1 })
	end
	if out.heal > 0 then
		local amount = math.min(p.maxHp - p.hp, out.heal)
		p.hp = p.hp + amount
		self:emit("heal", { target = "player", amount = amount, hp = p.hp, maxHp = p.maxHp })
	end
	if out.dealt > 0 then
		local amount = math.min(e.hp, out.dealt)
		e.hp = e.hp - amount
		self:emit("damage", { who = "player", target = 1, amount = amount, hp = e.hp, maxHp = e.maxHp,
			weak = move.tag == "open" and skill.id == "umbral_fang", perfect = attack == 1, broken = false,
			shake = attack == 1 and 0.5 or 0.25, hitStop = 0.05 })
	end
	if out.snuffed and e.hp > 0 then
		self:emit("stun", { target = 1 })
	end
	if e.hp <= 0 then
		-- the player must be standing to have won
		if p.hp > out.taken then
			self:emit("defeat", { target = 1 })
			return self:win()
		end
	end
	if out.taken > 0 then
		local lands = self.clock + 0.9
		self:emit("strike", { move = move, at = lands })
		self:at(lands, function()
			if self:finished() then
				return
			end
			local amount = math.min(p.hp, out.taken)
			p.hp = p.hp - amount
			self:emit("damage", { who = 1, target = "player", amount = amount, hp = p.hp, maxHp = p.maxHp, hit = 1,
				weak = false, perfect = false, broken = false, shake = amount >= 30 and 0.8 or 0.45, hitStop = 0.05 })
			if p.hp <= 0 then
				self.phase = "lost"
				self.queue = {}
				self:emit("lost", { camera = "wide" })
			end
		end)
	end
end

function Duel:win()
	self.phase = "won"
	self.queue = {}
	local p = self.player
	local xp = self.enemies[1].def.xp
	p.xp = p.xp + xp
	self:emit("victory", { xp = xp, level = p.level, camera = "low_angle" })
	local T = self.data.tuning
	while p.level < T.maxLevel and p.xp >= Rules.xpNeeded(self.data, p.level) do
		p.xp = p.xp - Rules.xpNeeded(self.data, p.level)
		p.level = p.level + 1
		self:emit("level_up", { level = p.level, maxHp = p.maxHp })
	end
end

return Duel
