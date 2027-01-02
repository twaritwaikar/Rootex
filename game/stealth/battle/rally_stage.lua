-- How the rally combat is played on stage: every blow leaves the enemy on a swing of theirs, crosses between the
-- two and arrives on its beat; a perfect parry flares and sends it back; skills look each their own way. Returns
-- handlers for rally_rules.lua's events, which view.lua uses in a rally fight only, and `frame`, which it calls
-- every frame to draw what is in the air. Damage numbers, knock backs, victory and defeat are view.lua's.
local Anim = dofile("game/stealth/scripts/anim.lua")
local P = dofile("game/stealth/ui/palette.lua")

local TAU = math.pi * 2
local ROSE, AMBER, GOLD = { 1.1, 0.16, 0.25 }, { 1.15, 0.65, 0.12 }, { 1.15, 0.85, 0.4 }
local WHITE, COLD, CRIMSON = { 1.1, 1.05, 1.0 }, { 0.5, 0.78, 1.2 }, { 0.75, 0.0, 0.12 }
-- a ghost note: a smashed blow, hollow
local GHOST = { 0.75, 0.91, 1.0 }
local FIRE, EMBER, TEAL = { 1.2, 0.38, 0.03 }, { 1.2, 0.7, 0.1 }, { 0.25, 0.85, 0.65 }
local INK, SMOKE = { 0.03, 0.01, 0.04 }, { 0.12, 0.08, 0.14 }
-- how high each line's flight arcs, by its number: down, up
-- both stay well over the floor: the lower one flies level from the hands, the upper one lofts
local ARC = { [0] = 0, [3] = 1.15 }
-- nothing of a blow or a hit goes nearer the floor (y = 0) than this
local FLOOR = 0.12
-- what comes at the player, by its line: down, up (the HUD's colours, rally_view.lua)
local LINES = { [0] = { 0.4, 1.1, 0.2 }, [3] = { 0.6, 0.25, 1.2 } }
-- what each skill is told by: its colour and what it lays on the one it lands on
local LOOK = { fire = FIRE, lightning = COLD, ward = COLD, mend = TEAL, drain = CRIMSON }

-- Lightning's damage is told in yellow
local BOLT = "#ffe63d"

local function bolt(stage, e)
	return e.skill ~= nil and stage.battle.D.skills[e.skill].id == "lightning"
end

local function rgba(c, a)
	return { c[1], c[2], c[3], a or 1 }
end

local function rand(a, b)
	return a + math.random() * (b - a)
end

-- the size of the effects of a blow met or landed (the debug panel's "Rally hit effects"); 1 while anything
-- else is drawn
local SIZE = 1

local function spawn(t)
	if RTX.VFX then
		t.seed = t.seed or rand(0, 90)
		RTX.VFX.Spawn(t)
	end
end

local function array(p)
	return { p.x, p.y, p.z }
end

local function glow(pos, size, color, alpha, life, add)
	-- soft, so it keeps its size where the floor is nearer than its edge
	size = size * SIZE
	spawn({ shape = "sprite", style = "glow", pos = pos, size = size, size1 = size * 0.9, color = rgba(color, alpha),
		color1 = rgba(color, 0), life = life, fadeOut = 0.5, add = add })
end

-- a ribbon of light, whole at once
local function beam(from, to, width, color, alpha, life, jag, style, add)
	width = width * SIZE
	spawn({ shape = "beam", style = style or "trail", pos = from, to = to, width = width, width1 = width * 0.35,
		color = rgba(color, alpha), color1 = rgba(color, 0), life = life, sweep = 0.01, trail = 1, fadeOut = 0.6,
		jag = jag, add = add })
end

-- flat: lying on the floor; else facing the camera. One which grows wider than the floor under it allows rises
-- as it grows, and one which closes in from wider starts raised: it keeps its size and stays over the floor
local function ring(pos, from, to, width, color, life, flat)
	from, to, width = from * SIZE, to * SIZE, width * SIZE
	local rise, drag
	local over = math.max(from, to) - math.max(0, pos[2] - FLOOR)
	if not flat and over > 0 then
		if from > to then
			pos = { pos[1], pos[2] + over, pos[3] }
		else
			-- drag of 3 a life follows the way the ring opens (the engine's ease out). The engine takes the
			-- drag a frame at a time, which carries it less far at a low frame rate: 1.3 covers 60 a second
			drag = 3 / life
			rise = { 0, 1.3 * over / 0.93 * drag, 0 }
		end
	end
	spawn({ shape = "ring", style = "shock", pos = pos, size = from, size1 = to, width = width, width1 = 0.01,
		color = rgba(color, 0.9), color1 = rgba(color, 0), life = life, rot = rand(0, TAU),
		normal = flat and { 0, 1, 0 } or nil, vel = rise, drag = drag })
end

-- the upward speed a particle starting at y needs, at least, to end its life no nearer the floor than FLOOR
local function floored(y, vy, drag, gravity, life)
	local gone = (1 - math.exp(-drag * life)) / drag
	local needed = (FLOOR + 0.2 - y + gravity / drag * life) / gone - gravity / drag
	return math.max(vy, needed)
end

local function sparks(pos, count, speed, color, opts)
	opts = opts or {}
	for _ = 1, count do
		local y = rand(-1, 1)
		local a, r = rand(0, TAU), math.sqrt(1 - y * y)
		local pace = rand(0.35, 1) * speed * SIZE
		local drag, gravity = opts.drag or 3.5, opts.gravity or 7
		local life = rand(0.5, 1) * (opts.life or 0.4)
		-- thrown no harder down than leaves it over the floor at the end of its fall
		local v = { r * math.cos(a) * pace, floored(pos[2], y * pace + (opts.rise or 0), drag, gravity, life),
			r * math.sin(a) * pace }
		spawn({ shape = "streak", style = "trail", pos = pos, vel = v, drag = drag,
			gravity = gravity, size = rand(0.15, opts.length or 0.4) * SIZE,
			width = rand(0.015, opts.width or 0.035) * SIZE,
			color = rgba(color, 1), color1 = rgba(color, 0), life = life,
			fadeOut = 0.5, add = opts.add })
	end
end

return function(Handlers, CRIES)
	local Stage = {}

	-- at most one every `gap` seconds
	local function spaced(self, key, gap)
		if self.realClock - (self[key] or -9) < gap then
			return false
		end
		self[key] = self.realClock
		return true
	end

	-- a fighter's hands, towards the other: where blows leave and arrive
	local function hand(self, f)
		local other = f == self.hero and self.foe or self.hero
		local fx, fz = f.x + f.ox, f.z + f.oz
		local dx, dz = other.x + other.ox - fx, other.z + other.oz - fz
		local d = math.max(0.001, math.sqrt(dx * dx + dz * dz))
		return { x = fx + dx / d * 0.5, y = 1.2 * f.scale / 0.9, z = fz + dz / d * 0.5 }
	end

	-- where a ball is, f of its way
	local function path(self, b, f)
		local from, to = hand(self, self.foe), hand(self, self.hero)
		if b.dir == "out" then
			from, to = to, from
		end
		f = math.max(0, math.min(1, f))
		return { from.x + (to.x - from.x) * f, from.y + (to.y - from.y) * f + ARC[b.line] * math.sin(math.pi * f),
			from.z + (to.z - from.z) * f }
	end

	local function skillId(self, b)
		return b.skill and self.rally.battle.D.skills[b.skill].id
	end

	-- One thing in the air, drawn afresh each frame
	local function draw(self, b, now, ember)
		local f = (now - b.start) / (b.at - b.start)
		if f < 0 or f > 1.04 then
			return
		end
		if b.ghost then
			-- hollow: two thin rings and nothing inside them
			local at = path(self, b, f)
			ring(at, 0.17, 0.18, 0.015, GHOST, 0.06)
			ring(at, 0.1, 0.11, 0.008, GHOST, 0.06)
			return
		end
		local out = b.dir == "out"
		local id = skillId(self, b)
		local rally = math.min(5, b.rally)
		local color = id and LOOK[id] or (out and GOLD or LINES[b.line])
		local size = (b.heavy and 0.54 or 0.34) * (1 + 0.14 * rally)
		local at = path(self, b, f)
		local tail = path(self, b, f - (0.09 + 0.022 * rally))
		local life = 0.06
		-- a dark heart keeps it readable against the light
		spawn({ shape = "sprite", style = "disc", pos = at, size = size * 0.55, color = rgba(INK, 0.9), add = 0,
			life = life, fadeOut = 0.2 })
		local aura = self.rally.config.aura or 1
		if aura > 0 then
			glow(at, size * 0.9 * aura, color, 0.6, life)
		end
		glow(at, size * 0.35, WHITE, 0.9, life)
		if aura > 0 then
			ring(at, size * 0.5 * aura, size * 0.52 * aura, 0.03 + 0.006 * rally, color, life)
		end
		beam(tail, at, size * 0.55, color, 0.95, life)
		beam(path(self, b, f - (0.2 + 0.05 * rally)), at, size * 0.2, out and GOLD or color, 0.6, life)
		if b.heavy then
			for i = 0, 3 do
				local a = self.realClock * 9 + i * TAU / 4
				spawn({ shape = "shard", style = "shard", pos = { at[1], at[2] + math.sin(a) * size, at[3] + math.cos(a) * size },
					size = 0.17, color = rgba(WHITE, 0.9), life = life, rot = a })
			end
		end
		if id == "fire" then
			glow(at, size * 1.3, EMBER, 0.35, life)
			if ember then
				sparks(at, 5, 1.6, EMBER, { gravity = -3, rise = 0.8, life = 0.45, length = 0.22 })
				spawn({ shape = "sprite", style = "smoke", pos = at, vel = { 0, 0.7, 0 }, size = 0.25, size1 = 0.8,
					color = rgba(SMOKE, 0.6), color1 = rgba(SMOKE, 0), add = 0, life = 0.5 })
			end
		elseif id == "lightning" then
			local origin = path(self, b, f - 0.4)
			beam(origin, at, 0.1 + 0.02 * rally, WHITE, 1, life, 0.5)
			beam(origin, at, 0.24, COLD, 0.7, life, 0.8)
			for _ = 1, 2 do
				beam(at, { at[1] + rand(-0.6, 0.6), at[2] + rand(-0.6, 0.6), at[3] + rand(-0.6, 0.6) }, 0.05, COLD, 1,
					life, 0.3)
			end
		elseif id == "drain" then
			-- a thread of blood runs back to the one it is draining from
			beam(at, array(hand(self, out and self.hero or self.foe)), 0.08, CRIMSON, 0.9, life, 0.25)
			if ember then
				spawn({ shape = "sprite", style = "smoke", pos = at, size = 0.3, size1 = 0.9, color = rgba(INK, 0.75),
					color1 = rgba(INK, 0), add = 0, life = 0.45 })
			end
		elseif ember and rally > 0 then
			-- sheds more the longer the rally runs
			sparks(at, 1 + rally, 1.2 + 0.4 * rally, color, { gravity = 4, life = 0.3, length = 0.2 })
		end
	end

	-- A parried blow swooshes for as long as it flies, quicker, higher and louder with each time it has been
	-- parried; it is faded as the blow arrives, or at once when it is gone (smashed, or the fight is over)
	local function swoosh(self, now)
		self.swooshes = self.swooshes or {}
		local live = {}
		if not (self.ending or self.show or self.battle:finished()) then
			for _, b in ipairs(self.rally.battle.balls) do
				if b.dir == "out" and not b.done and not b.skill and now >= b.start and now < b.at then
					live[b.id] = b
				end
			end
		end
		for id, b in pairs(live) do
			if not self.swooshes[id] then
				local n = math.max(1, math.min(5, b.rally))
				local name, volume = "swoosh" .. n, 0.7 + 0.12 * n
				local voice = self.sfx:play(name, { volume = volume })
				-- a voice taken again is no longer the older blow's
				for _, other in pairs(self.swooshes) do
					if other.voice == voice then
						other.voice = false
					end
				end
				self.swooshes[id] = { voice = voice, name = name, volume = volume }
			end
		end
		for id, s in pairs(self.swooshes) do
			local left = live[id] and live[id].at - now or 0
			if s.voice and left < 0.1 then
				self.sfx:fade(s.voice, s.name, s.volume, left / 0.1)
			end
			if not live[id] then
				self.swooshes[id] = nil
			end
		end
	end

	-- every frame of a rally fight
	function Stage.frame(self)
		local battle = self.battle
		local rally = self.rally
		swoosh(self, rally.now_)
		if self.ending or self.show or self.frozen or battle:finished() then
			return
		end
		local now = rally.now_
		local ember = spaced(self, "shed", 0.035)
		local byId = {}
		for _, b in ipairs(battle.balls) do
			byId[b.id] = b
		end
		for _, b in ipairs(battle.balls) do
			if not b.done then
				draw(self, b, now, ember)
				local twin = b.twin and b.twin > b.id and byId[b.twin]
				local f = (now - b.start) / (b.at - b.start)
				if twin and not twin.done and not b.ghost and not twin.ghost and f >= 0 and f <= 1 then
					beam(path(self, b, f), path(self, twin, (now - twin.start) / (twin.at - twin.start)), 0.07, WHITE, 0.9,
						0.06, 0.18)
				end
			end
		end
		local hero = self.hero
		local chest = self:chest(hero, 1.1)
		-- a warded body: an iron shard circling it for each blow the ward will take
		for i = 1, battle.ward do
			local a = self.realClock * 1.7 + i * TAU / 3
			local at = { chest.x + math.cos(a) * 0.75, chest.y + 0.18 * math.sin(a * 2), chest.z + math.sin(a) * 0.75 }
			glow(at, 0.34, COLD, 0.7, 0.06)
			spawn({ shape = "shard", style = "shard", pos = at, size = 0.24, color = rgba(WHITE, 0.95), life = 0.06,
				rot = a * 2 })
			beam({ chest.x + math.cos(a - 0.9) * 0.75, chest.y + 0.18 * math.sin((a - 0.9) * 2),
				chest.z + math.sin(a - 0.9) * 0.75 }, at, 0.06, COLD, 0.7, 0.06)
		end
		-- the chosen skill gathers on the player, thicker the fuller it is
		local held = battle:skill()
		if battle.ether > 0 and spaced(self, "gathered", 0.07) then
			local skill = battle.D.skills[held]
			local share = math.min(1, battle.ether / skill.cost)
			local a = rand(0, TAU)
			spawn({ shape = "streak", style = "trail", pos = { chest.x + math.cos(a) * 0.55, rand(0.2, 1.1),
				chest.z + math.sin(a) * 0.55 }, vel = { 0, 0.8 + 1.4 * share, 0 }, size = 0.15 + 0.4 * share,
				width = 0.015 + 0.03 * share, color = rgba(LOOK[skill.id], 0.9), color1 = rgba(LOOK[skill.id], 0),
				life = 0.45, fadeIn = 0.2 })
		end
	end

	function Stage.intro(self, e)
		Handlers.intro(self, e)
		self:shot("rally", 3)
	end

	-- the enemy's swing for a blow which leaves `lead` seconds from now, and the blow leaving
	local function loose(self, b)
		local battle = self.battle
		local lead = b.start - battle.clock
		local foe = self.foe
		self:after(math.max(0, lead - 0.35), function()
			if battle:finished() or not spaced(self, "swung", 0.75) then
				return
			end
			self.swings = (self.swings or 0) + 1
			local clip = b.heavy and "heavy" or (self.swings % 2 == 0 and "attack" or "cast")
			if Anim.has(clip) then
				self:strikeAt(foe, clip, math.max(0.05, math.min(0.35, lead)), 0.1, 0.5)
			end
		end)
		self:after(math.max(0, lead), function()
			if battle:finished() then
				return
			end
			local at = array(hand(self, foe))
			at[2] = at[2] + ARC[b.line] * 0.35
			local color = skillId(self, b) and LOOK[skillId(self, b)] or LINES[b.line]
			self:lean(foe, b.heavy and -0.45 or (b.id % 2 == 0 and -0.22 or 0.18), b.heavy and 0.4 or 0.25)
			glow(at, b.heavy and 1.5 or 0.9, color, 0.8, 0.16)
			ring(at, 0.15, b.heavy and 1.1 or 0.6, 0.08, color, 0.18)
			sparks(at, b.heavy and 14 or 6, b.heavy and 5 or 3, color)
			if spaced(self, "loosed", 0.08) then
				self.sfx:play(b.heavy and "enemy_heavy" or "swing", { volume = b.heavy and 1.1 or 0.7 })
			end
			if b.heavy then
				self:impulse(0.12, 0)
			end
		end)
	end

	function Stage.attack(self, e)
		self:stance(self.foe, 0.3)
		for _, b in ipairs(e.balls) do
			-- twins leave on the one swing
			if not b.twin or b.twin > b.id then
				loose(self, b)
			end
		end
		if spaced(self, "warned", 4) then
			self:effect("aura", self.foe, 1.4, { color = { 1.0, 0.2, 0.2 }, scale = 0.8 })
		end
	end

	-- a perfect parry: the flare at your hands, louder and harder the longer the rally has run
	function Stage.parried(self, e)
		local b, hero = e.ball, self.hero
		local rally = math.min(5, b.rally)
		local at = array(hand(self, hero))
		at[2] = at[2] + ARC[b.line] * 0.35
		local first = spaced(self, "flared", 0.05)
		if Anim.has("parry") and spaced(self, "warded_off", 0.32) then
			Anim.once(hero.model, "parry", 0.05, 2.4)
		else
			self:lean(hero, -0.16, 0.18)
		end
		glow(at, 1.3 + 0.35 * rally, GOLD, 0.95, 0.2)
		glow(at, 0.5 + 0.12 * rally, WHITE, 1, 0.14)
		ring(at, 0.2, 1.2 + 0.4 * rally, 0.12, WHITE, 0.2)
		beam({ at[1], at[2] - 0.7 - 0.15 * rally, at[3] }, { at[1], at[2] + 0.7 + 0.15 * rally, at[3] }, 0.09, GOLD, 1, 0.16)
		sparks(at, 12 + 6 * rally, 6 + rally, GOLD, { life = 0.4 })
		if not first then
			return
		end
		if rally >= 3 then
			self.fx:play("parry_spark", { x = at[1], y = at[2], z = at[3] }, { scale = (0.9 + 0.12 * rally) * SIZE })
		elseif rally >= 1 then
			self.fx:play("note_hit", { x = at[1], y = at[2], z = at[3] }, { perfect = true, heat = rally / 4 })
		else
			self.fx:screen("flash", 0.14, 0.07, { 1.0, 0.92, 0.7 })
		end
		local heat = e.hype and e.hype.punch or 0
		self:impulse(0.08 + 0.05 * rally + 0.12 * heat, 0)
		self.sfx:play("parry", { volume = 0.9 + 0.15 * rally })
		self.sfx:key("parry", 1 + 1.5 * rally + 3 * heat, self.rally.track)
		if rally >= 1 then
			self.sfx:play("chain", { volume = 0.4 + 0.2 * rally })
		end
	end

	-- on its way to the enemy. Its answer is decided: the enemy is seen to meet one it will bat back
	function Stage.sent(self, e)
		local b, foe = e.ball, self.foe
		local battle = self.battle
		if not b.bats then
			return
		end
		self:after(math.max(0, b.at - battle.clock - 0.22), function()
			if not battle:finished() and Anim.has("parry") then
				Anim.once(foe.model, "parry", 0.06, 2.0)
			end
		end)
	end

	-- a faster one met their blow on its way: it bursts there, and the faster one flies on
	function Stage.smashed(self, e)
		local at = path(self, e.ball, 1 - e.f)
		local color = LINES[e.ball.line]
		glow(at, 1.8, color, 0.95, 0.22)
		glow(at, 0.9, WHITE, 1, 0.14)
		ring(at, 0.15, 1.1, 0.14, WHITE, 0.24)
		ring(at, 0.1, 0.7, 0.1, color, 0.3)
		sparks(at, 18, 7, color, { life = 0.45 })
		sparks(at, 10, 5, GOLD, { life = 0.4 })
		self:impulse(0.08, 0)
		self.sfx:play("iron", { volume = 0.9 })
		self.sfx:play("break", { volume = 0.55 })
	end

	-- a ghost note played: it chimes and bursts at your hands, and nothing goes back
	function Stage.ghosted(self, e)
		local at = array(hand(self, self.hero))
		at[2] = at[2] + ARC[e.ball.line] * 0.35
		glow(at, 1.1, GHOST, 0.8, 0.18)
		ring(at, 0.15, 1.0, 0.07, GHOST, 0.24)
		sparks(at, 10, 4, GHOST, { life = 0.35 })
		self.sfx:play("perfect", { volume = 0.7 })
	end

	-- the enemy bats it back: steel on steel at their end, louder each time
	function Stage.bounced(self, e)
		local b, foe = e.ball, self.foe
		local rally = math.min(5, b.rally)
		local at = array(hand(self, foe))
		at[2] = at[2] + ARC[b.line] * 0.35
		self.fx:play("parry_spark", { x = at[1], y = at[2], z = at[3] }, { color = { 1.0, 0.3, 0.3 }, scale = (0.7 + 0.12 * rally) * SIZE })
		glow(at, 1.2 + 0.3 * rally, ROSE, 0.9, 0.2)
		ring(at, 0.2, 1.4 + 0.4 * rally, 0.12, ROSE, 0.22)
		self:lean(foe, -0.4, 0.3)
		self:impulse(0.1 + 0.05 * rally, 0)
		self.sfx:play("parry", { volume = 0.8 + 0.2 * rally })
		self.sfx:play("iron", { volume = 0.5 + 0.25 * rally })
		self.sfx:key("connect", 1 + 1.5 * rally, self.rally.track)
	end

	function Stage.mistimed(self)
		self:lean(self.hero, 0.12, 0.2)
		self.sfx:play("missed", { volume = 0.8 })
	end

	function Stage.charged(self, e)
		local skill = self.battle.D.skills[e.skill]
		local share = math.min(1, e.ether / skill.cost)
		ring(array(self:chest(self.hero, 0.9)), 0.3, 0.7 + share, 0.05 + 0.05 * share, LOOK[skill.id], 0.25)
		sparks(array(self:chest(self.hero, 0.9)), 3 + math.floor(8 * share), 2.5, LOOK[skill.id], { gravity = -2, life = 0.5 })
	end

	-- the ether meter answers a cast, and one it cannot pay for
	function Stage.cast(self, e)
		self.ui:cast(e.grade)
	end

	function Stage.short(self)
		self.ui:cast("short")
	end

	function Stage.fired(self, e)
		local hero, foe = self.hero, self.foe
		local id = e.skill.id
		local color = LOOK[id]
		local chest = array(self:chest(hero, 1.1))
		ring(chest, 0.3, 2.6, 0.2, color, 0.35)
		glow(chest, 2.6, color, 0.6, 0.4)
		if id == "fire" then
			self.sfx:play("spell_cast")
			self.sfx:play("blast_blood", { volume = 0.8 })
			self:effect("aura", hero, 0.2, { color = { 1.0, 0.45, 0.05 }, scale = 1.3 })
			sparks(chest, 40, 5, EMBER, { gravity = -4, rise = 1.5, life = 0.8 })
		elseif id == "lightning" then
			self.sfx:play("beam_blast")
			for _ = 1, 5 do
				beam({ chest[1] + rand(-0.8, 0.8), chest[2] + 3.5, chest[3] + rand(-0.8, 0.8) }, chest, 0.14, WHITE, 1, 0.22,
					0.6)
			end
			self.fx:screen("flash", 0.45, 0.1, { 0.75, 0.85, 1.0 })
		elseif id == "drain" then
			self.sfx:play("blast_shadow")
			self:effect("snuff_smoke", foe, 1.3)
		end
		if (id == "fire" or id == "lightning" or id == "drain") and Anim.has("cast") then
			self.warded_off = self.realClock
			self:strikeAt(hero, "cast", 0.12, 0.08, 0.6)
		end
	end

	function Stage.warded(self)
		self.sfx:play("ward_blast")
		local chest = array(self:chest(self.hero, 1.1))
		ring(chest, 1.6, 0.7, 0.18, COLD, 0.35)
		sparks(chest, 24, 4, COLD, { gravity = 3 })
	end

	function Stage.absorbed(self, e)
		local hero = self.hero
		local at = array(hand(self, hero))
		self.sfx:play("ward_blast", { volume = 0.9 })
		self.sfx:play("iron")
		self.fx:play("break_shatter", { x = at[1], y = at[2], z = at[3] }, { scale = 0.6 * SIZE })
		ring(at, 0.4, 1.9, 0.16, COLD, 0.3)
		self:lean(hero, 0.1, 0.2)
		if e.left == 0 then
			self.sfx:play("break", { volume = 0.7 })
		end
	end

	function Stage.mended(self, e)
		local hero = self.hero
		self.sfx:play("heal")
		self:effect("veil", hero, 1.0, { scale = 1.4 })
		local chest = array(self:chest(hero, 1.0))
		ring({ chest[1], 0.15, chest[3] }, 0.3, 1.6, 0.14, TEAL, 0.6, true)
		glow(chest, 2.0, TEAL, 0.5, 0.6)
		if e.amount > 0 then
			self:number(hero, e.amount, "heal")
		end
	end

	-- a blow has landed, on either
	function Stage.damage(self, e)
		local rally = math.min(5, e.rally or 0)
		local id = e.skill and self.battle.D.skills[e.skill].id
		local mine = e.target == "player"
		local f = mine and self.hero or self.foe
		local chest = array(self:chest(f, 1.1))
		local heavy = e.heavy or (id == "lightning") or (id == "fire") or rally >= 3
		local big = heavy or e.top
		if id == "fire" then
			self.fx:play("crit_burst", self:chest(f, 1.15), { color = { 1.0, 0.35, 0.0 }, scale = SIZE })
			sparks(chest, 50, 6, EMBER, { gravity = -2, rise = 2, life = 0.9 })
			sparks(chest, 26, 8, FIRE, { life = 0.6 })
			glow(chest, 3.2, FIRE, 0.8, 0.45)
			self.sfx:play("blast_blood")
		elseif id == "lightning" then
			for _ = 1, 7 do
				beam({ chest[1] + rand(-1.2, 1.2), chest[2] + 4, chest[3] + rand(-1.2, 1.2) }, chest, rand(0.08, 0.2),
					math.random() < 0.5 and WHITE or COLD, 1, rand(0.12, 0.35), 0.7)
			end
			ring(chest, 0.4, 3.4, 0.25, COLD, 0.35)
			self.fx:screen("flash", 0.6, 0.12, { 0.8, 0.9, 1.0 })
			self.sfx:play("beam_blast")
			self.sfx:play("starfall", { volume = 0.8 })
		elseif id == "drain" then
			local to = array(self:chest(mine and self.foe or self.hero, 1.1))
			beam(chest, to, 0.35, CRIMSON, 1, 0.6, 0.2)
			beam(chest, to, 0.12, ROSE, 1, 0.75, 0.45)
			sparks(chest, 20, 4, CRIMSON, { add = 0.6 })
			self.sfx:play("blast_shadow")
		else
			glow(chest, 1.3 + 0.3 * rally, mine and ROSE or AMBER, 0.8, 0.2)
			ring(chest, 0.3, 1.3 + 0.45 * rally, 0.14, mine and ROSE or GOLD, 0.25)
			sparks(chest, 10 + 7 * rally, 6 + rally, mine and ROSE or AMBER)
		end
		if mine then
			RaidInput:rumble(heavy and 0.8 or 0.45, 0.3, heavy and 0.28 or 0.16)
			self.sfx:hurt("hurt", e.amount, e.maxHp)
			if spaced(self, "struck", 0.12) then
				self.sfx:play(heavy and "hit_heavy" or "hit_light")
				self:effect("impact", f, 1.15)
				self:recoil(f, (heavy and 0.4 or 0.22) + 0.05 * rally, heavy)
			end
			self:number(f, e.amount, { color = bolt(self, e) and BOLT or P.rose, size = 0.85 + 0.04 * rally + (e.top and 0.15 or 0),
				tag = e.top and "ETHEREAL!" or (rally > 0 and ("RALLY x" .. rally) or (e.heavy and "HEAVY" or "DAMAGE")) })
			if e.top then
				self.ui:real().hurt = 1
			end
			return
		end
		local enemy = self.battle.enemies[1].id
		self.sfx:hurt(CRIES[enemy] or ("hurt_" .. enemy), e.amount, e.maxHp)
		if spaced(self, "landed", 0.1) then
			self.sfx:play(big and "crit" or "hit_light")
			self:effect(big and "crit_burst" or "impact", f, 1.15)
			self:effect("slash", f, 1.2, { dir = { x = self.fx_, y = 0, z = self.fz_ } })
			self:recoil(f, (big and 0.5 or 0.25) + 0.04 * rally, big)
		end
		local tag = (e.top and "ETHEREAL!") or (id and self.battle.D.skills[e.skill].name:upper() .. "!")
			or (rally > 1 and ("RALLY x" .. rally)) or nil
		self:number(f, e.amount, { color = bolt(self, e) and BOLT or ((e.top or big) and P.amber or P.text),
			size = 0.7 + 0.05 * rally + (id and 0.15 or 0) + (e.top and 0.2 or 0), tag = tag })
		if e.top then
			local ui = self.ui:real()
			ui.flash = math.max(ui.flash, 0.6)
		end
	end

	-- what a blow met or landed throws is drawn at the chosen size
	for _, name in ipairs({ "parried", "bounced", "damage", "absorbed", "warded", "mended", "fired", "charged" }) do
		local handler = Stage[name]
		Stage[name] = function(self, e)
			SIZE = self.rally.config.hit or 1
			handler(self, e)
			SIZE = 1
		end
	end

	return Stage
end
