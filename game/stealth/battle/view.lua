-- Plays a battle on stage: feeds time and presses to rules.lua and turns its events into camera
-- shots, character motion, hit-stop, slow motion and calls to the UI, sound and effect modules.
local folder = "game/stealth/battle/"
local Rules = dofile(folder .. "rules.lua")
local Data = dofile(folder .. "data.lua")
local Anim = dofile("game/stealth/scripts/anim.lua")
local Locomotion = dofile("game/stealth/scripts/locomotion.lua")
local Beats = dofile(folder .. "beats.lua")
local Arenas = dofile(folder .. "arenas.lua")
local RhythmView = dofile(folder .. "rhythm_view.lua")
local HypeView = dofile(folder .. "hype_view.lua")
Beats.register(dofile(folder .. "clips_fight.lua"))
local Stage = dofile(folder .. "stage.lua")
local Entrance = dofile(folder .. "entrance.lua")
local Victory = dofile(folder .. "victory.lua")
local DuelView = dofile(folder .. "duel_view.lua")
local EtherView = dofile(folder .. "ether_view.lua")
local RallyView = dofile(folder .. "rally_view.lua")

local DESCRIPTIONS = {
	strike = "Steel. A hit gains 1 AP.",
	umbral_fang = "Shadow. Heavy Break.",
	veil = "Heal. Wider guard next attack.",
	snuff = "Void. The target loses a turn.",
	blood_thorn = "Blood. Two hits.",
	eclipse = "Finisher on a Broken enemy.",
}
-- Skills thrown from where the player stands
local RANGED = { umbral_fang = true, snuff = true, blood_thorn = true }
-- What a skill's blow sounds like, and each beat of an enemy's attack whether it lands or not
local BLASTS = { umbral_fang = "blast_shadow", blood_thorn = "blast_blood" }
local IMPACTS = {
	ward_slam = "stone_slam", ward_pulse = "ward_blast", ward_nova = "ward_blast", starfall = "starfall",
	quick_pair = "magic_bolt", late_pair = "magic_bolt", rhythm = "magic_bolt", hex_volley = "magic_bolt",
	mind_shards = "magic_bolt", lamp_lance = "beam_blast", diamond_ray = "beam_blast",
}
-- Enemies whose cry has another name than their id. Without a sound of that name they take hits in silence
local CRIES = { waking_ward = "hurt_ward", caster = "hurt_caster" }

local APART = 3.6 -- metres between the fighters
-- the rally stands them this far apart (metres), to fill both sides of the picture
local RALLY_APART = 5.4
local REACH = 1.15 -- how close a melee blow lands
local FOV = 0.9

local View = {}
View.__index = View

local function vec(x, y, z)
	return RTX.Vector3.new(x, y, z)
end

local function lerp(a, b, t)
	return a + (b - a) * t
end

local function clamp01(x)
	return math.max(0, math.min(1, x))
end

local EASE = {
	out = function(t) return 1 - (1 - t) ^ 3 end,
	into = function(t) return t * t * t end,
	smooth = function(t) return t * t * (3 - 2 * t) end,
}

-- Tall enemies --------------------------------------------------------------

-- Height of each character model in its own units (the Y extent of its mesh), times the entity's
-- scale gives metres. The camera makes room for whatever an enemy has above NORMAL.
local MODEL_HEIGHT = { castle_guard = 210, paladin = 172.5, nightshade = 232.5, vampire = 210, ganfaul = 211,
	warrok = 238 }
local NORMAL = 2.0 -- metres a shot holds without being changed
local HEADROOM = 0.78 -- where the top of a head may reach, from the middle (0) to the frame's edge (1)

local function heightOf(f)
	local ok, height = pcall(function()
		local path = f.model.animatedModel:getAnimatedResourceFile():getPath()
		return MODEL_HEIGHT[path:match("([%w_]+)%.fbx$")] * f.model.transform:getScale().y
	end)
	return ok and height or NORMAL * f.scale / 0.9
end

-- Fighters ------------------------------------------------------------------

-- root carries the position, model the facing and leaning. A warden's lantern hangs on the root,
-- so for them the facing goes on the root instead.
local function fighter(spec, x, z, yaw)
	return {
		name = spec.name, root = spec.root, model = spec.model, yawOnRoot = spec.yawOnRoot,
		x = x, z = z, yaw = yaw, scale = spec.scale or 0.9,
		ox = 0, oz = 0, y = 0, pitch = 0, punch = 0, shudder = 0, down = false,
	}
end

-- the fight's key light, which jumps with the drums
local KEY_LIGHT = 5.5

function View:place(f)
	local x, z = f.x + f.ox, f.z + f.oz
	f.root.transform:setPosition(vec(x, 0, z))
	local offset = self.config.modelYawOffset
	if f.yawOnRoot then
		f.root.transform:setRotation(f.yaw, 0, 0)
		f.model.transform:setRotation(offset, f.pitch + f.punch + (f.beat or 0), 0)
	else
		f.root.transform:setRotation(0, 0, 0)
		f.model.transform:setRotation(f.yaw + offset, f.pitch + f.punch + (f.beat or 0), 0)
	end
	self:lookAt(f)
	local jitter = f.shudder * 0.07 * math.sin(self.realClock * 95)
	f.model.transform:setPosition(vec(jitter, f.y - (f.dip or 0), 0))
end

-- Fighters keep their eyes on each other
function View:lookAt(f)
	local other = f == self.hero and self.foe or self.hero
	if not other then
		return
	end
	if f.down or other.down then
		f.model.animatedModel:clearLookTarget()
	else
		f.model.animatedModel:setLookTarget(vec(other.x + other.ox, 1.45 * other.scale, other.z + other.oz))
	end
end

-- The striking hand goes for the other's chest, `lead` seconds from now
function View:reach(f, lead)
	local other = f == self.hero and self.foe or self.hero
	self:after(math.max(0, lead - 0.3), function()
		local chest = vec(other.x + other.ox, 1.2 * other.scale + other.y, other.z + other.oz)
		f.model.animatedModel:reachFor(chest, 0.6, math.min(0.3, math.max(lead, 0.05)), 0.3)
	end)
end

local function stance(f, fade)
	f.down = false
	Locomotion.stance(f.model, f.isPlayer, fade)
end

-- Scheduling: tweens and timers run on stage time, which hit-stop and slow motion bend

function View:after(seconds, fn)
	-- in rhythm combat a stage which a hit-stop has held back catches up, so deadlines allow for it
	self.timers[#self.timers + 1] = { at = self.stage + seconds + (self.lag or 0), fn = fn }
end

-- channel: tweens on the same channel of the same fighter replace each other
function View:tween(f, channel, seconds, ease, fn)
	self.owners[f.name .. channel] = nil
	self.tweens[f.name .. channel] = { start = self.stage, seconds = math.max(seconds, 0.001), ease = EASE[ease], fn = fn }
end

-- Moves a fighter's offset from its home spot
function View:slide(f, ox, oz, seconds, ease)
	local fx, fz = f.ox, f.oz
	self:tween(f, "slide", seconds, ease or "out", function(t)
		f.ox, f.oz = lerp(fx, ox, t), lerp(fz, oz, t)
	end)
end

function View:hop(f, height, seconds)
	self:tween(f, "hop", seconds, "smooth", function(_, raw)
		f.y = height * math.sin(math.pi * raw)
	end)
end

-- A quick lean which springs back. Positive leans back.
function View:lean(f, angle, seconds)
	self:tween(f, "lean", seconds, "out", function(_, raw)
		f.punch = angle * math.sin(math.pi * math.min(1, raw))
	end)
end

function View:runTimers()
	local due = {}
	for i = #self.timers, 1, -1 do
		if self.timers[i].at <= self.stage then
			table.insert(due, 1, table.remove(self.timers, i))
		end
	end
	for _, timer in ipairs(due) do
		timer.fn()
	end
	for key, tween in pairs(self.tweens) do
		local raw = clamp01((self.stage - tween.start) / tween.seconds)
		tween.fn(tween.ease(raw), raw)
		if raw >= 1 and self.tweens[key] == tween then
			self.tweens[key] = nil
		end
	end
end

function View:stance(f, fade)
	stance(f, fade)
end

-- Sequences -----------------------------------------------------------------

-- The choreography of a moment of the fight is the sequence of that name. false: there is no such
-- file yet, and the caller stages it itself.
function View:beat(name, params)
	params.view = self
	local sequence = Beats.play(name, params)
	if not sequence then
		return false
	end
	-- Its first clips have run, so this frame's time must not be added to it
	self.sequences[#self.sequences + 1] = { sequence = sequence, fresh = true }
	return true
end

function View:runSequences(step)
	local i = 1
	while i <= #self.sequences do
		local entry = self.sequences[i]
		local running = true
		if entry.fresh then
			entry.fresh = false
		else
			running = entry.sequence:update(step)
		end
		if running then
			i = i + 1
		else
			table.remove(self.sequences, i)
		end
	end
end

function View:stopSequences()
	for _, entry in ipairs(self.sequences) do
		entry.sequence:stop()
	end
	self.sequences = {}
end

-- Arena ---------------------------------------------------------------------

local FACES = { n = { 0, -1 }, s = { 0, 1 }, e = { 1, 0 }, w = { -1, 0 } }

-- The spot from arenas.lua which belongs to where the fight started (x, z)
local function pickArena(World, list, x, z, boss, stage)
	-- a boss with a stage of its own is fought there
	local spot = boss and (stage or list.boss)
	if not spot then
		local best
		for _, other in ipairs(list) do
			local dx, dz = other.x - x, other.z - z
			local score = math.sqrt(dx * dx + dz * dz)
			-- not one the other side of a wall, if there is one this side
			if World.raycast(x, 1.6, z, other.x, 1.6, other.z) then
				score = score + 8
			end
			if not best or score < best then
				spot, best = other, score
			end
		end
	end
	local fx, fz = FACES[spot.face][1], FACES[spot.face][2]
	return { cx = spot.x, cz = spot.z, fx = fx, fz = fz, yaw = World.yawTo(fx, fz), room = spot.room }
end

-- Instrument duel -----------------------------------------------------------

-- The duel's track is the sound of the fight: once it plays, only the screen's own sounds and the won or
-- lost fight's are added to it, so that nothing is piled on a full mix
local HEARD = { ui_move = true, ui_select = true, ui_back = true, victory = true, defeat = true, body_fall = true }

-- the ether fight's own short ones: a parry let through, and a skill's blow
local ETHER_HEARD = { missed = true, crit = true }

-- a rally fight is heard as it is played: every sound of the stage's, and no music but the song
local function unscored(sfx)
	return setmetatable({
		play = function(_, name, opts)
			return sfx:play(name, opts)
		end,
		hurt = function(_, ...)
			return sfx:hurt(...)
		end,
		key = function(_, ...)
			return sfx:key(...)
		end,
		music = function(_, name)
			return sfx:music((name == "battle" or name == "boss") and "none" or name)
		end,
		track = function()
			return sfx:track()
		end,
		section = function()
			return sfx:section()
		end,
	}, { __index = sfx })
end

local function quieted(view, sfx)
	local function loud()
		local layered = view.duel or view.ether
		return not (layered and layered.playing and not layered.over)
	end
	return setmetatable({
		play = function(_, name, opts)
			if loud() or HEARD[name] or (view.ether and ETHER_HEARD[name]) then
				return sfx:play(name, opts)
			end
		end,
		hurt = function(_, ...)
			return loud() and sfx:hurt(...)
		end,
		music = function(_, name)
			return sfx:music((name == "battle" or name == "boss") and "none" or name)
		end,
		track = function()
			return sfx:track()
		end,
		section = function()
			return sfx:section()
		end,
	}, { __index = sfx })
end

-- Setup ---------------------------------------------------------------------

-- opts: config, World, arenas (the level's name in arenas.lua), player, foe (fighter specs: name, root, model, yawOnRoot, x, z),
-- enemy (id in data.lua), chapter, level, xp, opening, boss, stage (the level's boss stage), stageRoot (its entity),
-- camera (entity), light (entity), guitar (entity),
-- hud, ui, sfx, fx, start {x, y, z, yaw, pitch} of the camera
function View.create(opts)
	local self = setmetatable({
		config = opts.config, World = opts.World, camera = opts.camera, light = opts.light,
		guitar = opts.guitar,
		hud = opts.hud, ui = opts.ui, sfx = opts.sfx, fx = opts.fx, boss = opts.boss,
		timers = {}, tweens = {}, stage = 0, realClock = 0, hitStop = 0, slow = 1, slowLeft = 0,
		trauma = 0, roll = 0, selected = 1, commandAge = 0, shotAge = 0, shotName = "wide",
		side = 1, sequences = {}, owners = {}, Anim = Anim,
	}, View)
	-- the instrument duel (opts.duel, and only where DuelView.available says it can be) has rules, sound and
	-- a HUD of its own; the stage is the same
	self.duel = opts.duel and DuelView.create(opts, Data) or nil
	-- and so has the ether combat (opts.ether, where EtherView.available says it can be)
	self.ether = opts.ether and EtherView.create(opts, Data) or nil
	-- and the rally combat (opts.rally, where RallyView.available says it can be)
	self.rally = opts.rally and RallyView.create(opts, Data) or nil
	if self.rally then
		self.rhythm, self.battle = self.rally, self.rally.battle
		self.ui:compact(RallyView.PANEL)
		self.sfx = unscored(opts.sfx)
		self.hype = HypeView.create(self.ui:real(), self.rally.skin)
			elseif self.ether then
		self.rhythm, self.battle = self.ether, self.ether.battle
		self.ui:compact(EtherView.PANEL)
		self.sfx = quieted(self, opts.sfx)
		-- the same meter; the lanes have the bottom of the screen, so its badge stands higher
		self.hype = HypeView.create(self.ui:real(), self.ether.skin)
			elseif self.duel then
		self.rhythm, self.battle = self.duel, self.duel.battle
		-- the same meter, fed by the duel's run of notes
		self.hype = HypeView.create(self.ui:real(), self.rhythm.ui)
		self.ui:compact(DuelView.PANEL)
		self.sfx = quieted(self, opts.sfx)
	else
		self.rhythm = RhythmView.create(opts)
		self.hype = HypeView.create(self.ui:real(), self.rhythm.ui)
		self.battle = Rules.new(Data, {
			chapter = opts.chapter, enemies = { opts.enemy }, opening = opts.opening,
			level = opts.level, xp = opts.xp, rhythm = self.rhythm.rules,
		})
	end

	local arena = pickArena(opts.World, Arenas[opts.arenas], (opts.player.x + opts.foe.x) / 2,
		(opts.player.z + opts.foe.z) / 2, opts.boss, opts.stageRoot and opts.stage)
	if opts.boss and opts.stage and opts.stageRoot then
		self.set = Stage.create(opts.stageRoot, opts.stage, opts.fx)
	end
	self.arena = arena
	self.fx_, self.fz_ = arena.fx, arena.fz
	local half = APART / 2
	if opts.rally then
		-- further apart, to stand at opposite sides of the picture: as far as there is floor both ways
		half = RALLY_APART / 2
		for _, way in ipairs({ 1, -1 }) do
			local far = RALLY_APART / 2 + 0.8
			local hit = opts.World.raycast(arena.cx, 1, arena.cz, arena.cx + arena.fx * far * way, 1,
				arena.cz + arena.fz * far * way)
			if hit then
				half = math.max(APART / 2, math.min(half, hit.distance - 0.8))
			end
		end
	end
	self.hero = fighter(opts.player, arena.cx - arena.fx * half, arena.cz - arena.fz * half, arena.yaw)
	self.hero.isPlayer = true
	self.foe = fighter(opts.foe, arena.cx + arena.fx * half, arena.cz + arena.fz * half, arena.yaw + math.pi)
	self.foe.model.animatedModel:setVisible(true)
	self.foeHeight = heightOf(self.foe)
	self.tall = math.max(0, self.foeHeight - NORMAL) -- metres over, which the shots make room for
	for _, f in ipairs({ self.hero, self.foe }) do
		stance(f, 0.2)
		self:place(f)
	end

	-- A warm key light from the camera's side
	local rx, rz = -arena.fz, arena.fx
	self.light.transform:setPosition(vec(arena.cx + rx * 2.2, 2.9, arena.cz + rz * 2.2))
	self.light.pointLight:setDiffuseIntensity(KEY_LIGHT)

	self.sfx:music(opts.boss and "boss" or "battle")
	if self.set then
		-- the fight waits while the two are brought to the stage
		-- Ends the HUD's warm-up and tells the game's own HUD a fight is on, as open() would. Left until the
		-- fight opened, the second frame of the entrance stalled for a second longer
		self.ui:show(true)
		self.ui:show(false)
		self.entry = Entrance.create(self, opts)
		self:shot("wide", 30)
	else
		self:open()
	end
	return self
end

-- The fight's screen and first camera
function View:open()
	-- A cut, not a glide: the spot may be the other side of a wall. The battle's wipe covers it.
	local pos, look = self:framing("wide")
	self.cam = { x = lerp(look[1], pos[1], 1.12), y = pos[2] + 0.3, z = lerp(look[3], pos[3], 1.12),
		tx = look[1], ty = look[2], tz = look[3] }
	self.ui:show(true)
	self.shotName = nil
	self:shot("wide", 5)
end

-- While the entrance plays nothing else of the fight moves
function View:enter(dt, input)
	self.realClock, self.stage = self.realClock + dt, self.stage + dt
	local done = self.entry:update(dt, input)
	self.fx:update(dt)
	self:runTimers()
	for _, f in ipairs({ self.hero, self.foe }) do
		self:place(f)
	end
	if done then
		self.entry = nil
		self:open()
		-- the entrance has had its own wipe
		self.ui.wipe = nil
	end
	self:updateCamera(dt)
end

function View:over()
	return self.result
end

-- Camera --------------------------------------------------------------------

-- Where a named shot wants the camera and what it looks at, kept inside the spot's room
function View:framing(name)
	if self.entry then
		return { self.entry.pos[1], self.entry.pos[2], self.entry.pos[3] },
			{ self.entry.look[1], self.entry.look[2], self.entry.look[3] }
	end
	local pos, look = self:shotFraming(name)
	local arena = self.arena
	local rx, rz = -self.fz_, self.fx_
	local over = (pos[1] - arena.cx) * rx + (pos[3] - arena.cz) * rz - (arena.room - 0.3)
	if over > 0 then
		pos[1], pos[3] = pos[1] - rx * over, pos[3] - rz * over
		if name == "wide" or name == "close_up" then
			-- drawn in from the side it would lose a fighter off the edge, so it swings round behind the hero
			local along = (pos[1] - arena.cx) * self.fx_ + (pos[3] - arena.cz) * self.fz_
			local back = math.max(0, along - math.max(-4.4, along - over * 4))
			pos[1], pos[3] = pos[1] - self.fx_ * back, pos[3] - self.fz_ * back
		end
	end
	return pos, look
end

function View:shotFraming(name)
	local hero, foe = self.hero, self.foe
	local fx, fz = self.fx_, self.fz_
	local rx, rz = -fz * self.side, fx * self.side
	local px, pz = hero.x + hero.ox, hero.z + hero.oz
	local ex, ez = foe.x + foe.ox, foe.z + foe.oz
	local mx, mz = (px + ex) / 2, (pz + ez) / 2
	local age = self.shotAge
	local tall = foe.scale / 0.9
	-- the taller the enemy, the lower and further off the camera stands (updateCamera tips it up)
	local e = self.tall or 0

	if name == "over_shoulder" then
		local back, side = 2.7 + 1.1 * e, 1.35 + 0.25 * e
		return { px - fx * back + rx * side, 2.05 - 0.4 * e, pz - fz * back + rz * side },
			{ lerp(px, ex, 0.55) + rx * 0.35, 0.45 * tall, lerp(pz, ez, 0.55) + rz * 0.35 }
	elseif name == "enemy_focus" then
		-- behind the player and a little wide, so both the swing and the dodge read
		local back, side = 2.2 + 1.1 * e, 2.5 + 0.25 * e
		return { px - fx * back + rx * side, 2.0 - 0.4 * e, pz - fz * back + rz * side },
			{ lerp(px, ex, 0.55), 0.8 * tall, lerp(pz, ez, 0.55) }
	elseif name == "close_up" then
		-- both fighters stay well inside the picture: it looks between them, from further off the further apart
		local apart = math.sqrt((ex - px) ^ 2 + (ez - pz) ^ 2)
		local out, back = math.max(3.1, apart * 0.95) + 1.2 * e, 0.9 - age * 0.15 + 0.4 * e
		return { mx + rx * out - fx * back, 1.4 - 0.2 * e, mz + rz * out - fz * back }, { mx, 1.05 * (1 + (tall - 1) * 0.5), mz }
	elseif name == "low_angle" then
		local turn = age * 0.12
		local ahead, side = 1.0 - turn - 0.8 * e, 2.6 + 0.6 * e
		return { px + fx * ahead + rx * side, 0.45, pz + fz * ahead + rz * side },
			{ lerp(px, ex, 0.45), 1.3 * tall, lerp(pz, ez, 0.45) }
	elseif name == "hero" then
		-- victory: circling the winner from the front
		local a = (self.heroAngle or 0) + age * 0.25
		return { px + (fx * math.cos(a) + rx * math.sin(a)) * 2.6, 1.0, pz + (fz * math.cos(a) + rz * math.sin(a)) * 2.6 },
			{ px, 1.15, pz }
	end
	if name == "rally" then
		-- both from the side and in the upper part of the picture, clear of the lanes under them; a long rally
		-- draws the camera in
		local bx, bz = (hero.x + foe.x) / 2, (hero.z + foe.z) / 2
		local apart = math.sqrt((foe.x - hero.x) ^ 2 + (foe.z - hero.z) ^ 2)
		local out = math.max(4.8, apart * 1.5) + 1.5 * e - 0.08 * math.min(5, self.rallyRun or 0)
		return { bx - fz * out, 1.5 - 0.2 * e, bz + fx * out }, { bx, 0.5 * tall, bz }
	end
	if name == "side" then
		-- the instrument duel's phrases: the player on the left, the enemy on the right. From where the two
		-- stand, not where a lunge has them, so that the camera holds still
		local bx, bz = (hero.x + foe.x) / 2, (hero.z + foe.z) / 2
		local apart = math.sqrt((foe.x - hero.x) ^ 2 + (foe.z - hero.z) ^ 2)
		local out = math.max(3.3, apart * 1.2) + 1.5 * e
		return { bx - fz * out, 1.45 - 0.2 * e, bz + fx * out }, { bx, 0.6 * tall, bz }
	end
	-- wide
	local drift = math.sin(self.realClock * 0.25) * 0.5
	local out, back = 5.0 + 1.6 * e, 1.0 + drift + 0.8 * e
	return { mx + rx * out - fx * back, 2.3 - 0.3 * e, mz + rz * out - fz * back }, { mx, 0.95 * tall, mz }
end

-- Tips the shot up until a tall enemy's head is in the picture, as far as the hero's feet allow.
-- It works from where the camera really ended up, so it holds in a tight spot too.
function View:tipUp(pos, look)
	if (self.tall or 0) <= 0 or self.shotName == "hero" then
		return
	end
	local dx, dz = look[1] - pos[1], look[3] - pos[3]
	local flat = math.max(0.01, math.sqrt(dx * dx + dz * dz))
	-- the pitch which puts the height y of a fighter at `at` half frames above the middle
	local function pitchFor(f, y, at)
		local depth = ((f.x + f.ox - pos[1]) * dx + (f.z + f.oz - pos[3]) * dz) / flat
		return math.atan((y - pos[2]) / math.max(0.5, depth)) - at * FOV / 2
	end
	local pitch = math.atan((look[2] - pos[2]) / flat)
	local wanted = math.min(pitchFor(self.foe, self.foeHeight, HEADROOM), pitchFor(self.hero, 0.1, -0.92))
	-- eased in over the first half metre of extra height
	look[2] = pos[2] + flat * math.tan(pitch + math.max(0, wanted - pitch) * math.min(1, self.tall / 0.5))
end

function View:shot(name, speed)
	-- the instrument duel's phrases are all seen from the side, whatever happens in them
	local step = self.duel and not self.ending and self.battle.step
	if step and step.kind ~= "choose" then
		name, speed = "side", 3
	end
	-- the rally is all seen from the side too, its flights crossing the picture
	if self.rally and not self.ending then
		name, speed = "rally", 3
	end
	if name ~= self.shotName then
		self.shotName, self.shotAge = name, 0
	end
	self.shotSpeed = speed or 7
end

-- -1 to 1, one cycle to a cycle of her idle clip (or a whole fraction of a long one). It runs on real
-- time and fades in and out, so neither hit-stop nor the debug toggle jerks the camera.
function View:breath(dt)
	if not self.breathPeriod then
		local ok, seconds = pcall(self.Anim.duration, self.hero.model, "crouchIdle")
		seconds = ok and seconds and seconds > 0.5 and seconds or 4
		self.breathPeriod = seconds / math.max(1, math.floor(seconds / 3.8 + 0.5))
		self.breathPhase, self.breathWeight = 0, 0
	end
	dt = math.min(dt, 0.05)
	-- calmer while something is happening
	local want = 0
	if not PostFx or PostFx.breathe ~= false then
		want = self.battle.phase == "command" and 1 or 0.45
	end
	self.breathWeight = self.breathWeight + (want - self.breathWeight) * (1 - math.exp(-dt * 1.5))
	self.breathPhase = (self.breathPhase + dt / self.breathPeriod) % 1
	return math.sin(self.breathPhase * 2 * math.pi) * self.breathWeight
end

-- Turns the camera, and widens its view when turning is not enough, until the enemy is wholly in the picture
-- (knocked back, with a wall behind the camera, at any window shape). x, y, z, yaw, pitch: where the camera is
-- going; returns the yaw and pitch to use. The correction comes at once and is eased out of
local SIDE_LIMIT, HEAD_LIMIT, FOOT_LIMIT, WIDEST = 0.84, 0.74, -0.92, 1.3
-- the rally keeps both small and above its lanes: the enemy this tall (2 is the whole height of the picture),
-- feet on this line (0 the middle, -1 the bottom), the view as wide as that takes
local RALLY_SPAN, RALLY_FEET, RALLY_WIDEST = 0.55, -0.08, 1.45
function View:keepInView(dt, x, y, z, yaw, pitch)
	local lens = self.camera.camera
	if not self.restFov then
		self.restFov = lens and lens:getFoV() or FOV
		self.fix = { turn = 0, tip = 0, wide = 0 }
	end
	local need = { turn = 0, tip = 0, wide = 0 }
	if (self.rhythm or self.duel) and not self.show and not self.entry and self.shotName ~= "hero" then
		local size = rmlui.contexts["default"].dimensions
		local aspect = size.x / math.max(1, size.y)
		local fx, fz = self.World.forward(yaw)
		local cp, sp = math.cos(pitch), math.sin(pitch)
		-- the angles of a point off the middle of the picture: to the right, and up
		local function angles(px, py, pz)
			local dx, dy, dz = px - x, py - y, pz - z
			local depth = math.max(0.2, dx * fx * cp + dy * sp + dz * fz * cp)
			local right = dx * -fz + dz * fx
			local up = -dx * fx * sp + dy * cp - dz * fz * sp
			return math.atan(right / depth), math.atan(up / depth)
		end
		local left, right, top = math.huge, -math.huge, -math.huge
		local heroLeft, foot = math.huge, math.huge
		for _, f in ipairs({ self.foe, self.hero }) do
			local px, pz = f.x + f.ox, f.z + f.oz
			local tall = f == self.foe and self.foeHeight or 1.6 * f.scale / 0.9
			local half = 0.55 * f.scale / 0.9
			for _, side in ipairs({ -half, half }) do
				local qx, qz = px - fz * side, pz + fx * side
				for _, height in ipairs({ 0.05, tall }) do
					local a, b = angles(qx, height, qz)
					if f == self.foe then
						left, right, top = math.min(left, a), math.max(right, a), math.max(top, b)
						foot = math.min(foot, b)
					else
						heroLeft = math.min(heroLeft, a)
					end
				end
			end
		end
		local base = self.restFov
		local rally = self.rally and self.shotName == "rally"
		if rally then
			local dx, dz = self.foe.x + self.foe.ox - x, self.foe.z + self.foe.oz - z
			local depth = math.max(1, dx * fx + dz * fz)
			base = math.min(RALLY_WIDEST, math.max(base, 2 * math.atan(self.foeHeight / (depth * RALLY_SPAN))))
			need.wide = base - self.restFov
		end
		local tanHalf = math.tan(base / 2)
		local function limit(edge, across)
			return math.atan(edge * tanHalf * across)
		end
		local side = limit(SIDE_LIMIT, aspect)
		-- as little turning as puts the enemy inside
		local turn = right > side and right - side or (left < -side and left + side or 0)
		local widen = 0
		-- the hero stays in too: a wider view where both do not fit
		local span = right - math.min(left, heroLeft)
		if span > 2 * side then
			turn = (right + math.min(left, heroLeft)) / 2
			widen = math.tan(span / 2) / math.tan(side)
		end
		local head, feet = limit(HEAD_LIMIT, 1), limit(FOOT_LIMIT, 1)
		local tip = top > head and top - head or (foot < feet and foot - feet or 0)
		if top - foot > head - feet then
			tip = (top + foot) / 2 - (head + feet) / 2
			widen = math.max(widen, math.tan((top - foot) / 2) / math.tan((head - feet) / 2))
		end
		if rally then
			local _, ground = angles((self.foe.x + self.hero.x) / 2, 0, (self.foe.z + self.hero.z) / 2)
			tip = ground - limit(RALLY_FEET, 1)
			-- the two mirrored about the middle, player left and enemy right, knocked back or not
			local mine = angles(self.hero.x + self.hero.ox, 1, self.hero.z + self.hero.oz)
			local theirs = angles(self.foe.x + self.foe.ox, 1, self.foe.z + self.foe.oz)
			turn = (mine + theirs) / 2
			local half = math.max(right - turn, turn - math.min(left, heroLeft))
			widen = half > side and math.tan(half) / math.tan(side) or 0
		end
		need.turn, need.tip = turn, tip
		if widen > 1 then
			need.wide = math.min(rally and RALLY_WIDEST or WIDEST, 2 * math.atan(tanHalf * widen)) - self.restFov
		end
	end
	local fix = self.fix
	for key, value in pairs(need) do
		local now = fix[key]
		if math.abs(value) > math.abs(now) and value * now >= 0 then
			fix[key] = value
		else
			fix[key] = now + (value - now) * (1 - math.exp(-dt * 3))
		end
	end
	if lens then
		lens:setFoV(self.restFov + math.max(0, fix.wide))
	end
	-- the turn, as a direction: which way yaw grows is the world's business
	local fx, fz = self.World.forward(yaw)
	local c, s = math.cos(fix.turn), math.sin(fix.turn)
	return self.World.yawTo(fx * c - fz * s, fz * c + fx * s), pitch + fix.tip
end

function View:updateCamera(dt)
	self.shotAge = self.shotAge + dt
	local pos, look = self:framing(self.shotName)
	-- Never behind a wall
	local hit = self.World.raycast(look[1], look[2], look[3], pos[1], pos[2], pos[3])
	if hit then
		local dx, dy, dz = pos[1] - look[1], pos[2] - look[2], pos[3] - look[3]
		local length = math.sqrt(dx * dx + dy * dy + dz * dz)
		local keep = math.max(1.2, hit.distance - 0.3) / length
		pos = { look[1] + dx * keep, look[2] + dy * keep, look[3] + dz * keep }
	end
	self:tipUp(pos, look)
	local k = 1 - math.exp(-dt * self.shotSpeed)
	local c = self.cam
	c.x, c.y, c.z = lerp(c.x, pos[1], k), lerp(c.y, pos[2], k), lerp(c.z, pos[3], k)
	c.tx, c.ty, c.tz = lerp(c.tx, look[1], k), lerp(c.ty, look[2], k), lerp(c.tz, look[3], k)

	self.trauma = math.max(0, self.trauma - dt * 1.8)
	self.roll = self.roll * math.exp(-dt * 6)
	local shake = self.trauma * self.trauma
	local t = self.realClock
	local sx = shake * (math.sin(t * 61) + math.sin(t * 37.3)) * 0.14
	local sy = shake * (math.sin(t * 53 + 2) + math.sin(t * 29.1)) * 0.12
	local dx, dy, dz = c.tx - c.x, c.ty - c.y, c.tz - c.z
	local yaw = self.World.yawTo(dx, dz)
	local pitch = math.atan(dy / math.max(0.01, math.sqrt(dx * dx + dz * dz)))
	local x, y, z = c.x + math.cos(yaw) * sx, c.y + sy, c.z - math.sin(yaw) * sx
	-- breathing with her: the camera rises and draws back a little on each breath in
	local rise = self.shotName ~= "side" and self:breath(dt) or 0
	local back = rise * 0.022
	x, y, z = x - self.World.forward(yaw) * back, y + rise * 0.018, z - select(2, self.World.forward(yaw)) * back
	pitch = pitch - rise * 0.0025
	yaw, pitch = self:keepInView(dt, x, y, z, yaw, pitch)
	self.camera.transform:setPosition(vec(x, y, z))
	self.camera.transform:setRotation(yaw + shake * 0.03 * math.sin(t * 47), pitch + shake * 0.03 * math.sin(t * 71),
		self.roll + shake * 0.05 * math.sin(t * 43))
	self.view = { x = x, y = y, z = z, yaw = yaw, pitch = pitch }
end

-- Screen position (0..1) of a point, for damage numbers
function View:project(x, y, z)
	if RTX.VFX then
		local u, v = RTX.VFX.Project(x, y, z)
		if u then
			return clamp01(u), clamp01(v)
		end
		return 0.5, 0.5
	end
	local v = self.view
	if not v then
		return 0.5, 0.5
	end
	local dx, dy, dz = x - v.x, y - v.y, z - v.z
	local fx, fz = self.World.forward(v.yaw)
	local cp, sp = math.cos(v.pitch), math.sin(v.pitch)
	local depth = dx * fx * cp + dy * sp + dz * fz * cp
	local right = dx * -fz + dz * fx
	local up = -dx * fx * sp + dy * cp - dz * fz * sp
	if depth < 0.1 then
		return 0.5, 0.5
	end
	local half = math.tan(FOV / 2) * depth
	return clamp01(0.5 + right / (half * 16 / 9) / 2), clamp01(0.5 - up / half / 2)
end

-- Feedback ------------------------------------------------------------------

function View:chest(f, height)
	return { x = f.x + f.ox, y = (height or 1.1) * f.scale / 0.9, z = f.z + f.oz }
end

-- A point moved to the right of the picture, so that an attack's effects leave the enemy to be seen
function View:aside(point, metres)
	local yaw = self.view and self.view.yaw or self.hero.yaw
	local fx, fz = self.World.forward(yaw)
	local d = metres or 0.9
	return { x = point.x - fz * d, y = point.y, z = point.z + fx * d }
end

function View:effect(name, f, height, opts)
	self.fx:play(name, self:chest(f, height), opts)
end

function View:number(f, amount, kind)
	local x, y = self:project(f.x + f.ox, 1.75 * f.scale / 0.9, f.z + f.oz)
	self.ui:damage(amount, x, y, kind)
end

function View:impulse(shake, stop)
	self.trauma = math.min(1, self.trauma + (shake or 0))
	self.roll = self.roll + (shake or 0) * 0.05 * (self.trauma > 0.6 and 1 or -1)
	self.hitStop = math.max(self.hitStop, stop or 0)
end

-- Knocks a fighter away from its opponent
function View:recoil(f, distance, heavy)
	local sign = f.isPlayer and -1 or 1
	local ox, oz = self.fx_ * distance * sign, self.fz_ * distance * sign
	local backX, backZ = f.ox, f.oz
	f.shudder = heavy and 1.0 or 0.6
	self:slide(f, backX + ox, backZ + oz, 0.12, "out")
	self:lean(f, heavy and 0.5 or 0.28, heavy and 0.6 or 0.35)
	if Anim.has("hit") and not f.down then
		Anim.once(f.model, "hit", 0.06, 1.6)
	end
	self:after(0.35, function()
		if not f.down then
			self:slide(f, backX, backZ, 0.3, "smooth")
			stance(f, 0.3)
		end
	end)
end

function View:knockDown(f)
	f.down = true
	if Anim.has("fall") then
		Anim.once(f.model, "fall", 0.12, 1.8)
	else
		self:tween(f, "fall", 0.45, "into", function(t)
			f.pitch = (math.pi / 2) * t * 0.95
			f.y = 0.12 * t
		end)
	end
end

function View:getUp(f)
	if f.down then
		f.down = false
		self:tween(f, "fall", 0.6, "smooth", function(t)
			f.pitch, f.y = f.pitch * (1 - t), f.y * (1 - t)
		end)
		stance(f, 0.7)
	end
end

-- Offset which puts an attacker REACH away from its target's home
function View:reachOffset(f)
	local sign = f.isPlayer and 1 or -1
	local distance = APART - REACH * (self.foe.scale / 0.9)
	return self.fx_ * distance * sign, self.fz_ * distance * sign
end

function View:goHome(f, seconds)
	Locomotion.advance(f.model, "walk", -1.3, 0.15)
	self:slide(f, 0, 0, seconds or 0.45, "smooth")
	self:hop(f, 0.25, seconds or 0.45)
	self:after(seconds or 0.45, function()
		if not f.down then
			stance(f, 0.25)
		end
	end)
end

-- Runs in so that the blow lands after `lead` seconds
-- The hero's voice as she attacks: every grunt goes through here. "impact" is the seconds from now to the
-- blow. Dodging and parrying are silent
local COUNTER_THROW = 0.2 -- seconds into the counter at which her blow is thrown
function View:grunt(move, impact)
	local name, at = "attack_light", impact - 0.4 -- a blade blow, with its swing
	if move == "eclipse" then
		name, at = "attack_heavy", impact - 0.8 -- at the leap
	elseif move == "counter" then
		name, at = "attack_heavy", COUNTER_THROW
	elseif move == "veil" then
		name, at = "spell_cast", 0
	elseif RANGED[move] then
		name, at = "spell_cast", impact - 0.35 -- just before the bolt leaves her
	end
	self:after(math.max(0, at), function()
		self.sfx:play(name)
	end)
end

function View:lunge(f, lead, windup)
	local ox, oz = self:reachOffset(f)
	local travel = math.min(0.32, lead)
	self:after(lead - travel, function()
		Locomotion.advance(f.model, "run", 1.4, 0.08)
		self:slide(f, ox, oz, travel, "into")
	end)
	-- the strike itself, timed so its contact is the impact
	local clip = windup or "attack"
	local swing = math.min(0.4, lead)
	if Anim.has(clip) then
		self:strikeAt(f, clip, lead, 0.1)
	end
	self:after(lead - swing, function()
		if not Anim.has(clip) then
			Anim.once(f.model, "jump", 0.08, 1.5)
			self:hop(f, 0.45, swing + 0.1)
		end
		self.sfx:play("swing")
	end)
	self:after(lead - 0.09, function()
		self:lean(f, -0.55, 0.32)
	end)
end

-- The blow of a clip lands `lead` seconds from now, at an unhurried pace (scripts/anim.lua)
function View:strikeAt(f, clip, lead, fade, contact)
	local delay, speed, start = self.Anim.timing(f.model, clip, lead, contact)
	local function swing()
		if not f.down then
			self.Anim.strike(f.model, clip, fade, speed, start)
		end
	end
	if delay > 0.01 then
		self:after(delay, swing)
	else
		swing()
	end
end

-- Events --------------------------------------------------------------------

local Handlers = {}

function Handlers.intro(self, e)
	if e.splash then
		local ambush = e.opening == "ambush"
		if self:beat(ambush and "intro_ambush" or "intro_spotted", { splash = e.splash }) then
			return
		end
		self.ui:splash(e.splash, e.opening)
		self.sfx:play(ambush and "ambush" or "alert")
		self:effect("ambush", ambush and self.foe or self.hero, 1.0)
		self:impulse(0.6, 0)
	elseif self.boss then
		local name = self.battle.enemies[1].name
		if self:beat("intro_boss", { name = name }) then
			return
		end
		self.ui:splash(name, "boss")
		self.sfx:play("alert")
		self:effect("aura", self.foe, 0.1)
		self:impulse(0.4, 0)
		self:shot("low_angle", 3)
	end
end

function Handlers.turn(self, e)
	local name = e.who == "player" and "Your turn" or self.battle.enemies[e.who].name
	if self:beat("turn", { name = name, camera = e.camera }) then
		return
	end
	self.ui:turn(name)
	self:shot(e.camera, 5)
	for _, f in ipairs({ self.hero, self.foe }) do
		if not f.down then
			stance(f, 0.35)
		end
	end
end

function Handlers.command(self, e)
	self.menuOpen = true
	self.commandAge = 0
	self:shot(e.camera, 6)
	local options = self.battle:options()
	if not options[self.selected] or not options[self.selected].enabled then
		self.selected = 1
	end
end

function Handlers.action(self, e)
	self.menuOpen = false
	self.ui:menu(nil)
	local lead = e.impactAt - self.battle.clock
	self.actionInfo = e
	self:grunt(e.action, lead)
	if e.target ~= "player" and not RANGED[e.action] then
		self:reach(self.hero, lead)
	end
	-- a move with more than one blow swings again, to connect on each of their beats
	for i = 2, e.impacts and #e.impacts or 1 do
		-- begun once the first blow's hit-stop is over, and timed from the battle's clock then
		self:after(lead + e.impacts[i - 1] - e.impacts[1] + 0.15, function()
			local left = e.impacts[i] - self.battle.clock
			if not RANGED[e.action] then
				self:strikeAt(self.hero, "attack", left, 0.05)
				self.sfx:play("swing")
				return
			end
			self:strikeAt(self.hero, "cast", left, 0.1, 0.6)
			self:after(left - 0.3, function()
				self.sfx:play("spell")
				local from, to = self:chest(self.hero), self:chest(self.foe)
				self.fx:play("spell_fang", to, { from = from, impactAt = 0.3,
					dir = { x = to.x - from.x, y = 0, z = to.z - from.z } })
			end)
		end)
	end
	local beat = (e.target == "player" and "skill_veil") or (RANGED[e.action] and "skill_ranged")
		or (e.finisher and "skill_eclipse") or (e.action == "ambush" and "skill_ambush") or "skill_strike"
	if self:beat(beat, { name = e.name, camera = e.camera, impact = lead, ["end"] = e.duration,
		spell = e.action == "snuff" and "snuff_smoke" or "spell_fang" }) then
		return
	end
	self.ui:splash(e.name, "skill")
	self:shot(e.camera, 8)
	local hero, foe = self.hero, self.foe
	if e.target == "player" then
		Anim.once(hero.model, "cast", 0.2, 1)
		self.sfx:play("spell")
		self:effect("veil", hero, 0.9)
		self:hop(hero, 0.2, lead)
	elseif RANGED[e.action] then
		self:strikeAt(hero, "cast", lead, 0.2, 0.6)
		self:effect("aura", hero, 0.2, { color = { 0.6, 0.2, 1.0 } })
		self:lean(hero, 0.25, lead)
		self:after(lead - 0.3, function()
			self:lean(hero, -0.45, 0.4)
			self.sfx:play("spell")
			local from, to = self:chest(hero), self:chest(foe)
			self.fx:play(e.action == "snuff" and "snuff_smoke" or "spell_fang", to,
				{ from = from, impactAt = 0.3, dir = { x = to.x - from.x, y = 0, z = to.z - from.z } })
		end)
		self:after(e.duration - 0.3, function()
			stance(hero, 0.3)
		end)
	else
		if e.finisher then
			-- the blast lands with the blow (it peaks about half a second in)
			self:after(lead - 0.45, function()
				self.sfx:play("eclipse")
			end)
			self:effect("eclipse", foe, 1.6, { impactAt = lead })
			self:effect("aura", hero, 0.2, { color = { 1.0, 0.15, 0.2 } })
			self:after(lead - 0.8, function()
				self:hop(hero, 1.6, 0.95)
			end)
		end
		self:lunge(hero, lead, (e.finisher and "heavy") or (e.action == "ambush" and "assassinate") or "attack")
		self:after(e.duration - 0.45, function()
			self:goHome(hero, 0.45)
		end)
	end
end

function Handlers.attack(self, e)
	self.enemyAction = e
	e.heavy = e.hits == 1
	-- a spell is cast from where the enemy stands: it never closes in
	if e.magic then
		self.ui:splash(e.name, "enemy")
		self:shot(e.camera, 5)
		return
	end
	if self:beat("enemy_attack", { name = e.name, camera = e.camera, ["end"] = e.duration }) then
		return
	end
	self.ui:splash(e.name, "enemy")
	self:shot(e.camera, 5)
	local foe = self.foe
	local ox, oz = self:reachOffset(foe)
	-- closes in during the first wind-up
	Locomotion.advance(foe.model, "walk", 1.6, 0.2)
	self:slide(foe, ox * 0.75, oz * 0.75, 0.55, "smooth")
	self:after(0.55, function()
		stance(foe, 0.2)
	end)
	self:after(e.duration, function()
		self:goHome(foe, 0.4)
	end)
end

-- One gesture of a spell: gathered in the enemy's hands, then thrown across to land as its notes do.
-- The gestures differ in turn: a raised cast, a wide sweep, a crouched thrust
local GESTURES = {
	{ lean = -0.35, hop = 0.45, color = { 0.6, 0.2, 1.0 }, spell = "spell_fang" },
	{ lean = 0.4, hop = 0, color = { 1.0, 0.45, 0.1 }, spell = "snuff_smoke" },
	{ lean = -0.55, hop = 0.15, color = { 0.4, 0.72, 1.0 }, spell = "spell_fang" },
}

function View:cast(hit, lead)
	local foe, hero = self.foe, self.hero
	local gesture = GESTURES[(hit - 1) % #GESTURES + 1]
	if Anim.has("cast") then
		self:strikeAt(foe, "cast", lead, 0.12, 0.6)
	end
	self:effect("aura", foe, 1.5, { color = gesture.color, scale = 0.7 })
	self:lean(foe, gesture.lean, math.max(lead - 0.1, 0.05))
	if gesture.hop > 0 then
		self:hop(foe, gesture.hop, math.max(lead, 0.3))
	end
	self:after(lead - 0.3, function()
		self:lean(foe, -gesture.lean * 0.6, 0.35)
		self.sfx:play("spell")
		local from, to = self:chest(foe), self:chest(hero)
		self.fx:play(gesture.spell, to, { from = from, impactAt = 0.3,
			dir = { x = to.x - from.x, y = 0, z = to.z - from.z } })
	end)
end

function Handlers.tell(self, e)
	local lead = e.impactAt - self.battle.clock
	local foe = self.foe
	local impact = IMPACTS[self.enemyAction.attack]
	if impact then
		self:after(lead, function()
			self.sfx:play(impact)
		end)
	end
	if self.enemyAction.magic then
		return self:cast(e.hit, lead)
	end
	self:reach(foe, lead)
	local swoosh = (self.enemyAction.heavy and not impact) and "enemy_heavy" or "swing"
	if self:beat("enemy_tell", { impact = lead, swoosh = swoosh, windEnd = math.max(lead - 0.12, 0.05),
		clip = (self.enemyAction.heavy and Anim.has("heavy")) and "heavy" or "attack" }) then
		return
	end
	self:effect("aura", foe, 1.6, { color = { 1.0, 0.45, 0.1 }, scale = 0.6 })
	-- wind up: lean back, then throw the whole body forward onto the impact
	self:tween(foe, "lean", math.max(lead - 0.12, 0.05), "out", function(t)
		foe.punch = 0.35 * t
	end)
	local ox, oz = self:reachOffset(foe)
	local clip = (self.enemyAction.heavy and Anim.has("heavy")) and "heavy" or "attack"
	if Anim.has(clip) then
		self:strikeAt(foe, clip, lead, 0.08)
	end
	self:after(lead - 0.3, function()
		self.sfx:play(swoosh)
		if not Anim.has(clip) then
			Anim.once(foe.model, "jump", 0.1, 1.6)
		end
	end)
	self:after(lead - 0.12, function()
		self:slide(foe, ox * 1.12, oz * 1.12, 0.12, "into")
		self:lean(foe, -0.6, 0.3)
		self.fx:play("slash", self:aside(self:chest(self.hero, 1.2)), { color = { 0.4, 1.0, 0.7 } })
	end)
	self:after(lead + 0.18, function()
		self:slide(foe, ox * 0.75, oz * 0.75, 0.2, "smooth")
		if not foe.down then
			stance(foe, 0.2)
		end
	end)
end

-- A free swing while the fight waits for the drums (rules.lua): the enemy steps in, draws back and strikes, the
-- same way every time, so that it can be read
function Handlers.swing(self, e)
	local lead = math.max(0.3, e.contactAt - self.battle.clock)
	local foe = self.foe
	local ox, oz = self:reachOffset(foe)
	Locomotion.advance(foe.model, "walk", 1.6, 0.15)
	self:slide(foe, ox * 0.75, oz * 0.75, lead * 0.5, "smooth")
	self:after(lead * 0.5, function()
		stance(foe, 0.15)
	end)
	self:reach(foe, lead)
	self:effect("aura", foe, 1.6, { color = { 1.0, 0.45, 0.1 }, scale = 0.6 })
	self:tween(foe, "lean", lead - 0.12, "out", function(t)
		foe.punch = 0.35 * t
	end)
	if Anim.has("attack") then
		self:strikeAt(foe, "attack", lead, 0.08)
	end
	self:after(lead - 0.3, function()
		self.sfx:play("enemy_heavy")
		if not Anim.has("attack") then
			Anim.once(foe.model, "jump", 0.1, 1.6)
		end
	end)
	self:after(lead - 0.12, function()
		self:slide(foe, ox * 1.12, oz * 1.12, 0.12, "into")
		self:lean(foe, -0.6, 0.3)
		self.fx:play("slash", self:aside(self:chest(self.hero, 1.2)), { color = { 1.0, 0.45, 0.1 } })
	end)
	self:after(lead + 0.2, function()
		self:goHome(foe, 0.35)
	end)
end

function Handlers.feint(self, e)
	local lead = math.max(0.1, e.at - self.battle.clock)
	local foe = self.foe
	if self:beat("enemy_feint", { impact = lead }) then
		return
	end
	self:tween(foe, "lean", lead, "into", function(t)
		foe.punch = -0.3 * t
	end)
	self:after(lead, function()
		self:lean(foe, -0.3, 0.001)
		foe.punch = 0
		self:lean(foe, 0.2, 0.25)
	end)
end

function Handlers.press(self, e)
	local hero = self.hero
	if e.kind == "attack" then
		if self:beat("press_attack", { good = e.result == "good" }) then
			return
		end
		-- (a miss is heard at the press: rhythm_view.lua)
		if e.result == "good" then
			self.sfx:play("perfect")
		end
	-- quick keys come faster than the body can answer each
	elseif self.realClock - (self.defended or -1) < 0.3 then
		return
	elseif e.kind == "dodge" then
		self.defended = self.realClock
		-- the hop shows the press itself, good or not
		self.dodgeSide = -(self.dodgeSide or 1)
		if self:beat("press_dodge", { side = self.dodgeSide }) then
			return
		end
		self.sfx:play("dodge")
		local rx, rz = -self.fz_ * self.side, self.fx_ * self.side
		local out = 0.75 * self.dodgeSide
		self:slide(hero, rx * out - self.fx_ * 0.55, rz * out - self.fz_ * 0.55, 0.14, "out")
		self:hop(hero, 0.35, 0.36)
		Anim.once(hero.model, "dodge", 0.06, 1.8)
		self:effect("dodge_trail", hero, 0.8, { dir = { x = rx * out, y = 0, z = rz * out } })
		self:after(0.42, function()
			self:slide(hero, 0, 0, 0.22, "smooth")
			stance(hero, 0.2)
		end)
	elseif e.kind == "parry" then
		self.defended = self.realClock
		if self:beat("press_parry", {}) then
			return
		end
		self.sfx:play("swing")
		if Anim.has("parry") then
			Anim.once(hero.model, "parry", 0.05, 2)
		end
		self:slide(hero, self.fx_ * 0.35, self.fz_ * 0.35, 0.07, "out")
		self:lean(hero, -0.3, 0.22)
		self:after(0.25, function()
			self:slide(hero, 0, 0, 0.2, "smooth")
			stance(hero, 0.2)
		end)
	end
end

-- A mouse note met: the parry's clash, or the click which lands the player's blow. The picture stops for an
-- instant and jolts; the notes run on the music's time and are not held
function Handlers.note(self, e)
	if e.key ~= "parry" or e.grade == "miss" then
		return
	end
	local perfect = e.grade == "perfect"
	local heat = e.hype and (e.hype.level - 1) / 7 or 0
	local hero, foe = self.hero, self.foe
	local share = self.battle.phase == "enemy" and 0.45 or 1 -- the clash is between them
	self:impulse(0, (perfect and 0.07 or 0.035) + 0.02 * heat)
	foe.shudder = math.max(foe.shudder, perfect and 0.8 or 0.4)
	self.fx:play("note_hit", { x = lerp(hero.x + hero.ox, foe.x + foe.ox, share), y = 1.2,
		z = lerp(hero.z + hero.oz, foe.z + foe.oz, share) }, { perfect = perfect, heat = heat })
end

-- the strings say PARRY, DODGE or HIT; nothing more is slammed on the screen
function Handlers.dodge()
end

function Handlers.parry(self, e)
	if self:beat("parry", {}) then
		return
	end
	self.sfx:play("parry")
	local hero, foe = self.hero, self.foe
	self.fx:play("parry_spark", self:aside({ x = lerp(hero.x + hero.ox, foe.x + foe.ox, 0.4), y = 1.25,
		z = lerp(hero.z + hero.oz, foe.z + foe.oz, 0.4) }))
	foe.shudder = 0.8
	self:lean(foe, 0.45, 0.35)
	self.roll = 0.04
end

-- The enemy parries a blow of hers
function Handlers.parried(self)
	local hero, foe = self.hero, self.foe
	self.sfx:play("parry")
	if Anim.has("parry") then
		Anim.once(foe.model, "parry", 0.05, 2)
	end
	self.fx:play("parry_spark", self:aside({ x = lerp(hero.x + hero.ox, foe.x + foe.ox, 0.6), y = 1.3,
		z = lerp(hero.z + hero.oz, foe.z + foe.oz, 0.6) }))
	self:number(foe, "PARRY", "miss")
	self:lean(foe, -0.35, 0.3)
	self:lean(hero, 0.45, 0.35)
	self:impulse(0.4, 0.06)
end

function Handlers.counter(self, e)
	-- the rules say which beat it lands on; a previewed counter has none
	local blow = e.impactAt and e.impactAt - self.battle.clock or 0.55
	self:grunt("counter", blow)
	-- she is already swinging: no line being read may hold back what the blow does
	self.blowAt = e.impactAt
	if self:beat("counter", { splash = e.splash, camera = e.camera, impact = blow }) then
		return
	end
	self.ui:splash(e.splash, "counter")
	self:shot(e.camera, 10)
	self.sfx:play("perfect")
	self:reach(self.hero, blow)
	self:lunge(self.hero, blow)
	self:after(1.0, function()
		self:goHome(self.hero, 0.4)
	end)
end

function Handlers.damage(self, e)
	if e.target == "player" then
		local hero = self.hero
		local heavy = e.amount >= 30
		RaidInput:rumble(heavy and 0.8 or 0.4, 0.3, heavy and 0.28 or 0.16)
		self.sfx:hurt("hurt", e.amount, e.maxHp)
		if self:beat("damage_player", { heavy = heavy, sound = heavy and "hit_heavy" or "hit_light",
			knock = 0.35 + e.amount * 0.006, amount = e.amount }) then
			return
		end
		self.sfx:play(heavy and "hit_heavy" or "hit_light")
		self:effect("impact", hero, 1.15)
		self:recoil(hero, 0.35 + e.amount * 0.006, heavy)
		self:number(hero, e.amount, "hurt")
		return
	end
	local foe = self.foe
	-- turned aside: only the chip shows (Handlers.parried has the clash)
	if e.parried then
		self:number(foe, e.amount, false)
		return
	end
	local action = self.actionInfo
	local finisher = action and action.finisher and self.battle.action
	-- e.top: a blow at the hype meter's top, in the ether fight, which is told apart
	local big = e.weak or e.perfect or e.broken or finisher or e.top
	local kind = e.top and "ethereal" or finisher and "crit" or (e.perfect and "perfect" or (e.weak and "weak") or (e.broken and "break"))
	local blast = action and BLASTS[action.action]
	local sound = big and "crit" or blast or (e.amount >= 30 and "hit_heavy" or "hit_light")
	if blast and big then
		self.sfx:play(blast)
	end
	local id = self.battle.enemies[e.target].id
	self.sfx:hurt(CRIES[id] or ("hurt_" .. id), e.amount, e.maxHp)
	if self:beat("damage_enemy", { big = big and true or false,
		sound = sound,
		hitfx = big and "crit_burst" or "impact", knock = big and 0.6 or 0.3, amount = e.amount, kind = kind or false }) then
		return
	end
	self.sfx:play(sound)
	self:effect(big and "crit_burst" or "impact", foe, 1.15)
	self:effect("slash", foe, 1.2, { dir = { x = self.fx_, y = 0, z = self.fz_ } })
	self:recoil(foe, big and 0.6 or 0.3, big)
	self:number(foe, e.amount, kind)
end

function Handlers.heal(self, e)
	if self:beat("heal", { amount = e.amount }) then
		return
	end
	self.sfx:play("heal")
	self:effect("veil", self.hero, 1.0)
	self:number(self.hero, e.amount, "heal")
end

function Handlers.gauge() end
function Handlers.ap() end

-- every key of a move was missed: nothing comes of it
function Handlers.fail(self, e)
	local f = e.target == "player" and self.hero or self.foe
	self:number(f, "MISS", "miss")
	self.sfx:play("missed")
end

Handlers["break"] = function(self, e)
	if self:beat("break", {}) then
		return
	end
	self.sfx:play("break")
	self:effect("break_shatter", self.foe, 1.1)
	self:knockDown(self.foe)
	self:shot("close_up", 10)
	self.slow, self.slowLeft = 0.35, 0.7
end

function Handlers.recover(self)
	if self:beat("recover", {}) then
		return
	end
	self:getUp(self.foe)
end

function Handlers.stun(self)
	if self:beat("stun", {}) then
		return
	end
	self.ui:splash("STUNNED", "stun")
	self.sfx:play("snuff")
	self:effect("snuff_smoke", self.foe, 1.4)
	self.foe.shudder = 1
end

function Handlers.stun_skip(self)
	if self:beat("stun_skip", {}) then
		return
	end
	self.ui:splash("Stunned - turn lost", "stun")
	self.foe.shudder = 0.8
	self:lean(self.foe, -0.3, 0.8)
end

function Handlers.broken_skip(self)
	if self:beat("broken_skip", {}) then
		return
	end
	self.ui:splash("Broken - turn lost", "stun")
end

function Handlers.phase(self, e)
	if self.set then
		self.set:surge()
	end
	if self:beat("phase", { camera = e.camera }) then
		return
	end
	self.sfx:play("alert")
	self:getUp(self.foe)
	self:effect("aura", self.foe, 0.2, { color = { 1.0, 0.1, 0.1 }, scale = 1.6 })
	self:effect("eclipse", self.foe, 2.0)
	self:shot(e.camera, 6)
	self.slow, self.slowLeft = 0.4, 0.8
end

function Handlers.defeat(self)
	if self.set then
		self.set:calm()
	end
	if self:beat("defeat", {}) then
		return
	end
	self.sfx:play("body_fall")
	self.sfx:play("sleep")
	self:knockDown(self.foe)
	self:effect("sleep_z", self.foe, 0.9, { follow = function() return self:chest(self.foe, 0.7) end })
	self:after(1.4, function()
		if Anim.has("sleep") then
			Anim.loop(self.foe.model, "sleep", 0.8)
		end
	end)
	self.slow, self.slowLeft = 0.3, 0.9
end

function Handlers.victory(self, e)
	self.menuOpen = false
	self.ui:menu(nil)
	self.xpGained = e.xp
	self.ending, self.endAge = "won", 0
	self.sfx:music("none")
end

function Handlers.level_up(self, e)
	-- the last blow's level is told with the victory
	if self.battle.phase == "won" then
		self.levelUp = e.level
		return
	end
	if self:beat("level_up", { text = "LEVEL " .. e.level }) then
		return
	end
	self.ui:splash("LEVEL " .. e.level, "level")
end

function Handlers.one_more(self, e)
	if self:beat("one_more", { splash = e.splash }) then
		return
	end
	self.ui:splash(e.splash, "onemore")
	self.sfx:play("perfect")
end

function Handlers.lost(self, e)
	self.menuOpen = false
	self.ui:menu(nil)
	self.ending, self.endAge = "lost", 0
	if self:beat("lost", {}) then
		return
	end
	self.sfx:music("none")
	self.sfx:play("defeat")
	self:knockDown(self.hero)
	self:shot("wide", 2)
	self.slow, self.slowLeft = 0.35, 1.0
	self:after(0.6, function()
		self.ui:result("defeat")
	end)
end

local DUEL_HANDLERS = dofile(folder .. "duel_stage.lua")(Handlers, Data)
local ETHER_HANDLERS = dofile(folder .. "ether_stage.lua")(Handlers)
local RALLY_HANDLERS = dofile(folder .. "rally_stage.lua")(Handlers)

function View:handle(e)
	local own = (self.duel and DUEL_HANDLERS) or (self.ether and ETHER_HANDLERS) or (self.rally and RALLY_HANDLERS)
	local handler = own and own[e.type] or Handlers[e.type]
	if handler then
		handler(self, e)
	end
	self.rhythm:event(e, self.sfx)
	self.hype:event(e)
	-- Splashes which the handlers above don't raise themselves
	if e.splash and (e.type == "damage" or e.type == "break") then
		self.ui:splash(e.splash, e.type == "break" and "break" or (e.perfect and "perfect" or "weak"))
	end
	if e.shake or e.hitStop then
		self:impulse(e.shake, e.hitStop)
	end
	if e.slowmo then
		self.slow, self.slowLeft = e.slowmo.scale, math.max(self.slowLeft, e.slowmo.seconds)
	end
end

-- Input and HUD -------------------------------------------------------------

-- What the mouse can do now: "menu" point at and click a command, "confirm" click anywhere to go on,
-- nil nothing (notes are timed, or the stage is moving)
function View:pointer()
	if self.entry then
		return self.entry.seen and "confirm" or nil
	end
	if self.show then
		return "confirm"
	end
	-- the cursor stays held while notes play: only a held mouse parries (RTX.WasMouseClicked)
	if self.battle.phase == "player" or self.battle.phase == "enemy" then
		return nil
	end
	if self.menuOpen and not self.picked and self.battle.phase == "command" and not self.ending then
		return "menu"
	end
	return (self.stalled or self.ending) and "confirm" or nil
end

function View:input(input)
	local battle = self.battle
	-- no menu: the skill is chosen while the notes play
	if self.ether then
		return self.ether:input(battle, input, self.sfx)
	end
	if self.rally then
		return self.rally:input(battle, input)
	end
	local duel = self.duel
	if duel then
		duel:input(battle, input)
	end
	if battle.phase == "command" and self.menuOpen then
		local options = battle:options()
		-- the list shrinks when Eclipse goes
		self.selected = math.min(self.selected, #options)
		-- W and S are keys of the strings too: one still being struck does not move the menu
		local move = self.commandAge > 0.35
			and ((input("RaidBack") or input("RaidDown")) and 1 or ((input("RaidForward") or input("RaidUp")) and -1 or 0)) or 0
		if move ~= 0 then
			self.picked = false
			self.selected = (self.selected - 1 + move) % #options + 1
			self.sfx:play("ui_move")
		end
		local choose
		for i = 1, #options do
			-- the duel's pad picks a skill by a button each; not one still being played on
			if input("RaidChoice" .. i) or (duel and self.commandAge > 0.3 and input("DuelPick" .. i)) then
				self.selected, choose = i, true
			end
		end
		local mouse = RaidMouse
		if mouse then
			local over = mouse.number(mouse.hovered, "cmd")
			if over and options[over] and over ~= self.selected then
				self.selected = over
				self.sfx:play("ui_move")
			end
			local clicked = mouse.number(mouse.clicked, "cmd")
			-- a parry's click still on its way must not pick a command
			if clicked and options[clicked] and self.commandAge > 0.35 then
				self.selected, choose = clicked, true
			end
		end
		-- Space is also a note of the duel, and X one of its picks
		if self.commandAge > (duel and 0.35 or 0.2)
			and (input("RaidConfirm") or input("RaidSpace") or (not duel and input("RaidStrike"))) then
			choose = true
		end
		if choose then
			local option = options[self.selected]
			if option.enabled and battle:choose(option.id) then
				self.sfx:play("ui_select")
				-- the duel's choice may be changed for as long as its step lasts
				self.menuOpen = duel ~= nil
				-- as a skill picked in the other fight: the list goes at once and its name is slammed on
				if duel then
					self.picked = true
					self.ui:menu(nil)
					self.ui:splash(option.name, "skill")
				end
			else
				self.sfx:play("ui_back")
				self.ui:splash(option.reason or "Not now", "denied")
			end
		end
		return
	end
	if not duel then
		self.rhythm:input(battle, input)
	end
end

local DUEL_CONTROLS = {
	command = "1 - 5, or W / S and ENTER",
	enemy = "SPACE on the beat, W off it, {mouse} to finish",
	player = "SPACE on the beat, W off it, {mouse} to finish",
	won = "Click or ENTER to continue",
}
local DUEL_PAD = {
	command = "{x}{y}{b}{lb}{rb} or {up}{down} {a}",
	enemy = "{rb} on the beat, {lb} off it, {rt} to finish",
	player = "{rb} on the beat, {lb} off it, {rt} to finish",
	won = "{a} continue",
}
local CONTROLS = {
	command = "Click a skill, or W / S and ENTER  -  number keys quick pick",
	player = "Each key as it reaches the star, then {mouse} on the beat your blow lands",
	enemy = "{mouse} (or F) as each mark reaches the star, on the beat the hit lands: parry them all to COUNTER",
	won = "Click or ENTER to continue",
}
-- the same for the pad, with its buttons drawn
local PAD_CONTROLS = {
	command = "{up}{down} choose   {a} confirm",
	player = "{y}{x}{a}{b} or d-pad as each note reaches the star, then {rb} on the beat your blow lands",
	enemy = "{rb} as each mark reaches the star, on the beat the hit lands: parry them all to COUNTER",
	won = "{a} continue",
}

local ETHER_CONTROLS = {
	player = "W  SPACE  -  1 2 3",
	enemy = "Parry: W  SPACE",
	won = "Click or ENTER to continue",
}
local ETHER_PAD = {
	player = "{rb} {a}  -  {left}{up}{right}",
	enemy = "Parry: {rb} {a}",
	won = "{a} continue",
}

local RALLY_CONTROLS = {
	player = "Hold A W D S or SPACE  -  parry with the arrows",
	enemy = "Parry with the arrows  -  only a perfect one",
	won = "Click or ENTER to continue",
}
local RALLY_PAD = {
	player = "Hold {lb} {rb} {lt} {rt} {down}  -  parry {y}{x}{a}{b}",
	enemy = "Parry {y}{x}{a}{b}",
	won = "{a} continue",
}

function View:updateHud()
	local battle, ui = self.battle, self.ui
	local p, e = battle.player, battle.enemies[1]
	local key = table.concat({ p.hp, p.ap, p.maxHp, e.hp, e.brk, tostring(e.broken) }, ",")
	if key ~= self.combatants then
		self.combatants = key
		ui:setCombatants({
			{ id = "player", name = "You", hp = p.hp, maxHp = p.maxHp, ap = p.ap, maxAp = p.maxAp, brk = 0, maxBrk = 0,
				isPlayer = true },
			{ id = 1, name = e.name, hp = e.hp, maxHp = e.maxHp, ap = 0, maxAp = 0, brk = e.brk, maxBrk = e.breakMax,
				isPlayer = false, plain = self.ether ~= nil or self.rally ~= nil },
		})
	end
	if self.menuOpen and not self.picked and battle.phase == "command" then
		local items = {}
		for i, option in ipairs(battle:options()) do
			items[i] = { label = option.chosen and (option.name .. " - ready") or option.name, cost = option.cost,
				enabled = option.enabled, desc = option.reason or option.desc or DESCRIPTIONS[option.id] }
		end
		self.selected = math.min(self.selected, #items)
		ui:menu(items, self.selected)
	end

	-- the calls burst out of the enemy, wherever it and the camera are: clear of the strings, which
	-- take the middle, and of the bars along the top
	local foe, view = self.foe, self.view
	local x, y = self:project(foe.x + foe.ox, 1.05 * foe.scale / 0.9 + foe.y, foe.z + foe.oz)
	local far = view and math.sqrt((foe.x - view.x) ^ 2 + (foe.z - view.z) ^ 2) or 5
	ui.callAt = { x = math.max(0.72, math.min(0.86, x)), y = math.max(0.34, math.min(0.66, y)),
		k = math.max(0.75, math.min(1.3, 5 / math.max(far, 1))) }

	local phase = battle.phase
	local words = (self.rally and RALLY_CONTROLS) or (self.ether and ETHER_CONTROLS) or (self.duel and DUEL_CONTROLS)
		or CONTROLS
	local buttons = (self.rally and RALLY_PAD) or (self.ether and ETHER_PAD) or (self.duel and DUEL_PAD) or PAD_CONTROLS
	local keys = (words[phase] or ""):gsub("{mouse}", RaidInput.mouse_glyph(24))
	self.hud:text("hint", RaidInput:say(keys, buttons[phase] or "", 24))
end

-- dt is real seconds; input(name) tells whether that key was pressed this frame
function View:update(dt, input)
	if self.entry then
		return self:enter(dt, input)
	end
	if self.show then
		return self:celebrate(dt, input)
	end
	local battle = self.battle
	self.realClock = self.realClock + dt
	self.commandAge = self.commandAge + dt

	-- Between turns the rules wait for an enemy's line to be read; the stage plays on
	-- the duel runs on the music, which nothing holds up
	local stalled = not self.previewing and not self.duel and not self.ether and not self.rally and not self.ending and self.reading and self.reading() > 0
		and (battle.phase == "intro" or battle.phase == "busy") and not (self.blowAt and battle.clock < self.blowAt)
	self.stalled = stalled
	-- Rhythm combat runs on the music's time, not the frame's
	local rhythm = not self.previewing and self.rhythm
	local beats = rhythm and rhythm:advance(battle, stalled)

	if self.previewing then
		self:updatePreview(dt)
	else
		self:input(input)
	end

	local scale = 1
	if self.hitStop > 0 then
		self.hitStop = self.hitStop - dt
		scale = 0
	elseif self.slowLeft > 0 then
		if rhythm then
			-- short, so that the stage is back in time for the next blow
			self.slowLeft = math.min(self.slowLeft, 0.2)
		end
		self.slowLeft = self.slowLeft - dt
		scale = self.slow
	end
	local step = dt * scale
	local rules = step
	if rhythm then
		-- what hit-stop and slow motion take from the stage it makes up again, at twice the pace
		step = rhythm.passed * scale
		self.lag = math.min(1, (self.lag or 0) + rhythm.passed - step)
		if scale == 1 then
			local back = math.min(self.lag, rhythm.passed)
			step, self.lag = step + back, self.lag - back
		end
		rules = beats
	end
	-- Confirm shows the rest of a line, and a second press goes on
	if stalled then
		rules = 0
		if input("RaidConfirm") or input("RaidSpace") then
			if self.ui:typing() then
				self.ui:finishTyping()
			else
				self.skipReading()
			end
		end
	end
	self.stage = self.stage + step
	self.fx:update(step)
	for _, event in ipairs(self.previewing and {} or battle:update(rules)) do
		self:handle(event)
	end
	self:runTimers()
	self:runSequences(step)
	if self.set then
		self.set:update(step)
	end

	for _, f in ipairs({ self.hero, self.foe }) do
		f.shudder = math.max(0, f.shudder - dt * 2.5)
		self:place(f)
	end
	-- Clips freeze and slow with the rest of the stage. Speeds are set when a clip starts,
	-- so only the freeze and its release are handled here.
	if (scale == 0) ~= (self.frozen or false) then
		self.frozen = scale == 0
		for _, f in ipairs({ self.hero, self.foe }) do
			if self.frozen then
				f.model.animatedModel:stop()
			else
				f.model.animatedModel:play()
			end
		end
	end

	if rhythm then
		rhythm:update(self, self.frozen)
		local pulse = rhythm.pulse
		self.light.pointLight:setDiffuseIntensity(KEY_LIGHT * (1 + (0.12 + 0.45 * pulse.heat) * pulse.kick
			+ (0.08 + 0.3 * pulse.heat) * pulse.snare))
	end
	if self.rally then
		local longest = 0
		for _, b in ipairs(battle.balls) do
			longest = math.max(longest, b.rally)
		end
		self.rallyRun = longest
		if not self.ending then
			self:shot("rally", 3)
		end
		RALLY_HANDLERS.frame(self)
	end
	self.hype:update(dt, self.ending or self.show)
	self:updateCamera(dt)
	self:updateHud()

	if self.ending then
		self.endAge = self.endAge + dt
		-- and the last words are heard out
		local heard = not (self.reading and self.reading() > 0)
		if self.ending == "won" then
			-- their last line stays over the start of the scene
			if self.endAge > 1.3 then
				self.show = Victory.create(self)
			end
		elseif not self.previewing then
			local skip = self.endAge > 1.8 and (input("RaidConfirm") or input("RaidSpace"))
			if self.set then
				-- the stage folds away first
				if skip then
					self.endAge = math.max(self.endAge, 2.7)
					skip = false
				end
				if self.endAge > 2.7 and heard then
					self.set:leave()
				end
			end
			if (self.endAge > 3.5 and heard) or skip then
				self.result = self.ending
			end
		end
	end
end

-- The won fight's last scene (victory.lua) has the stage
function View:celebrate(dt, input)
	self.realClock, self.stage = self.realClock + dt, self.stage + dt
	local done = self.show:update(dt, input)
	self.fx:update(dt)
	self:runTimers()
	for _, f in ipairs({ self.hero, self.foe }) do
		self:place(f)
	end
	if self.previewing then
		if done then
			self:endShow()
			self.ending, self.previewWait = nil, 1.5
		end
		return
	end
	if done and not self.leaving then
		self.leaving = 0
	end
	if self.leaving then
		-- a boss's stage folds away first
		self.leaving = self.leaving + dt
		if self.set then
			self.set:leave()
		end
		if (not self.set or self.leaving > 0.8) and not (self.reading and self.reading() > 0) then
			self.result = self.ending
		end
	end
	if self.set then
		self.set:update(dt)
	end
end

function View:endShow()
	if self.show then
		self.show:close()
		self.show = nil
	end
end

-- Leaves the stage clean
function View:close()
	if self.entry then
		self.entry:finish()
		self.entry = nil
	end
	self:endShow()
	self:stopSequences()
	self.rhythm:close()
	self.hype:close()
	if self.restFov and self.camera.camera then
		self.camera.camera:setFoV(self.restFov)
	end
	self.ui:compact(nil)
	for _, f in ipairs({ self.hero, self.foe }) do
		f.model.animatedModel:play()
		f.model.animatedModel:clearLookTarget()
		f.model.transform:setPosition(vec(0, 0, 0))
	end
	self.light.pointLight:setDiffuseIntensity(0)
	if self.set then
		self.set:close()
	end
	self.fx:clear()
	self.ui:menu(nil)
	self.ui:show(false)
end

-- Preview --------------------------------------------------------------------

-- A made-up event for each fight sequence, to watch it on stage without playing to that moment
local function skill(id, name, target, camera, lead, duration, finisher)
	return function(clock)
		return { type = "action", action = id, name = name, target = target, camera = camera,
			impactAt = clock + lead, duration = duration, finisher = finisher }
	end
end

local function event(fields)
	return function(clock)
		local e = {}
		for key, value in pairs(fields) do
			e[key] = value
		end
		if e.lead then
			e.impactAt, e.at = clock + e.lead, clock + e.lead
		end
		return e
	end
end

View.PREVIEW = {
	intro_ambush = event({ type = "intro", splash = "AMBUSH", opening = "ambush" }),
	intro_spotted = event({ type = "intro", splash = "SPOTTED", opening = "spotted" }),
	intro_boss = event({ type = "intro" }),
	turn = event({ type = "turn", who = "player", camera = "over_shoulder" }),
	skill_strike = skill("strike", "Strike", 1, "over_shoulder", 0.75, 1.25),
	skill_ambush = skill("ambush", "Shadow Strike", 1, "close_up", 0.6, 1.1),
	skill_eclipse = skill("eclipse", "Eclipse", 1, "low_angle", 1.8, 2.8, true),
	skill_ranged = skill("umbral_fang", "Umbral Fang", 1, "close_up", 1.0, 1.7),
	skill_veil = skill("veil", "Veil", "player", "close_up", 0.8, 1.3),
	enemy_attack = event({ type = "attack", name = "Twin Sparks", hits = 2, camera = "enemy_focus", duration = 2.05 }),
	enemy_tell = event({ type = "tell", lead = 0.6, hit = 1 }),
	enemy_feint = event({ type = "feint", lead = 0.5 }),
	press_attack = event({ type = "press", kind = "attack", result = "good" }),
	press_dodge = event({ type = "press", kind = "dodge", result = "good" }),
	press_parry = event({ type = "press", kind = "parry", result = "good" }),
	dodge = event({ type = "dodge" }),
	parry = event({ type = "parry" }),
	fail = event({ type = "fail", target = 1 }),
	counter = event({ type = "counter", splash = "COUNTER", camera = "low_angle" }),
	damage_player = event({ type = "damage", target = "player", amount = 31 }),
	damage_enemy = event({ type = "damage", target = 1, amount = 46, weak = true }),
	heal = event({ type = "heal", amount = 34 }),
	["break"] = event({ type = "break" }),
	recover = event({ type = "recover" }),
	stun = event({ type = "stun" }),
	stun_skip = event({ type = "stun_skip" }),
	broken_skip = event({ type = "broken_skip" }),
	phase = event({ type = "phase", camera = "low_angle" }),
	defeat = event({ type = "defeat" }),
	victory = event({ type = "victory", xp = 0 }),
	level_up = event({ type = "level_up", level = 2 }),
	one_more = event({ type = "one_more", splash = "ONE MORE" }),
	lost = event({ type = "lost" }),
}

-- Plays one sequence over and over with the rules standing still. It is read again when saved.
function View:preview(name)
	if self.entry then
		self.entry:finish()
		self.entry = nil
		self:open()
	end
	self.previewing, self.previewWait = name, 1.0
end

function View:updatePreview(dt)
	self.menuOpen = false
	if #self.sequences > 0 or #self.timers > 0 or self.ending then
		self.previewWait = 1.5
		return
	end
	self.previewWait = self.previewWait - dt
	if self.previewWait > 0 then
		return
	end
	self.previewWait = 1.5
	-- Back to the start of the scene
	self.timers, self.tweens, self.owners = {}, {}, {}
	self.ending, self.result, self.slowLeft, self.hitStop = nil, nil, 0, 0
	self.fx:clear()
	self.ui:show(false)
	self.ui:show(true)
	-- no battle-start wipe between loops: it hides what is being tuned
	self.ui.wipe, self.ui.flash = nil, 0
	self.boss = self.previewing == "intro_boss"
	for _, f in ipairs({ self.hero, self.foe }) do
		f.ox, f.oz, f.y, f.pitch, f.punch, f.shudder = 0, 0, 0, 0, 0, 0
		stance(f, 0.2)
	end
	self.enemyAction = { heavy = true }
	if self.previewing == "recover" then
		self:knockDown(self.foe)
	end
	self:shot("wide", 5)
	self:handle(View.PREVIEW[self.previewing](self.battle.clock))
end

View.Data = Data
View.Stage = Stage
View.Entrance = Entrance
View.Duel = DuelView
View.Ether = EtherView
View.Rally = RallyView
return View
