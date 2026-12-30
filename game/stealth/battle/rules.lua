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
--     rhythm = { grid, latency },  -- rhythm combat (rhythm.lua): skills are key patterns on the
--   })                             -- grid's beats and enemy blows fall on them
--
-- Calls
--   battle:update(dt) -> events    advance the clock, return everything since the last call
--   battle:choose(action, target)  -> true | false, reason. Only in phase "command".
--                                  target = enemy index (optional: first living enemy)
--   battle:pressDodge()            -> "good" | "miss" | "locked" | nil (nothing to defend)
--   battle:pressParry()            same
--   battle:pressAttack()           -> "good" | "miss" | nil (no ring open)
--   In rhythm combat pressAttack(key, ahead) takes the key ("left" "up" "down" "right" "strike") and
--   the seconds since the last update, and returns the note's grade; pressDodge and pressParry take
--   ahead too. Events "notes" {notes = {{time, key}}} and "note" {index, grade, key} replace "ring".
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
--   ring         hit, impactAt, early, late        press attack around impactAt
--   attack       who, attack, name, hits, camera, duration
--   feint        who, at                           fake swing peaking at 'at'; do not press
--   tell         who, hit, hits, impactAt, dodge={early,late}, parry={early,late}
--   press        kind="dodge"|"parry"|"attack", result="good"|"miss"|"locked"
--   dodge        who="player", attacker, hit       (result of a hit; no damage)
--   parry        who="player", attacker, hit, slowmo, splash="PARRY"
--   counter      who="player", target, camera, splash, slowmo   all hits of an attack parried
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
		rhythm = opts.rhythm,
		rng = opts.rng or math.random,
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
		lockedUntil = 0,
		turnIndex = 0, -- 0 = player, i = enemy i
	}, Battle)
	self.player.hp = math.min(opts.hp or self.player.maxHp, self.player.maxHp)

	local ids = {}
	for i, id in ipairs(opts.enemies or { chapter.enemies[1] }) do
		local def = assert(data.enemies[id], "unknown enemy " .. tostring(id))
		local scale = not def.boss and chapter.enemyScale or 1 -- later wardens are tougher
		ids[i] = id
		self.enemies[i] = {
			id = id, def = def, name = def.name, boss = def.boss or false,
			hp = round(def.hp * scale), maxHp = round(def.hp * scale), scale = scale, brk = 0, breakMax = def.breakMax,
			broken = false, stunned = false, stunGuard = false, phase = 1,
		}
	end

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
	local gap = s.gap or 0
	local action = { id = id, skill = s, target = target, rings = {} }
	self.action = action
	local impacts = {}
	for hit = 1, s.hits do
		impacts[hit] = start + s.windup + gap * (hit - 1)
	end
	if self.rhythm then
		-- the first note leaves time to read the pattern
		action.notes = Rhythm.notes(self.rhythm.grid, id, start, math.max(1.1, s.windup))
		for hit = 1, s.hits do
			impacts[hit] = action.notes[#action.notes - s.hits + hit].time
		end
	end
	local duration = impacts[s.hits] - start + s.recover
	self:emit("action", { who = "player", action = id, name = s.name, target = s.target == "self" and "player" or target,
		element = s.element, camera = s.camera, duration = duration, impactAt = impacts[1],
		finisher = s.finisher or false })
	local w = self.T.attack
	if self.rhythm then
		self:emit("notes", { notes = action.notes })
		-- a note let pass is missed; before the blow it belongs to lands
		for i, note in ipairs(action.notes) do
			self:at(note.time + Rhythm.GOOD + self.rhythm.latency, function()
				if not note.grade and not self:finished() then
					note.grade = "miss"
					self:emit("note", { index = i, grade = "miss", key = note.key })
				end
			end)
		end
		w = { early = Rhythm.GOOD, late = Rhythm.GOOD + self.rhythm.latency }
	end
	for hit = 1, s.hits do
		local ring = { impactAt = impacts[hit] }
		action.rings[hit] = ring
		if not self.rhythm then
			self:emit("ring", { hit = hit, impactAt = ring.impactAt, early = w.early, late = w.late })
		end
		ring.resolve = function()
			if ring.done or self:finished() then
				return
			end
			ring.done = true
			self:resolvePlayerHit(action, hit, ring.perfect)
		end
		self:at(ring.impactAt + w.late, ring.resolve)
	end
	self:at(start + duration, function()
		if s.apGain then
			self:addAp(s.apGain)
		end
		if self.pendingPhase then
			self.pendingPhase = false
			self.pendingOneMore = false
			self.phase = "busy"
			self:after(self.T.phaseSeconds, function()
				self:endAction()
			end)
		else
			self:endAction()
		end
	end)
end

function Battle:resolvePlayerHit(action, hit, perfect)
	local s, p = action.skill, self.player
	local bonus = perfect and self.T.perfectBonus or 1
	if action.notes then
		-- the notes since the blow before
		local last = #action.notes - s.hits + hit
		bonus, perfect = Rhythm.score(action.notes, hit == 1 and 1 or last, last)
	end
	local scale = 1 + (p.level - 1) * self.T.player.damagePerLevel
	if s.heal then
		local amount = math.min(p.maxHp - p.hp, round(s.heal * scale * bonus))
		p.hp = p.hp + amount
		p.veiled = true
		self:emit("heal", { target = "player", amount = amount, hp = p.hp, maxHp = p.maxHp, perfect = perfect or false })
		return
	end
	local e = self.enemies[action.target]
	if e.hp <= 0 then
		return
	end
	local weak = has(e.def.weak, s.element)
	local broken = e.broken
	local amount = s.damage * scale * bonus * (weak and self.data.weakBonus or 1) * (broken and self.T.brokenBonus or 1)
	local phaseBefore = e.phase
	self:hurtEnemy(action.target, round(amount), {
		hit = hit, weak = weak, perfect = perfect or false, broken = broken,
		shake = s.finisher and 1.0 or (perfect and 0.5 or 0.25),
		hitStop = s.finisher and 0.25 or (perfect and 0.1 or 0.05),
		splash = perfect and "PERFECT" or (weak and "WEAK" or nil),
	})
	if e.hp <= 0 or e.phase ~= phaseBefore then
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

function Battle:pressNote(key, ahead)
	local a = self.action
	local time = self.clock + (ahead or 0) - self.rhythm.latency
	local note = Rhythm.press(a.notes, key, time)
	if not note then
		return nil
	end
	for i, other in ipairs(a.notes) do
		if other == note then
			self:emit("note", { index = i, grade = note.grade, key = key })
			local hit = i - (#a.notes - a.skill.hits)
			if hit >= 1 then
				self:emit("press", { kind = "attack", result = note.grade == "miss" and "miss" or "good" })
				local ring = a.rings[hit]
				if self.clock >= ring.impactAt then
					ring.resolve()
				else
					self:at(ring.impactAt, ring.resolve)
				end
			end
		end
	end
	return note.grade
end

function Battle:pressAttack(key, ahead)
	local a = self.action
	if self.phase ~= "player" or not a then
		return nil
	end
	if a.notes then
		return self:pressNote(key or "strike", ahead)
	end
	local w = self.T.attack
	for _, ring in ipairs(a.rings) do
		if not ring.done and not ring.pressed then
			ring.pressed = true -- one press per ring
			local d = self.clock - ring.impactAt
			local good = d >= -w.early and d <= w.late
			ring.perfect = good
			self:emit("press", { kind = "attack", result = good and "good" or "miss" })
			if good and d >= 0 then
				ring.resolve()
			elseif good then
				self:at(ring.impactAt, ring.resolve)
			end
			return good and "good" or "miss"
		end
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
	local scale = self.player.veiled and self.T.veilDodgeScale or 1
	self.player.veiled = false
	local d, p = self.T.dodge, self.T.parry
	local dodge = { early = d.early * scale, late = d.late * scale }
	local parry = { early = p.early * scale, late = p.late * scale }
	local start = self.clock
	local attack = { who = index, hits = {}, parried = 0, dodge = dodge, parry = parry }
	self.attack = attack
	self.phase = "enemy"
	self.lockedUntil = 0
	local impacts, feints, latency = {}, {}, 0
	for n, t in ipairs(a.hits) do
		impacts[n] = start + t
	end
	for n, t in ipairs(a.feints or {}) do
		feints[n] = start + t
	end
	if self.rhythm then
		impacts = Rhythm.blows(self.rhythm.grid, start, a.hits)
		for n, t in ipairs(a.feints or {}) do
			feints[n] = Rhythm.feint(self.rhythm.grid, start, t, impacts[1])
		end
		latency = self.rhythm.latency
	end
	local duration = impacts[#impacts] - start + 0.6
	self:emit("attack", { who = index, attack = id, name = a.name, hits = #a.hits, camera = "enemy_focus", duration = duration })
	for _, f in ipairs(feints) do
		self:at(f - a.tell, function()
			self:emit("feint", { who = index, at = f })
		end)
	end
	for n, impactAt in ipairs(impacts) do
		local hit = { impactAt = impactAt }
		attack.hits[n] = hit
		self:at(hit.impactAt - a.tell, function()
			self:emit("tell", { who = index, hit = n, hits = #a.hits, impactAt = hit.impactAt, dodge = dodge, parry = parry })
		end)
		hit.resolve = function()
			if hit.done or self:finished() then
				return
			end
			hit.done = true
			self:resolveEnemyHit(attack, n, hit, a)
		end
		self:at(hit.impactAt + dodge.late + latency, hit.resolve)
	end
	self:at(start + duration, function()
		self:endAttack(attack)
	end)
end

function Battle:resolveEnemyHit(attack, n, hit, a)
	local p = self.player
	if hit.defence == "dodge" then
		self:emit("dodge", { who = "player", attacker = attack.who, hit = n })
	elseif hit.defence == "parry" then
		attack.parried = attack.parried + 1
		self:emit("parry", { who = "player", attacker = attack.who, hit = n, splash = "PARRY",
			slowmo = { scale = 0.35, seconds = 0.12 }, hitStop = 0.08, shake = 0.35 })
		self:addAp(self.T.player.apPerParry)
	else
		local amount = math.min(p.hp, round(a.damage * self.enemies[attack.who].scale))
		p.hp = p.hp - amount
		self:emit("damage", { who = attack.who, target = "player", amount = amount, hp = p.hp, maxHp = p.maxHp,
			hit = n, weak = false, perfect = false, broken = false, shake = amount >= 30 and 0.8 or 0.45, hitStop = 0.07 })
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
		if self.pendingPhase then
			self.pendingPhase = false
			self.phase = "busy"
			self:after(self.T.phaseSeconds, function()
				self:nextTurn(attack.who + 1)
			end)
		else
			self.phase = "busy"
			self:after(self.T.turnGap, function()
				self:nextTurn(attack.who + 1)
			end)
		end
	end
	if attack.parried < #attack.hits then
		return done()
	end
	self.phase = "busy"
	local blow = self.clock + 0.6
	if self.rhythm then
		blow = self.rhythm.grid:timeOf(Rhythm.nextBeat(self.rhythm.grid, blow))
	end
	self:emit("counter", { who = "player", target = attack.who, camera = "low_angle", splash = "COUNTER",
		impactAt = blow, slowmo = { scale = 0.25, seconds = 0.45 } })
	self:at(blow, function()
		local e = self.enemies[attack.who]
		local scale = 1 + (self.player.level - 1) * self.T.player.damagePerLevel
		local broken = e.broken
		local phaseBefore = e.phase
		self:hurtEnemy(attack.who, round(self.T.counter.damage * math.sqrt(#attack.hits) * scale),
			{ hit = 1, weak = false, perfect = true, broken = broken, shake = 0.7, hitStop = 0.15, splash = nil })
		if e.hp > 0 and e.phase == phaseBefore then
			self:addBreak(attack.who, self.T.counter.breakPower)
		end
		self:after(0.6, done)
	end)
end

function Battle:defend(kind, ahead)
	local attack = self.attack
	if self.phase ~= "enemy" or not attack then
		return nil
	end
	local result = "miss"
	if self.clock < self.lockedUntil then
		result = "locked"
	else
		local w = attack[kind]
		for _, hit in ipairs(attack.hits) do
			local d = self.clock - hit.impactAt
			if self.rhythm then
				d = d + (ahead or 0) - self.rhythm.latency
			end
			if not hit.done and not hit.defence and d >= -w.early and d <= w.late then
				hit.defence = kind
				result = "good"
				if self.clock >= hit.impactAt then
					hit.resolve()
				else
					self:at(hit.impactAt, hit.resolve)
				end
				break
			end
		end
	end
	if result ~= "good" then
		self.lockedUntil = self.clock + self.T.whiffLockout
	end
	self:emit("press", { kind = kind, result = result })
	return result
end

function Battle:pressDodge(ahead)
	return self:defend("dodge", ahead)
end

function Battle:pressParry(ahead)
	return self:defend("parry", ahead)
end

return Rules
