-- The rules of the ether combat: on the player's turn the notes of an instrument are hit to fill the ether
-- of a skill, which fires when full; on the enemy's turn its notes are parried. No engine calls.
--
--   local battle = Ether.new(data, { D = ether_data, maps = ether_maps.boss, grid = Ether.grid(beats, downbeat),
--     enemy = "warden", level = 1, xp = 0, per = 1, uses = { "Drums", "Guitar", "Choir" }, first = bar })
--   battle:press(lane, ahead)  battle:release(lane, ahead)  battle:choose(i)  battle:update(dt) -> events
--
-- The clock is the song's time: the view advances it by what has been heard. Events:
--   intro                        notes   foe, notes (a bar's, as it is set down)
--   note   lane, grade ("good" | "miss" | "hold"), perfect, foe, angry, hype
--   turn   foe, forced           fire    skill, index, amount (with the hype meter's worth), hype
--   fervor                       damage  as rules.lua's
--   defeat, victory, level_up, lost (why)
local here = debug and debug.getinfo(1, "S").source:match("^@(.*[/\\])")
local Rules = dofile((here or "game/stealth/battle/") .. "rules.lua")
-- the hype meter is the other fights': its rule, and data.lua's steps and multipliers (the top level, and what
-- a miss does, are the ether fight's own: ether_data.lua's meter)
local Hype = dofile((here or "game/stealth/battle/") .. "hype.lua")

local Ether = {}
Ether.__index = Ether

-- The half beats of a track from its first downbeat, from beatmaps.lua's beats and downbeat
function Ether.grid(beats, downbeat)
	local first = (downbeat - 1) % 4
	local grid = {}
	local x = first
	while x < #beats - 1 do
		local i = math.floor(x)
		local a, b = beats[i + 1], beats[i + 2]
		grid[#grid + 1] = a + (b - a) * (x - i)
		x = x + 0.5
	end
	return grid
end

-- The step nearest to t, `per` to a beat, between the song's own beat times
function Ether.slot(grid, t, per)
	local n = #grid
	-- the half beat at or before t, counted from 0: even ones are beats
	local low, high = 0, n - 3
	while low < high do
		local mid = (low + high + 1) // 2
		if grid[mid + 1] <= t then
			low = mid
		else
			high = mid - 1
		end
	end
	local i = math.max(low, 0)
	if per == 1 then
		i = i - i % 2
		local a, z = grid[i + 1], grid[math.min(i + 2, n - 1) + 1]
		return (t - a < z - t) and a or z
	end
	local a = grid[i + 1]
	local step = (grid[i + 2] - a) / (per / 2)
	return a + math.floor((t - a) / step + 0.5) * step
end

-- Notes { t, lane, hold } moved onto the grid. Notes on one step merge, whatever the lane; long ones win,
-- then the closest. Nothing else of a lane falls inside a long note
function Ether.snap(grid, list, per)
	local moved = {}
	for i, n in ipairs(list) do
		local t = Ether.slot(grid, n.t, per)
		local finish = (n.hold > 0) and Ether.slot(grid, n.t + n.hold, per) or t
		moved[i] = { t = t, lane = n.lane, hold = math.max(0, finish - t), off = math.abs(t - n.t), order = i }
	end
	table.sort(moved, function(a, b)
		if (a.hold > 0) ~= (b.hold > 0) then
			return a.hold > 0
		elseif a.off ~= b.off then
			return a.off < b.off
		end
		return a.order < b.order
	end)
	local keep = {}
	for _, n in ipairs(moved) do
		local taken = false
		for _, m in ipairs(keep) do
			if math.abs(m.t - n.t) < 0.02
				or (m.lane == n.lane and n.t > m.t and n.t < m.t + m.hold + 0.02)
				or (n.lane == m.lane and m.t > n.t and m.t < n.t + n.hold + 0.02) then
				taken = true
				break
			end
		end
		if not taken then
			keep[#keep + 1] = { t = n.t, lane = n.lane, hold = n.hold }
		end
	end
	table.sort(keep, function(a, b)
		return a.t < b.t
	end)
	return keep
end

local function trackOf(maps, name)
	for _, track in ipairs(maps) do
		if track.name == name then
			return track
		end
	end
end

function Ether.new(data, opts)
	local D = opts.D
	local T = D.tuning
	local id = opts.enemy
	local def = assert(data.enemies[id], "unknown enemy " .. tostring(id))
	local random = opts.rng or math.random
	local self = setmetatable({
		data = data, D = D, T = T, maps = opts.maps, grid = opts.grid, per = opts.per or 1,
		latency = opts.latency or 0, uses = opts.uses or {}, events = {}, notes = {}, queue = {},
		hype = Hype.new(), run = 0, pick = 1, locked = 1, held = {}, fervor = 0, ether = 0, streak = 0, log = "", lastBar = -1,
		phase = "intro", foeAt = nil, turnStart = nil,
		player = { level = opts.level or 1, xp = opts.xp or 0, hp = T.hp, maxHp = T.hp, ap = 0, maxAp = 0 },
		enemies = { { id = id, def = def, name = def.name, boss = def.boss or false, hp = T.enemyHp,
			maxHp = T.enemyHp, brk = 0, breakMax = 0, broken = false, stunned = false } },
	}, Ether)
	self.bars = (#self.grid - 1) // 8
	self.gen = opts.first or (T.first + T.step * (math.floor(random() * T.count) % T.count))
	self.start = self:barAt(self.gen) - T.leadIn
	self.clock = self.start
	self:emit("intro", { opening = opts.opening or "normal", enemies = { id }, camera = "wide" })
	return self
end

function Ether:emit(kind, fields)
	fields = fields or {}
	fields.type, fields.time = kind, self.clock
	self.events[#self.events + 1] = fields
end

-- The time of bar k, counted from 0
function Ether:barAt(k)
	return self.grid[math.max(0, math.min(k * 8, #self.grid - 1)) + 1]
end

function Ether:finished()
	return self.phase == "won" or self.phase == "lost"
end

function Ether:skill(i)
	return self.D.skills[i or self.locked]
end

function Ether:choose(i)
	if self.D.skills[i] and not self:finished() then
		local changed = self.pick ~= i
		self.pick = i
		return changed
	end
	return false
end

-- whether the enemy has the turn (or is about to)
function Ether:foeTurn()
	return self.foeAt ~= nil
end

function Ether:enemyBar(k)
	return self.foeAt ~= nil and k >= self.foeAt and k < self.foeAt + self.T.enemyBars
end

-- The instrument of skill i; the fallback for the enemy (nil)
function Ether:track(i)
	local name = i and (self.uses[i] or self.D.skills[i].track) or self.D.fallback
	return trackOf(self.maps, name) or trackOf(self.maps, self.D.fallback) or self.maps[1]
end

-- The notes of bar k. foe: the enemy's, which are the fallback's; angry: more of them
function Ether:barNotes(k, angry, skill)
	local grid, per = self.grid, self.per
	local a, z = self:barAt(k), self:barAt(k + 1)
	local function mine(list)
		local out = {}
		for _, n in ipairs(list) do
			if n.t >= a - 0.02 and n.t < z - 0.02 then
				out[#out + 1] = n
			end
		end
		return out
	end
	local function inBar(track)
		local near = {}
		for _, n in ipairs(track.notes) do
			if n[1] >= a - 1 and n[1] < z + 1 then
				near[#near + 1] = { t = n[1], lane = n[2], hold = n[3] }
			end
		end
		return mine(Ether.snap(grid, near, per))
	end
	local out = inBar(self:track(skill))
	if #out == 0 then
		out = inBar(self:track(nil))
	end
	if not angry then
		return out
	end
	for _, h in ipairs(self.T.angry) do
		local t = grid[k * 8 + h + 1]
		local taken = false
		for _, n in ipairs(out) do
			if math.abs(n.t - t) < 0.14 or (n.hold > 0 and t > n.t and t < n.t + n.hold + 0.1) then
				taken = true
				break
			end
		end
		if not taken then
			out[#out + 1] = { t = t, lane = 1 - h % 2, hold = 0 }
		end
	end
	return mine(Ether.snap(grid, out, per))
end

-- Sets down the bars which are coming into sight
function Ether:feed(t)
	local T = self.T
	while not self:finished() and self.gen < self.bars - 1 and self:barAt(self.gen) < t + T.feed do
		local k = self.gen
		self.gen = k + 1
		if not self.foeAt then
			if not self.turnStart then
				self.turnStart = k
			elseif k - self.turnStart >= T.patience then
				self.foeAt = k
				self.log = "Too slow: " .. self.enemies[1].name .. " strikes first"
				self:emit("turn", { foe = true, forced = true })
			end
		end
		local foe = self:enemyBar(k)
		if foe then
			self.turnStart = self.foeAt + T.enemyBars
		else
			self.locked = self.pick
		end
		local angry = foe or self:skill().anger or false
		local out = {}
		for _, n in ipairs(self:barNotes(k, angry, not foe and self.locked or nil)) do
			local note = { t = n.t, lane = n.lane, hold = n.hold, foe = foe, angry = angry, skill = self.locked }
			self.notes[#self.notes + 1] = note
			out[#out + 1] = note
		end
		self:emit("notes", { foe = foe, notes = out, bar = k })
	end
	if not self:finished() and self.gen >= self.bars - 1 and t > self:barAt(self.bars - 2) then
		self:lose("The song ran out")
	end
end

function Ether:lose(why)
	self.phase = "lost"
	self.log = why
	self.queue = {}
	self:emit("lost", { why = why, camera = "wide" })
end

-- The player is hurt; true when that ends it
function Ether:hurt(amount, why, fervor, top)
	local p = self.player
	local dealt = math.min(p.hp, amount)
	p.hp = p.hp - dealt
	self:emit("damage", { who = 1, target = "player", amount = dealt, hp = p.hp, maxHp = p.maxHp, fervor = fervor,
		shake = fervor and 0.6 or (top and 0.45 or 0.2), top = top })
	if p.hp <= 0 then
		self:lose(why)
		return true
	end
	return false
end

-- What a skill's damage is multiplied by at a level of the hype meter
function Ether:worth(level)
	local list = self.data.hype.multipliers
	if level >= #list then
		return list[#list - 1] * self.D.meter.damage
	end
	return list[level]
end

-- Where the hype meter stands, as the events tell it. progress: towards the next level, in data.lua's steps
-- (a part of one after a miss). top: ETHEREAL; punch: how hard a note lands, 0 to 1
function Ether:meter()
	local meter, hype = self.hype, self.data.hype
	local top = meter.level >= #hype.multipliers
	return { level = meter.level, progress = math.max(0, meter.progress), need = hype.steps[meter.level],
		multiplier = self:worth(meter.level), top = top,
		punch = top and 1 or self.D.meter.punch * (meter.level - 1) / (#hype.multipliers - 2) }
end

-- A note met, counted into the meter. A perfect one builds the level's bar, a good one holds it. The top is
-- only reached by a flawless run; until then the level below it fills its bar and stays
function Ether:climb(perfect)
	local meter, steps = self.hype, self.data.hype.steps
	local top = #self.data.hype.multipliers
	-- what a miss took past empty is forgiven
	meter.progress = math.max(0, meter.progress)
	if not perfect then
		return
	end
	self.run = self.run + 1
	if self.run >= self.D.meter.flawless then
		meter.level, meter.progress = top, 0
	elseif meter.level < top then
		meter.progress = meter.progress + 1
		if meter.progress >= steps[meter.level] then
			if meter.level < top - 1 then
				meter.level, meter.progress = meter.level + 1, 0
			else
				meter.progress = steps[meter.level]
			end
		end
	end
end

-- A miss (ether_data.lua's meter): from the top one level at once; lower down the bar drains, and only a
-- miss past empty takes a level, never more than one. The flawless run begins again whichever it was
function Ether:slip()
	local M, meter, steps = self.D.meter, self.hype, self.data.hype.steps
	local top = #self.data.hype.multipliers
	self.run = 0
	if meter.level >= top then
		meter.level = top - 1
		meter.progress = M.refill * steps[meter.level]
		return
	end
	meter.progress = meter.progress - M.drain * steps[meter.level]
	if meter.level == 1 then
		meter.progress = math.max(0, meter.progress)
	elseif meter.progress < -M.grace * steps[meter.level] - 1e-9 then
		meter.level = meter.level - 1
		meter.progress = M.refill * steps[meter.level]
	end
end

-- What a parry let through costs at the meter's level
function Ether:parryCost()
	local M, top = self.D.meter, #self.data.hype.multipliers
	if self.hype.level >= top then
		return M.parryMissTop
	end
	return math.floor(M.parryMiss + (M.parryMissHigh - M.parryMiss) * (self.hype.level - 1) / (top - 2) + 0.5)
end

-- The skill `locked` fires: its blow is on the way, and the enemy answers from the next bar which leaves
-- time to get ready
function Ether:fire()
	local T = self.T
	local skill = self:skill()
	local foe = self.enemies[1]
	local level = self.hype.level
	local amount = math.floor(skill.damage * self:worth(level) + 0.5)
	self.log = skill.name .. " fires for " .. amount
	self:emit("fire", { skill = skill, index = self.locked, amount = amount, hype = self:meter() })
	local t = self.clock - self.latency
	local deadly = amount >= foe.hp
	self.queue[#self.queue + 1] = { at = self.clock + T.land, amount = amount, base = skill.damage, level = level }
	-- what has not yet come is taken away
	local kept = {}
	for _, n in ipairs(self.notes) do
		if n.t < t then
			kept[#kept + 1] = n
		else
			n.dead = true
		end
	end
	self.notes = kept
	self.ether = 0
	if deadly then
		-- nothing more to play: the blow ends it
		self.phase = "falling"
		self.notes, self.held = {}, {}
		return
	end
	local k = 0
	while k < self.bars - 1 and self:barAt(k) < t + T.ready do
		k = k + 1
	end
	self.gen, self.foeAt, self.turnStart = k, k, k + T.enemyBars
	self:emit("turn", { foe = true, forced = false })
end

function Ether:win()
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

-- The skill's blows which have arrived
function Ether:land()
	local foe = self.enemies[1]
	while self.queue[1] and self.queue[1].at <= self.clock and not self:finished() do
		local blow = table.remove(self.queue, 1)
		local amount = math.min(foe.hp, blow.amount)
		foe.hp = foe.hp - amount
		self:emit("damage", { who = "player", target = 1, amount = amount, hp = foe.hp, maxHp = foe.maxHp,
			shake = (blow.base >= 200 and 0.8 or 0.45) + 0.04 * (blow.level - 1), hitStop = 0.05,
			perfect = blow.level >= 5, top = blow.level >= #self.data.hype.multipliers, hype = self:meter() })
		if foe.hp <= 0 then
			self:emit("defeat", { target = 1 })
			self:win()
		end
	end
end

function Ether:good(note)
	note.state = "done"
	self.streak = self.streak + 1
	self:climb(note.perfect)
	self:emit("note", { lane = note.lane, grade = "good", perfect = note.perfect, foe = note.foe, angry = note.angry,
		hype = self:meter() })
	if not note.foe and (not self.foeAt or note.t >= self:barAt(self.foeAt + self.T.enemyBars) - 0.02) then
		self.ether = self.ether + 1
		if self.ether >= self:skill(note.skill).need then
			self.locked = note.skill
			self:fire()
		end
	end
end

function Ether:bad(note)
	note.state = "missed"
	self.streak = 0
	-- the cost is that of the level the miss was made at
	local cost, top = self:parryCost(), self.hype.level >= #self.data.hype.multipliers
	self:slip()
	self:emit("note", { lane = note.lane, grade = "miss", foe = note.foe, angry = note.angry, hype = self:meter() })
	if note.foe then
		self:hurt(cost, self.enemies[1].name .. " takes you", false, top)
	else
		self.fervor = math.min(self.T.fervor.full, self.fervor + self.T.fervor.miss)
	end
end

-- The press of a lane's key, `ahead` seconds after the clock. Returns "good", "hold" or nil (nothing there)
function Ether:press(lane, ahead)
	if self:finished() or self.phase == "falling" then
		return nil
	end
	local now = self.clock + (ahead or 0) - self.latency
	local best
	for _, n in ipairs(self.notes) do
		if not n.state and n.lane == lane and math.abs(n.t - now) < self.T.window
			and (not best or math.abs(n.t - now) < math.abs(best.t - now)) then
			best = n
		end
	end
	if not best then
		self.streak = 0
		return nil
	end
	-- how good the press was counts when the note is done (a held one, at its end)
	best.perfect = math.abs(best.t - now) <= self.T.perfect
	if best.hold > 0 then
		best.state = "holding"
		self.held[lane] = best
		self:emit("note", { lane = lane, grade = "hold", foe = best.foe, angry = best.angry })
		return "hold"
	end
	self:good(best)
	return "good"
end

function Ether:release(lane, ahead)
	local note = self.held[lane]
	if not note then
		return nil
	end
	self.held[lane] = nil
	if note.state ~= "holding" or self:finished() then
		return nil
	end
	note.state = nil
	local now = self.clock + (ahead or 0) - self.latency
	if now > note.t + note.hold - self.T.holdSlack then
		self:good(note)
		return "good"
	end
	self:bad(note)
	return "miss"
end

-- Staying connected to the ether builds Fervor, bar by bar
function Ether:connect(t)
	local F = self.T.fervor
	-- the bar of the first half beat after t
	local low, high = 1, #self.grid + 1
	while low < high do
		local mid = (low + high) // 2
		if self.grid[mid] > t then
			high = mid
		else
			low = mid + 1
		end
	end
	local k = (low > #self.grid) and -1 or (low - 1) // 8
	if k ~= self.lastBar then
		self.lastBar = k
		if not self.foeAt then
			self.fervor = math.min(F.full, self.fervor + F.bar)
		else
			self.fervor = math.max(0, self.fervor - F.enemyBar)
		end
	end
end

function Ether:update(dt)
	self.clock = self.clock + (dt or 0)
	if not self:finished() then
		if self.phase == "intro" and dt and dt > 0 then
			self.phase = "player"
		end
		local t = self.clock - self.latency
		self:land()
		if self.phase ~= "falling" and not self:finished() then
			self:connect(t)
			self:feed(t)
			local list = {}
			for i, n in ipairs(self.notes) do
				list[i] = n
			end
			for _, n in ipairs(list) do
				if self:finished() or self.phase == "falling" then
					break
				end
				if not n.state and t > n.t + self.T.window then
					self:bad(n)
				end
				if n.state == "holding" and t > n.t + n.hold then
					self.held[n.lane] = nil
					self:good(n)
				end
			end
			for i = #self.notes, 1, -1 do
				local n = self.notes[i]
				if n.t + n.hold <= t - 1 then
					table.remove(self.notes, i)
				end
			end
			local F = self.T.fervor
			if not self:finished() and self.foeAt and t > self:barAt(self.foeAt + self.T.enemyBars) then
				self.foeAt = nil
				self.log = "Your turn"
				self:emit("turn", { foe = false })
				if self.fervor >= F.full then
					self.fervor = F.back
					self:emit("fervor", {})
					if not self:hurt(F.damage, "The Fervor takes you", true) then
						self.log = "The Fervor lashes out at you"
					end
				end
			end
			if not self:finished() and self.phase ~= "falling" then
				self.phase = (self.foeAt and t >= self:barAt(self.foeAt)) and "enemy" or "player"
			end
		end
	end
	local out = self.events
	self.events = {}
	return out
end

return Ether
