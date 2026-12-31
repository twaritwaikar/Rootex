-- Turn-based battle rules. Pure Lua: no engine calls, no globals. The presentation layer feeds
-- time and button presses in and animates the events that come out.
--
--   local Rules = dofile(folder .. "rules.lua")
--   local Data = dofile(folder .. "data.lua")
--   local battle = Rules.new(Data, {
--     chapter = 1,                 -- decides the known skills
--     enemies = { "warden" },      -- 1 or more ids from Data.enemies (a boss: { "ysolde" })
--     opening = "ambush",          -- "ambush" | "spotted" | "normal" (default)
--     level = 1, xp = 0,           -- carried between battles; hp optional (default full)
--     rng = math.random,           -- function returning [0, 1)
--     rhythm = { grid, latency },  -- required (rhythm.lua): skills are key patterns on the grid's
--   })                             -- beats and enemy blows fall on them
--
-- Calls
--   battle:update(dt) -> events    advance the clock, return everything since the last call
--   battle:choose(action, target)  -> true | false, reason. Only in phase "command".
--                                  target = enemy index (optional: first living enemy)
--   battle:press(key, ahead)       -> "perfect" | "good" | "miss" | nil (no note near). key is "up"
--                                     "left" "down" "right" or "parry"; ahead, the seconds since the
--                                     last update. Against an enemy only "parry" counts
--   battle:options() -> { {id, name, cost, enabled, reason, target="enemy"|"self"}, ... }
--   battle.phase    "intro"|"command"|"player"|"enemy"|"busy"|"won"|"lost"
--   battle.clock, battle.player {hp, maxHp, ap, maxAp, level, xp, veiled}
--   battle.enemies[i] {id, name, hp, maxHp, brk, breakMax, broken, stunned, phase, boss}
--
-- Timing: the clock only moves in update(). Pause update() for hit-stop and pass a scaled dt for
-- slow motion; windows stretch with it. Presses are judged at the current clock.
--
-- Events: { type, time, ... }. who/target are "player" or an enemy index. camera is a hint:
-- "wide", "over_shoulder", "close_up", "enemy_focus", "low_angle". shake is 0..1, hitStop seconds,
-- slowmo = {scale, seconds}, splash = text to slam on screen.
--   intro        opening, enemies (ids), camera, splash ("AMBUSH" | "SPOTTED" | nil)
--   turn         who, camera                       a turn begins
--   command      camera, oneMore                   waiting for choose()
--   action       who="player", action, name, target, element, camera, duration, impactAt, finisher
--   notes        notes = {{time, key, gesture, sight}} press each key as its time comes. sight: seconds
--                before it that an enemy's note comes into view
--   note         index, grade, key                 a note was pressed or let pass
--   attack       who, attack, name, hits, magic, camera, duration
--   feint        who, at                           fake swing peaking at 'at'; no notes
--   tell         who, hit, hits, impactAt          a gesture of the attack is coming
--   press        kind="dodge"|"parry"|"attack", result="good"|"miss"
--   dodge        who="player", attacker, hit       (a loose parry: no damage)
--   parry        who="player", attacker, hit       (a perfect one)
--   fail         who="player", target              every key of a move missed: it does nothing
--   counter      who="player", target, camera, splash, slowmo   every note of an attack parried
--   damage       who (source), target, amount, hp, maxHp, hit, weak, perfect, broken, shake,
--                hitStop, splash ("PERFECT" | "WEAK" | nil)
--   heal         target, amount, hp, maxHp, perfect
--   ap           ap, delta
--   gauge        target, brk, breakMax             Break gauge changed
--   break        target, splash="BREAK!", shake, hitStop, camera
--   one_more     splash="ONE MORE"
--   broken_skip  who                               broken enemy loses its turn
--   recover      target                            Break ends
--   stun         target                            Snuff: enemy will lose its turn
--   stun_skip    who
--   phase        target, phase, splash, camera     boss second phase
--   defeat       target                            enemy put to sleep
--   victory      xp, level, camera
--   level_up     level, maxHp
--   lost         camera

-- next to this file, wherever the tests are run from
local here = debug and debug.getinfo(1, "S").source:match("^@(.*[/\\])")
local Rhythm = dofile((here or "game/stealth/battle/") .. "rhythm.lua")
-- Longer than this (seconds) before a move or an attack could begin on the drums, and it is held back
local HELD = 1
local Hype = dofile((here or "game/stealth/battle/") .. "hype.lua")

local Rules = {}
local Battle = {}
Battle.__index = Battle

local function has(list, value)
	for _, v in ipairs(list) do
		if v == value then
			return true
		end
	end
	return false
end

local function round(x)
	return math.floor(x + 0.5)
end

function Rules.xpNeeded(data, level)
	return data.tuning.xpBase + (level - 1) * data.tuning.xpStep
end

local function maxHpAt(data, level)
	return data.tuning.player.hp + (level - 1) * data.tuning.player.hpPerLevel
end

function Rules.new(data, opts)
	opts = opts or {}
	local T = data.tuning
	local chapter = data.chapters[opts.chapter or 1]
	local level = opts.level or 1
	local self = setmetatable({
		data = data,
		T = T,
		rhythm = assert(opts.rhythm, "rules need a beat grid"),
		rng = opts.rng or math.random,
		parries = opts.parries ~= false, -- enemies may parry
		sheet = opts.patterns or Rhythm.load(), -- read anew for each fight, so that edits are heard at once
		skills = opts.skills or chapter.skills,
		clock = 0,
		queue = {},
		events = {},
		phase = "intro",
		opening = opts.opening or "normal",
		player = {
			level = level,
			xp = opts.xp or 0,
			maxHp = maxHpAt(data, level),
			ap = T.player.startAp,
			maxAp = T.player.maxAp,
			veiled = false,
		},
		enemies = {},
		turnIndex = 0, -- 0 = player, i = enemy i
		hype = Hype.new(),
	}, Battle)
	self.player.hp = math.min(opts.hp or self.player.maxHp, self.player.maxHp)

	local ids = {}
	local boss = false
	for i, id in ipairs(opts.enemies or { chapter.enemies[1] }) do
		local def = assert(data.enemies[id], "unknown enemy " .. tostring(id))
		local scale = not def.boss and chapter.enemyScale or 1 -- later wardens are tougher
		ids[i] = id
		self.enemies[i] = {
			id = id, def = def, name = def.name, boss = def.boss or false,
			hp = round(def.hp * scale), maxHp = round(def.hp * scale), scale = scale, brk = 0, breakMax = def.breakMax,
			broken = false, stunned = false, stunGuard = false, phase = 1,
			level = chapter.enemyLevels[id] or level,
		}
		boss = boss or def.boss or false
	end
	-- how many of the four keys this fight asks for
	local limits = self.sheet.limits[opts.chapter or 1] or self.sheet.limits[#self.sheet.limits]
	self.keyLimit = boss and limits.boss or limits.regular

	local splash = ({ ambush = "AMBUSH", spotted = "SPOTTED" })[self.opening]
	self:emit("intro", { opening = self.opening, enemies = ids, camera = "wide", splash = splash })
	self:after(T.introSeconds, function()
		if self.opening == "ambush" then
			self:act("ambush", 1, true)
		elseif self.opening == "spotted" then
			self:nextTurn(1)
		else
			self:nextTurn(0)
		end
	end)
	return self
end

-- Scheduling ---------------------------------------------------------------

function Battle:emit(kind, fields)
	fields = fields or {}
	fields.type = kind
	fields.time = self.clock
	self.events[#self.events + 1] = fields
end

function Battle:at(time, fn)
	local i = #self.queue + 1
	while i > 1 and self.queue[i - 1].at > time do
		i = i - 1
	end
	table.insert(self.queue, i, { at = time, fn = fn })
end

function Battle:after(seconds, fn)
	self:at(self.clock + seconds, fn)
end

function Battle:update(dt)
	local target = self.clock + (dt or 0)
	while self.queue[1] and self.queue[1].at <= target do
		local item = table.remove(self.queue, 1)
		self.clock = math.max(self.clock, item.at)
		item.fn()
	end
	self.clock = target
	local out = self.events
	self.events = {}
	return out
end

-- Turns --------------------------------------------------------------------

function Battle:finished()
	return self.phase == "won" or self.phase == "lost"
end

function Battle:firstAlive()
	for i, e in ipairs(self.enemies) do
		if e.hp > 0 then
			return i
		end
	end
end

function Battle:addAp(delta)
	local p = self.player
	local ap = math.max(0, math.min(p.maxAp, p.ap + delta))
	if ap ~= p.ap then
		local d = ap - p.ap
		p.ap = ap
		self:emit("ap", { ap = ap, delta = d })
	end
end

function Battle:awaitCommand(oneMore)
	self.phase = "command"
	self:emit("command", { camera = "over_shoulder", oneMore = oneMore or false })
end

-- index 0 is the player, past the last enemy wraps back to the player
function Battle:nextTurn(index)
	if self:finished() then
		return
	end
	if index > #self.enemies then
		index = 0
	end
	self.turnIndex = index
	if index == 0 then
		self.oneMoreUsed = false
		self:emit("turn", { who = "player", camera = "over_shoulder" })
		self:addAp(self.T.player.apPerTurn)
		self:awaitCommand(false)
		return
	end
	local e = self.enemies[index]
	if e.hp <= 0 then
		return self:nextTurn(index + 1)
	end
	self.phase = "busy"
	self:emit("turn", { who = index, camera = "enemy_focus" })
	local function pass()
		self:after(self.T.brokenSkipSeconds, function()
			self:nextTurn(index + 1)
		end)
	end
	if e.broken then
		self:emit("broken_skip", { who = index })
		e.broken, e.stunned, e.brk = false, false, 0
		self:emit("recover", { target = index })
		self:emit("gauge", { target = index, brk = 0, breakMax = e.breakMax })
		return pass()
	end
	if e.stunned then
		e.stunned = false
		self:emit("stun_skip", { who = index })
		return pass()
	end
	e.stunGuard = false
	self:enemyAttack(index)
end

function Battle:endAction()
	if self:finished() then
		return
	end
	self.action = nil
	if self.pendingOneMore then
		self.pendingOneMore = false
		self.oneMoreUsed = true
		self:emit("one_more", { splash = "ONE MORE" })
		self:awaitCommand(true)
		return
	end
	self.phase = "busy"
	self:after(self.T.turnGap, function()
		-- after the ambush's free hit the player still has their whole turn
		self:nextTurn(self.freeHit and 0 or self.turnIndex + 1)
		self.freeHit = false
	end)
end

-- Damage -------------------------------------------------------------------

function Battle:addBreak(index, amount)
	local e = self.enemies[index]
	if e.broken or e.hp <= 0 or amount <= 0 then
		return false
	end
	e.brk = math.min(e.breakMax, e.brk + amount)
	self:emit("gauge", { target = index, brk = e.brk, breakMax = e.breakMax })
	if e.brk >= e.breakMax then
		e.broken = true
		self:emit("break", { target = index, splash = "BREAK!", shake = 0.8, hitStop = 0.18, camera = "close_up" })
		return true
	end
	return false
end

-- Applies damage to an enemy; handles phase change and defeat.
function Battle:hurtEnemy(index, amount, info)
	local e = self.enemies[index]
	local def = e.def
	local floor = 0
	if def.phaseAt and e.phase == 1 then
		floor = math.floor(e.maxHp * def.phaseAt) -- one blow cannot skip the second phase
	end
	amount = math.min(amount, e.hp - floor)
	e.hp = e.hp - amount
	info.who, info.target, info.amount, info.hp, info.maxHp = "player", index, amount, e.hp, e.maxHp
	self:emit("damage", info)
	if def.phaseAt and e.phase == 1 and e.hp <= floor then
		e.phase = 2
		e.brk, e.broken, e.stunned = 0, false, false
		self.pendingPhase = true
		self:emit("phase", { target = index, phase = 2, splash = e.name .. " AWAKENS", camera = "low_angle", shake = 0.6 })
		self:emit("gauge", { target = index, brk = 0, breakMax = e.breakMax })
	elseif e.hp <= 0 then
		e.broken, e.stunned = false, false
		self:emit("defeat", { target = index })
		if not self:firstAlive() then
			self:win()
		end
	end
end

function Battle:win()
	self.phase = "won"
	self.queue = {}
	local p = self.player
	local xp = 0
	for _, e in ipairs(self.enemies) do
		xp = xp + e.def.xp
	end
	p.xp = p.xp + xp
	self:emit("victory", { xp = xp, level = p.level, camera = "low_angle" })
	while p.level < self.T.maxLevel and p.xp >= Rules.xpNeeded(self.data, p.level) do
		p.xp = p.xp - Rules.xpNeeded(self.data, p.level)
		p.level = p.level + 1
		p.maxHp = maxHpAt(self.data, p.level)
		p.hp = p.maxHp
		self:emit("level_up", { level = p.level, maxHp = p.maxHp })
	end
end

-- Player actions -----------------------------------------------------------

function Battle:options()
	local list = {}
	local function add(id)
		local s = self.data.skills[id]
		local reason
		if s.cost > self.player.ap then
			reason = "Not enough AP"
		end
		list[#list + 1] = { id = id, name = s.name, cost = s.cost, target = s.target,
			enabled = reason == nil, reason = reason }
	end
	for _, id in ipairs(self.skills) do
		add(id)
	end
	-- the finisher is only offered while there is somebody to finish
	for _, e in ipairs(self.enemies) do
		if e.broken and e.hp > 0 then
			add("eclipse")
			break
		end
	end
	return list
end

function Battle:choose(action, target)
	if self.phase ~= "command" then
		return false, "not your turn"
	end
	local s = self.data.skills[action]
	if not s or not (has(self.skills, action) or action == "eclipse") then
		return false, "unknown action"
	end
	if s.cost > self.player.ap then
		return false, "Not enough AP"
	end
	if s.target == "enemy" then
		if not target then
			target = self:firstAlive()
			if s.finisher then
				for i, e in ipairs(self.enemies) do
					if e.broken and e.hp > 0 then
						target = i
						break
					end
				end
			end
		end
		local e = self.enemies[target]
		if not e or e.hp <= 0 then
			return false, "no such enemy"
		end
		if s.finisher and not e.broken then
			return false, "enemy is not Broken"
		end
	end
	self:act(action, target, false)
	return true
end

function Battle:act(id, target, free)
	local s = self.data.skills[id]
	self.phase = "player"
	self.freeHit = free
	self:addAp(-s.cost)
	local start = self.clock
	local action = { id = id, skill = s, target = target, blows = {} }
	self.action = action
	-- the first note leaves time to read the pattern
	local lead = math.max(1.1, s.windup)
	action.notes = Rhythm.notes(self.rhythm.grid, id, start, lead, self.keyLimit, self.sheet)
	self:onCue(action.notes[1].time - lead, function()
		self:begin(action, target)
	end)
end

-- Runs `fn` when the drums are due: at once, or after a wait, which is said so when the drums rest
function Battle:onCue(time, fn)
	if time <= self.clock + HELD then
		return fn()
	end
	self:freeSwings(time)
	self:at(time, fn)
end

-- Held back until `till`: the enemy takes its chances meanwhile (data.lua, tuning.rest)
function Battle:freeSwings(till)
	local r, who = self.T.rest, self.attack and self.attack.who or self.action.target
	local e = self.enemies[who] or self.enemies[1]
	who = self.enemies[who] and who or 1
	-- not one which cannot act, nor one which has not seen her yet
	if e.hp <= 0 or e.broken or e.stunned or self.action and not self.attack and self.action.id == "ambush" then
		return
	end
	local contact = self.clock + r.first
	while contact <= till - r.clear do
		local at = contact
		self:at(contact - r.windup, function()
			if not self:finished() then
				self:emit("swing", { who = who, contactAt = at })
			end
		end)
		self:at(at, function()
			self:resolveSwing(who)
		end)
		contact = contact + r.gap
	end
end

function Battle:resolveSwing(who)
	if self:finished() then
		return
	end
	-- it never takes the last point
	local p = self.player
	local amount = math.max(0, math.min(p.hp - 1, self.T.rest.damage))
	if amount > 0 then
		p.hp = p.hp - amount
		self:emit("damage", { who = who, target = "player", amount = amount, hp = p.hp, maxHp = p.maxHp,
			hit = 1, weak = false, perfect = false, broken = false, shake = 0.3, hitStop = 0.03, free = true })
	end
end

function Battle:begin(action, target)
	local id, s, start = action.id, action.skill, self.clock
	local impacts = {}
	for hit = 1, s.hits do
		impacts[hit] = action.notes[#action.notes - s.hits + hit].time
	end
	local duration = impacts[s.hits] - start + s.recover
	self:emit("action", { who = "player", action = id, name = s.name, target = s.target == "self" and "player" or target,
		element = s.element, camera = s.camera, duration = duration, impactAt = impacts[1], impacts = impacts,
		finisher = s.finisher or false })
	self:emit("notes", { notes = action.notes })
	self:passNotes(action.notes)
	for hit = 1, s.hits do
		local blow = { impactAt = impacts[hit] }
		action.blows[hit] = blow
		blow.resolve = function()
			if blow.done or self:finished() then
				return
			end
			blow.done = true
			self:resolvePlayerHit(action, hit)
		end
		self:at(blow.impactAt + Rhythm.GOOD + self.rhythm.latency, blow.resolve)
	end
	self:at(start + duration, function()
		-- a move which failed earns nothing
		if s.apGain and not action.failed then
			self:addAp(s.apGain)
		end
		if self.pendingPhase then
			self.pendingPhase = false
			self.pendingOneMore = false
			self.phase = "busy"
			self:after(self.T.phaseSeconds, function()
				self:endAction()
			end)
		elseif action.parried == s.hits and self.enemies[action.target].hp > 0 then
			self.pendingOneMore = false
			self:enemyCounter(action)
		else
			self:endAction()
		end
	end)
end

-- The chance that an enemy parries one blow (data.lua, tuning.guard)
function Battle:parryChance(e, perfect)
	local g = self.T.guard
	local above = e.level - self.player.level
	local chance = above < 0 and g.lower or math.min(g.most, g.equal + above * g.perLevel)
	return perfect and chance * g.perfect or chance
end

-- Every blow of `action` was parried: its target strikes back at once, harder, and then the move ends
function Battle:enemyCounter(action)
	local c, index = self.T.enemyCounter, action.target
	local e = self.enemies[index]
	local heaviest, magic = 0, false
	for _, choice in ipairs(e.def.phases[e.phase]) do
		local a = self.data.attacks[choice.id]
		if a.damage * #a.hits > heaviest then
			heaviest, magic = a.damage * #a.hits, a.magic or false
		end
	end
	local blows = action.skill.hits + c.extra
	local a = { name = "Counter", magic = magic, tell = c.tell, hits = {},
		damage = math.ceil(heaviest * c.damage / blows) }
	local first, last = action.notes[1].time, action.notes[#action.notes].time
	local times = Rhythm.volley(self.rhythm.grid, self.clock + c.lead, blows, c.apart,
		(last - first) / math.max(1, #action.notes - 1) * c.tighter)
	local attack = { who = index, parried = 0, scale = 1, gestures = blows, notes = {},
		resume = function() self:endAction() end }
	for i, time in ipairs(times) do
		a.hits[i] = time - times[1] + c.lead
		attack.notes[i] = { time = time, key = "parry", gesture = i }
	end
	self.attack = attack
	self.phase = "enemy"
	self:emit("turn", { who = index, camera = "enemy_focus", counter = true })
	self:onCue(times[1] - c.lead, function()
		self:beginAttack(attack, "enemy_counter", a, e)
	end)
end

-- A note has its grade: the hype meter counts it, and the event tells where the meter then stands
function Battle:graded(index, grade, key)
	local meter, hype = self.hype, self.data.hype
	Hype.grade(meter, grade, hype.steps)
	self:emit("note", { index = index, grade = grade, key = key, hype = { level = meter.level,
		progress = meter.progress, need = hype.steps[meter.level], multiplier = hype.multipliers[meter.level] } })
end

-- A note let pass is missed
function Battle:passNotes(notes, scale, onMiss)
	for i, note in ipairs(notes) do
		self:at(note.time + Rhythm.GOOD * (scale or 1) + self.rhythm.latency, function()
			if not note.grade and not self:finished() then
				note.grade = "miss"
				self:graded(i, "miss", note.key)
				if onMiss then
					onMiss(note)
				end
			end
		end)
	end
end

-- Full damage x the share of keys hit (Rhythm.score) x what the hype meter's level is worth, over the whole
-- move: a blow which is not the last one counts the notes up to it, and the last one makes up the sum
function Battle:resolvePlayerHit(action, hit)
	local s, p = action.skill, self.player
	local final = hit == s.hits
	local upTo = #action.notes - s.hits + hit
	local share, perfect, keys = Rhythm.score(action.notes, upTo)
	local bonus = share * self.data.hype.multipliers[self.hype.level]
	if final and keys == 0 then
		action.failed = true
		self:emit("fail", { who = "player", target = s.target == "self" and "player" or action.target })
		return
	end
	local scale = 1 + (p.level - 1) * self.T.player.damagePerLevel
	if s.heal then
		local amount = math.min(p.maxHp - p.hp, round(s.heal * scale * bonus))
		p.hp = p.hp + amount
		p.veiled = true
		self:emit("heal", { target = "player", amount = amount, hp = p.hp, maxHp = p.maxHp, perfect = perfect })
		return
	end
	local e = self.enemies[action.target]
	if e.hp <= 0 then
		return
	end
	local weak = has(e.def.weak, s.element)
	local broken = e.broken
	local each = s.damage * scale * (weak and self.data.weakBonus or 1) * (broken and self.T.brokenBonus or 1)
	local amount = each * bonus
	if final then
		amount = math.max(0, each * s.hits * bonus - (action.dealt or 0))
	end
	amount = round(amount)
	-- an early blow of a move none of whose notes have landed yet does nothing
	if amount <= 0 then
		return
	end
	action.dealt = (action.dealt or 0) + amount
	local parried = self.parries and not s.finisher and action.id ~= "ambush" and not broken and not e.stunned
		and self.rng() < self:parryChance(e, perfect)
	if parried then
		action.parried = (action.parried or 0) + 1
		amount = math.max(1, round(amount * self.T.guard.chip))
		self:emit("parried", { who = action.target, hit = hit })
	end
	local phaseBefore = e.phase
	self:hurtEnemy(action.target, amount, {
		parried = parried or nil, hit = hit, weak = weak, perfect = perfect or false, broken = broken,
		shake = s.finisher and 1.0 or (perfect and 0.5 or 0.25),
		hitStop = s.finisher and 0.25 or (perfect and 0.1 or 0.05),
		splash = perfect and "PERFECT" or (weak and "WEAK" or nil),
	})
	if parried or e.hp <= 0 or e.phase ~= phaseBefore then
		return
	end
	if s.finisher then
		-- one Eclipse per Break; the enemy still loses its turn
		e.broken = false
		e.stunned, e.brk = true, 0
		self:emit("recover", { target = action.target })
		self:emit("gauge", { target = action.target, brk = 0, breakMax = e.breakMax })
		return
	end
	if s.stun and not e.stunGuard and not e.broken then
		e.stunned, e.stunGuard = true, true
		self:emit("stun", { target = action.target })
	end
	if weak and self:addBreak(action.target, s.breakPower) and not self.oneMoreUsed then
		self.pendingOneMore = true
	end
end

-- A key during the player's own move
function Battle:pressAttack(key, ahead)
	local a = self.action
	local note = Rhythm.press(a.notes, key, self.clock + (ahead or 0) - self.rhythm.latency)
	if not note then
		return nil
	end
	for i, other in ipairs(a.notes) do
		if other == note then
			self:graded(i, note.grade, key)
			local hit = i - (#a.notes - a.skill.hits)
			if hit >= 1 then
				self:emit("press", { kind = "attack", result = note.grade == "miss" and "miss" or "good" })
				local blow = a.blows[hit]
				if self.clock >= blow.impactAt then
					blow.resolve()
				else
					self:at(blow.impactAt, blow.resolve)
				end
			end
		end
	end
	return note.grade
end

-- A parry against an enemy's blow: on it, parried ("perfect"); near it, got clear of ("good"). The keys
-- do nothing here
function Battle:pressDefence(key, ahead)
	local a = self.attack
	if key ~= "parry" then
		return nil
	end
	local note = Rhythm.defend(a.notes, self.clock + (ahead or 0) - self.rhythm.latency, self.T, a.scale)
	if not note then
		return nil
	end
	for i, other in ipairs(a.notes) do
		if other == note then
			self:graded(i, note.grade, note.key)
			if note.grade ~= "miss" then
				self:emit("press", { kind = note.grade == "perfect" and "parry" or "dodge", result = "good" })
			else
				self:emit("press", { kind = "dodge", result = "miss" })
			end
			if self.clock >= note.time then
				note.resolve()
			else
				self:at(note.time, note.resolve)
			end
		end
	end
	return note.grade, note.key
end

function Battle:press(key, ahead)
	if self.phase == "player" and self.action then
		return self:pressAttack(key, ahead)
	elseif self.phase == "enemy" and self.attack then
		return self:pressDefence(key, ahead)
	end
	return nil
end

-- Enemy turns --------------------------------------------------------------

function Battle:chooseAttack(e)
	local pool = e.def.phases[e.phase]
	local total = 0
	for _, a in ipairs(pool) do
		if not (#pool > 1 and a.id == e.lastAttack and e.repeats >= 2) then
			total = total + a.weight
		end
	end
	local roll = self.rng() * total
	local chosen
	for _, a in ipairs(pool) do
		if not (#pool > 1 and a.id == e.lastAttack and e.repeats >= 2) then
			chosen = a.id
			roll = roll - a.weight
			if roll < 0 then
				break
			end
		end
	end
	e.repeats = chosen == e.lastAttack and e.repeats + 1 or 1
	e.lastAttack = chosen
	return chosen
end

function Battle:enemyAttack(index)
	local e = self.enemies[index]
	local id = self:chooseAttack(e)
	local a = self.data.attacks[id]
	local window = self.player.veiled and self.T.veilDodgeScale or 1
	self.player.veiled = false
	local start = self.clock
	local attack = { who = index, parried = 0, scale = window, gestures = #a.hits }
	self.attack = attack
	self.phase = "enemy"
	local grid = self.rhythm.grid
	attack.notes = Rhythm.attack(grid, id, start, a.hits[1], self.sheet)
	self:onCue(attack.notes[1].time - a.hits[1], function()
		self:beginAttack(attack, id, a, e)
	end)
end

function Battle:beginAttack(attack, id, a, e)
	local index, window, start = attack.who, attack.scale, self.clock
	local grid = self.rhythm.grid
	local sight = a.magic and self.T.magicSight or self.T.meleeSight
	local first = {}
	for _, note in ipairs(attack.notes) do
		note.sight = sight
		note.damage = a.damage * e.scale
		first[note.gesture] = note.time
		note.resolve = function()
			if note.done or self:finished() then
				return
			end
			note.done = true
			self:resolveEnemyHit(attack, note)
		end
	end
	local duration = attack.notes[#attack.notes].time - start + 0.6
	self:emit("attack", { who = index, attack = id, name = a.name, hits = #a.hits, magic = a.magic or false,
		camera = "enemy_focus", duration = duration })
	self:emit("notes", { notes = attack.notes, enemy = true })
	for _, t in ipairs(a.feints or {}) do
		local f = Rhythm.feint(grid, start, t, first[1])
		self:at(f - a.tell, function()
			self:emit("feint", { who = index, at = f })
		end)
	end
	for n, impactAt in ipairs(first) do
		self:at(impactAt - a.tell, function()
			self:emit("tell", { who = index, hit = n, hits = #a.hits, impactAt = impactAt })
		end)
	end
	self:passNotes(attack.notes, window, function(note)
		note.resolve()
	end)
	self:at(start + duration, function()
		self:endAttack(attack)
	end)
end

function Battle:resolveEnemyHit(attack, note)
	local p, n = self.player, note.gesture
	if note.grade == "good" then
		self:emit("dodge", { who = "player", attacker = attack.who, hit = n })
	elseif note.grade == "perfect" then
		attack.parried = attack.parried + 1
		self:emit("parry", { who = "player", attacker = attack.who, hit = n,
			slowmo = { scale = 0.35, seconds = 0.12 }, hitStop = 0.04, shake = 0.3 })
		self:addAp(self.T.player.apPerParry)
	else
		local amount = math.min(p.hp, math.max(1, round(note.damage)))
		p.hp = p.hp - amount
		self:emit("damage", { who = attack.who, target = "player", amount = amount, hp = p.hp, maxHp = p.maxHp,
			hit = n, weak = false, perfect = false, broken = false, shake = amount >= 30 and 0.8 or 0.45, hitStop = 0.05 })
		if p.hp <= 0 then
			self.phase = "lost"
			self.queue = {}
			self:emit("lost", { camera = "wide" })
		end
	end
end

function Battle:endAttack(attack)
	if self:finished() then
		return
	end
	self.attack = nil
	local done = function()
		if self:finished() then
			return
		end
		-- after a counter the player's move goes on to its end
		local function on()
			if attack.resume then
				self.phase = "player"
				attack.resume()
			else
				self:nextTurn(attack.who + 1)
			end
		end
		local wait = self.pendingPhase and self.T.phaseSeconds or self.T.turnGap
		self.pendingPhase = false
		self.phase = "busy"
		self:after(wait, on)
	end
	if attack.parried < #attack.notes then
		return done()
	end
	self.phase = "busy"
	local grid = self.rhythm.grid
	-- on a drum, if one is near
	local blow = Rhythm.nextHit(grid, self.clock + 0.6)
	if blow > self.clock + 1.5 then
		blow = grid:timeOf(Rhythm.nextBeat(grid, self.clock + 0.6))
	end
	self:emit("counter", { who = "player", target = attack.who, camera = "low_angle", splash = "COUNTER",
		impactAt = blow, slowmo = { scale = 0.25, seconds = 0.45 } })
	self:at(blow, function()
		local e = self.enemies[attack.who]
		local scale = 1 + (self.player.level - 1) * self.T.player.damagePerLevel
		local broken = e.broken
		local phaseBefore = e.phase
		self:hurtEnemy(attack.who, round(self.T.counter.damage * math.sqrt(attack.gestures) * scale),
			{ hit = 1, weak = false, perfect = true, broken = broken, shake = 0.7, hitStop = 0.15, splash = nil })
		if e.hp > 0 and e.phase == phaseBefore then
			self:addBreak(attack.who, self.T.counter.breakPower)
		end
		self:after(0.6, done)
	end)
end

return Rules
