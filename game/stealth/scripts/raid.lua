-- The level's director: input, player, camera, game flow and HUD. Sits on the level's root entity.
local folder = "game/stealth/scripts/"
local Config = dofile(folder .. "config.lua")
local Hud = dofile(folder .. "hud.lua")
local Ease = dofile("game/stealth/ui/ease.lua")
local PLATE = 0.4 -- seconds for the speaker's plate to slam home
local Anim = dofile(folder .. "anim.lua")
local Locomotion = dofile(folder .. "locomotion.lua")
local View = dofile("game/stealth/battle/view.lua")
local Modules = dofile(folder .. "modules.lua")
local Beats = dofile("game/stealth/battle/beats.lua")
Beats.register(dofile("game/stealth/battle/clips_story.lua"))
local Debug = dofile(folder .. "debug.lua")
local Barks = dofile(folder .. "barks.lua")
local Save = dofile(folder .. "save.lua")
local Settings = dofile(folder .. "settings.lua")
local Shutter = dofile(folder .. "shutter.lua")
local Ink = dofile(folder .. "ink.lua")
local Input = dofile(folder .. "input.lua")
local Pause = dofile(folder .. "pause.lua")
local Mouse = dofile(folder .. "mouse.lua")
-- The current chapter and the modules which read it, loaded once the scene's name is known
local Level, World, Wardens

local KEYS = {
	"RaidForward", "RaidBack", "RaidLeft", "RaidRight", "RaidRun", "RaidRunRight", "RaidStrike",
	"RaidRestart", "RaidEscape", "RaidConfirm", "RaidSpace", "RaidParry", "RaidChoice1", "RaidChoice2",
	"RaidChoice3", "RaidChoice4", "RaidChoice5", "RaidChoice6", "RaidUp", "RaidDown",
}
-- What makes up each note's action on the keyboard (Input.ACTIONS has their buttons)
local NOTES = {
	NoteUp = { "RaidForward", "RaidUp" }, NoteLeft = { "RaidLeft" }, NoteDown = { "RaidBack", "RaidDown" },
	NoteRight = { "RaidRight" }, NoteParry = { "RaidParry", "RaidStrike" },
	-- the instrument duel's two notes: on the beat and off it
	DuelBeat = { "RaidSpace" }, DuelOff = { "RaidForward" }, DuelClick = {},
	-- the ether combat's two lanes
	EtherTop = { "RaidForward" }, EtherBottom = { "RaidSpace" },
}
-- the rally combat's arrows (the pad's face buttons) and timing keys: gainput's codes, mapped in Raid:setup
local RALLY_KEYS = { RallyLeft = 97, RallyRight = 98, RallyUp = 99, RallyDown = 100,
	-- [ and ] (Windows maps them to the keyboard's "extra" codes)
	RallyEarlier = 171, RallyLater = 172 }
-- Actions only the pad has, which no input scheme maps
local PAD_ONLY = { NavLeft = true, NavRight = true, PadBack = true, DuelPick1 = true, DuelPick2 = true,
	DuelPick3 = true, DuelPick4 = true, DuelPick5 = true, EtherPick1 = true, EtherPick2 = true, EtherPick3 = true,
	RallySkill1 = true, RallySkill2 = true, RallySkill3 = true, RallySkill4 = true, RallySkill5 = true }

local function exploreHint()
	return Input:say("WASD move - Shift run - Mouse or arrows look - E surprise attack (from behind) - Esc pause - R restart",
		"{ls} move   {rt} run   {rs} look   {x} surprise attack (from behind)   {start} pause", 24)
end
-- What the player has earned, kept from level to level
RaidProgress = RaidProgress or { level = 1, xp = 0 }
-- replies on screen at once
local CHOICES = 3
local Raid = class("Raid")

function Raid:initialize(entity)
	self.exports = {}
	self.state = "loading"
end

-- Runs once every actor script has registered its entity
function Raid:setup(entity)
	if not Level then
		Level = dofile(folder .. "levels/" .. entity:getName() .. ".lua")
		World = assert(loadfile(folder .. "world.lua"))(Config, Level)
		Wardens = assert(loadfile(folder .. "wardens.lua"))(Config, Level, World)
	end
	local actors = RaidActors
	if not actors then
		return
	end
	local names = { "Player", "PlayerModel", "Camera", "HUD", "Npc", "NpcModel", "KeyLight", "Boss", "BossModel", "BossStage" }
	for i = 1, #Level.patrols do
		for _, suffix in ipairs({ "", "Model", "Lantern" }) do
			table.insert(names, "Warden" .. i .. suffix)
		end
	end
	for _, name in ipairs(names) do
		if not actors[name] then
			return
		end
	end
	self.actors = actors
	-- out of sight until the boss fight
	View.Stage.hide(actors.BossStage)
	View.Entrance.prepare()
	-- a restart in the middle of an entrance leaves the fade on
	RTX.SetWorldFade(0, 0, 0, 0, 0)
	World.ignore = actors.Player.scene

	self.player = {
		x = Level.start[1], z = Level.start[2], yaw = 0,
		running = false, height = Config.player.chestHeight,
	}
	self.root = entity
	self.ui = Modules.load("ui", entity)
	self.sfx = Modules.load("sfx", entity)
	self.fx = Modules.load("fx", entity)
	self.ui:prewarm()
	self.fx:prewarm()
	self.sfx:music("explore")
	-- Test scripts drive the game through this: director.injected[key] = true presses a key
	RaidDirector = self
	self.injected = {}
	Locomotion.reset(actors.PlayerModel, "crouchIdle")
	self.yaw, self.pitch = 0, Config.camera.startPitch
	self.wardens = Wardens.create(actors)
	self.hud = Hud.create(actors.HUD)
	self.shutter = Shutter.create(self.hud)
	self.barks = Barks.create(self.hud, self.sfx, Config.warden.alertAt)
	self.keys = {}
	Input:update()
	for _, name in ipairs(KEYS) do
		-- Keys already held when the level loads don't count as presses
		local down = RTX.Input.IsPressed(name)
		self.keys[name] = { down = down or Input:down(name), keyboard = down, pressed = false }
	end
	self.chase = assert(loadfile(folder .. "follow.lua"))(Config.camera).new()
	self.restFov = self.actors.Camera.camera:getFoV()
	-- the arrows turn the camera (scripts/input.lua has the pad's sticks)
	for name, button in pairs({ RaidTurnLeft = 97, RaidTurnRight = 98 }) do
		RTX.Input.MapBool(name, 1, button)
		local down = RTX.Input.IsPressed(name)
		self.keys[name] = { down = down, keyboard = down, pressed = false }
	end
	self.turnSpeed, self.tiltSpeed = 0, 0
	for name, button in pairs(RALLY_KEYS) do
		RTX.Input.MapBool(name, 1, button)
		local down = RTX.Input.IsPressed(name)
		self.keys[name] = { down = down, keyboard = down, pressed = false }
	end
	-- read by the fights as they are fought (the debug panel and test scripts change it)
	self.config = Config

	self.hud:text("title", Level.title)
	for i = 1, 4 do
		self.hud:text("card" .. i, Level.opening[i] or "")
	end
	self.hud:text("objective", Level.objective)
	self.hud:text("hint", exploreHint())
	self.pause = Pause.create(self)
	Mouse:reset()
	self.state = "intro"
	-- a loaded game goes back to where it was; otherwise this saves the start of the chapter
	self.bossDown = false
	local point = Save.enter(Level.chapter, RaidProgress)
	if point then
		self:resume(point)
	end
	-- F1 or `: the debug panel
	self.debug = Debug.attach(self, { config = Config, level = Level, world = World, wardens = Wardens }, entity)
	self.card = self:story("card_" .. self.name)
	local preview = os.getenv("RTX_SEQUENCE")
	if preview then
		self:previewSequence(preview:match("([^/\\]+)%.seq%.json$") or preview)
	end
end

-- Puts the level back to a save's checkpoint (save.lua): after the last fight won in it
function Raid:resume(point)
	if point.boss then
		-- the conversation follows the opening card
		self.bossDown = true
		return
	end
	local player, at = self.player, point.player
	if at then
		player.x, player.z = World.collide(at.x, at.z, Config.player.radius)
		player.yaw = at.yaw
		self.yaw = at.yaw - 0.35
		self:placePlayer()
	end
	Wardens.restore(self.wardens, point.wardens)
end

function Raid:checkpoint()
	Save.checkpoint(RaidProgress, {
		player = { x = self.player.x, z = self.player.z, yaw = self.player.yaw },
		wardens = Wardens.snapshot(self.wardens),
	})
end

-- Story sequences stop at each card or line until the player answers. nil: there is no such file
-- (or nothing in it waits), and the director shows the level's own text.
function Raid:story(name)
	local sequence = Beats.play(name, { director = self, hud = self.hud })
	if sequence and not sequence:isHeld() then
		sequence:stop()
		return nil
	end
	return sequence
end

-- Starts the game at one sequence: RTX_SEQUENCE names its file. Restart (R) reads it again.
function Raid:previewSequence(name)
	if name:find("^card_") then
		return
	end
	self.hud:show("card", false)
	if name:find("^dialogue_") then
		self:startCapture()
	elseif name:find("^ending") then
		for _, id in ipairs({ "hint", "objective" }) do
			self.hud:show(id, false)
		end
		self:showEnding(name)
	elseif View.PREVIEW[name] then
		local warden
		if name ~= "intro_boss" then
			warden = self.wardens[1]
		end
		self:startBattle(warden, "normal")
		self.battleView:preview(name)
	else
		print("No preview for sequence " .. name)
		self.state = "play"
	end
end

-- An action is down or pressed whether a key or a pad button did it
function Raid:readKeys()
	Input:update()
	for name, key in pairs(self.keys) do
		if not NOTES[name] and not PAD_ONLY[name] then
			-- test scripts hold keys down through director.held[key] = true
			local down = RTX.Input.IsPressed(name) or (self.held and self.held[name]) or false
			key.pressed = (down and not key.keyboard) or Input:pressed(name) or self.injected[name] or false
			key.keyboard = down
			key.down = down or Input:down(name)
		end
	end
	for name in pairs(PAD_ONLY) do
		self.keys[name] = { down = Input:down(name), pressed = Input:pressed(name) or self.injected[name] or false }
	end
	for name, sources in pairs(NOTES) do
		local pressed = Input:pressed(name)
		-- held, for the duel's long notes
		local down = Input:down(name)
		for _, source in ipairs(sources) do
			-- the pad's share of the source is for menus: notes take their own buttons
			local key = self.keys[source]
			pressed = pressed or (key and key.pressed and not Input:pressed(source)) or false
			down = down or (key and key.down) or false
		end
		-- the left mouse button parries. The game holds the cursor in a fight, and not while paused, in a
		-- menu or with the feedback or debug panel up, so no click of theirs gets here
		if name == "NoteParry" then
			pressed = pressed or RTX.WasMouseClicked()
		end
		-- the duel's closing click; test scripts inject it by its name
		if name == "DuelClick" then
			pressed = pressed or RTX.WasMouseClicked() or self.injected[name] or false
		end
		self.keys[name] = { down = down, pressed = pressed }
	end
	self.injected = {}
end

function Raid:pressed(name)
	return self.keys[name].pressed
end

function Raid:confirmed()
	return self:pressed("RaidConfirm") or self:pressed("RaidSpace")
end

function Raid:load(scene)
	if self.state ~= "leaving" then
		self.state = "leaving"
		RTX.LoadScene(scene, {})
	end
end

function Raid:restart()
	for _, scene in pairs(Level.chapters) do
		if scene:find("/" .. self.name .. ".scene.json", 1, true) then
			self:load(scene)
			return
		end
	end
end

function Raid:placePlayer()
	local player = self.player
	self.actors.Player.transform:setPosition(World.vec(player.x, 0, player.z))
	self.actors.PlayerModel.transform:setRotation(player.yaw + Config.modelYawOffset, player.pitch or 0, player.roll or 0)
end

function Raid:movePlayer(dt)
	local player, keys, settings = self.player, self.keys, Config.player
	local ahead = (keys.RaidForward.down and 1 or 0) - (keys.RaidBack.down and 1 or 0)
	local side = (keys.RaidRight.down and 1 or 0) - (keys.RaidLeft.down and 1 or 0)
	local fx, fz = World.forward(self.yaw)
	-- Right of the camera is (-fz, fx)
	local dx, dz = fx * ahead - fz * side, fz * ahead + fx * side
	local length = math.sqrt(dx * dx + dz * dz)
	-- the left stick walks as fast as it is pushed; clicking it runs until it is let go
	local amount = 1
	local sx, sy, push = Input:move()
	if length == 0 and push > 0 then
		dx, dz, length = fx * sy - fz * sx, fz * sy + fx * sx, 1
		amount = 0.3 + 0.7 * push
	end
	if Input:pressed("PadRunToggle") then
		self.sprinting = not self.sprinting
	end
	self.sprinting = self.sprinting and push > 0

	local run = length > 0 and (keys.RaidRun.down or keys.RaidRunRight.down or self.sprinting)
	player.running = false
	local oldX, oldZ, oldYaw, oldPace = player.x, player.z, player.yaw, player.pace or 0
	local ik = self.actors.PlayerModel.animatedModel:isIKEnabled()
	local speed = 0
	if length > 0 then
		player.running = run
		speed = run and settings.runSpeed or settings.walkSpeed * amount
		dx, dz = dx / length, dz / length
	end
	-- Starting takes a moment. Stopping is at once, so the player ends up where they let go; the
	-- clips' cross-fade and planted feet carry the look of it
	player.pace = ik and math.min(speed, oldPace + 30 * dt) or speed
	if player.pace > 0 then
		local x, z = player.x + dx * player.pace * dt, player.z + dz * player.pace * dt
		for _, warden in ipairs(self.wardens) do
			if not warden.asleep then
				local wx, wz = x - warden.x, z - warden.z
				local distance = math.sqrt(wx * wx + wz * wz)
				local reach = settings.radius + Config.warden.radius
				if distance > 0 and distance < reach then
					x, z = warden.x + wx / distance * reach, warden.z + wz / distance * reach
				end
			end
		end
		player.x, player.z = World.collide(x, z, settings.radius)
	end
	local mx, mz = player.x - oldX, player.z - oldZ
	local covered = dt > 0 and math.sqrt(mx * mx + mz * mz) / dt or 0
	if length > 0 then
		local facing = World.yawTo(dx, dz)
		local off = math.abs((facing - player.yaw + math.pi) % (2 * math.pi) - math.pi)
		-- Turns quickly at first and settles into the new heading
		local turn = ik and math.min(settings.turnSpeed, off * 14 + 1) or settings.turnSpeed
		player.yaw = World.turnToward(player.yaw, facing, turn * dt)
	end
	-- the direction of travel as the body sees it
	local bx, bz = World.forward(player.yaw)
	Locomotion.update(self.actors.PlayerModel, dt, {
		-- always crouched while exploring
		moving = length > 0, run = run, crouched = true, speed = covered, top = speed,
		forward = dx * bx + dz * bz, right = dz * bx - dx * bz,
		stride = run and settings.runStride or 1,
	})
	-- Leans into turns and into speeding up or slowing down
	local roll, pitch = 0, 0
	if ik and dt > 0 then
		local turned = (player.yaw - oldYaw + math.pi) % (2 * math.pi) - math.pi
		roll = World.clamp(turned / dt * covered * 0.006, -0.12, 0.12)
		pitch = -World.clamp((player.pace - oldPace) / dt * 0.006, -0.08, 0.1)
	end
	local ease = 1 - math.exp(-8 * dt)
	player.roll = (player.roll or 0) + (roll - (player.roll or 0)) * ease
	player.pitch = (player.pitch or 0) + (pitch - (player.pitch or 0)) * ease
	self.sfx:footsteps(self.actors.PlayerModel.animatedModel:getStepCount(), length > 0, player.running)
	self:placePlayer()
end

function Raid:placeCamera(x, y, z, yaw, pitch)
	local transform = self.actors.Camera.transform
	transform:setPosition(World.vec(x, y, z))
	transform:setRotation(yaw, pitch, 0)
end

-- Nears `value` to `target`, faster when it is coming to rest
local function ramp(value, target, dt)
	local rate = (target == 0 or value * target < 0) and 18 or 8
	return value + World.clamp(target - value, -rate * dt, rate * dt)
end

-- The camera turns and tilts only as it is told: with the arrows, gathering speed, or the right stick or mouse
function Raid:turnCamera(dt)
	local keys, settings = self.keys, Config.camera
	local function held(name)
		return keys[name].keyboard and 1 or 0
	end
	local speed = 0.2 + Settings.look / 100 * 1.6
	self.turnSpeed = ramp(self.turnSpeed, (held("RaidTurnRight") - held("RaidTurnLeft")) * settings.turnSpeed * speed, dt)
	self.tiltSpeed = ramp(self.tiltSpeed, (held("RaidUp") - held("RaidDown")) * settings.tiltSpeed * speed, dt)
	local stickYaw, stickPitch = Input:turn(dt)
	local mouseYaw, mousePitch = Input:mouse()
	self.yaw = self.yaw - self.turnSpeed * dt - stickYaw - mouseYaw
	self.pitch = World.clamp(self.pitch + self.tiltSpeed * dt + stickPitch + mousePitch, settings.minPitch,
		settings.maxPitch)
end

function Raid:followCamera()
	local settings = Config.camera
	if not self.rig then
		local Rig = assert(loadfile(folder .. "camera_rig.lua"))(settings, self.chase)
		self.rig = Rig.new(Rig.solids(self.root:getScene().children))
	end
	-- reach, the camera's distance, is kept on the director: fights reset it
	local x, y, z, yaw, pitch = self.rig:place(self, self.chase, self.player, self.yaw, self.pitch,
		self.actors.Camera.camera:getFoV(), self.restFov, self.cameraDt or 0)
	self:placeCamera(x, y, z, yaw, pitch)
end

function Raid:updatePlay(dt)
	local player = self.player
	self.cameraDt = dt
	self:turnCamera(dt)
	self:movePlayer(dt)
	local engaged, spotted = Wardens.update(self.wardens, player, dt)
	self:lookAround()
	self.barks:explore(Level.chapter, View.Data.chapters[Level.chapter].enemies, self.wardens, dt)
	local chased = false
	for _, warden in ipairs(self.wardens) do
		chased = chased or warden.chasing
	end
	self.sfx:loop("chasing", chased)
	if spotted then
		self.sfx:play("detected")
		Input:rumble(0.2, 0.6, 0.25)
		self.fx:play("ambush", { x = spotted.x, y = 2.1, z = spotted.z })
	end
	if engaged then
		self:engage(engaged, "spotted")
		return
	end

	local prompt = ""
	for _, warden in ipairs(self.wardens) do
		if warden.chasing then
			prompt = "! SPOTTED - run, or stand and fight !"
		end
	end
	local target = Wardens.behind(self.wardens, player)
	if target and not target.chasing then
		prompt = Input:say("E - Surprise attack", "{x}  Surprise attack", 30)
		if self:pressed("RaidStrike") then
			self:engage(target, "ambush")
			return
		end
	end
	self.hud:text("prompt", prompt)

	local gx, gz = player.x - Level.goal[1], player.z - Level.goal[2]
	if gx * gx + gz * gz < Level.goal[3] * Level.goal[3] then
		self:startBattle(nil, "normal")
	end
end

-- The player's head follows the nearest warden who is up and about
function Raid:lookAround()
	local player, nearest, best = self.player, nil, 7
	for _, warden in ipairs(self.wardens) do
		local distance = math.sqrt((warden.x - player.x) ^ 2 + (warden.z - player.z) ^ 2)
		if not warden.asleep and distance < best then
			nearest, best = warden, distance
		end
	end
	local model = self.actors.PlayerModel.animatedModel
	if nearest then
		model:setLookTarget(World.vec(nearest.x, 1.6, nearest.z))
	else
		model:clearLookTarget()
	end
end

-- A fight with a warden is staged in one of the chapter's hubs (battle/arenas.lua), behind the shutter
function Raid:engage(warden, opening)
	self.state = "engage"
	self.sfx:loop("chasing", false)
	self.hud:text("prompt", "")
	self.shutter:close(function()
		self:startBattle(warden, opening)
	end)
end

-- warden == nil: the chapter's boss
function Raid:startBattle(warden, opening)
	-- the chase is over: the fight has its own music
	self.sfx:loop("chasing", false)
	local actors, player = self.actors, self.player
	local chapter = View.Data.chapters[Level.chapter]
	local foe, enemy
	if warden then
		local index = 1
		for i, other in ipairs(self.wardens) do
			if other == warden then
				index = i
			end
		end
		enemy = chapter.enemies[(index - 1) % #chapter.enemies + 1]
		foe = { name = "foe", root = warden.entity, model = warden.model, yawOnRoot = true, x = warden.x, z = warden.z }
		Wardens.setStage(self.wardens, warden)
	else
		enemy = chapter.boss
		local nx, nz = Level.cutscene.npc[1], Level.cutscene.npc[2]
		foe = { name = "foe", root = actors.Boss, model = actors.BossModel, yawOnRoot = true, x = nx, z = nz, scale = 1.3 }
		Wardens.setStage(self.wardens, false)
	end
	player.pace, player.roll, player.pitch = 0, 0, 0
	self.fighting = warden
	-- a fight ends on a camera looking straight at the player again
	self.chase:reset()
	self.reach = nil
	-- the fight is staged at a spot of its own; both go back to where it started
	self.origin = { player.x, player.z, warden and warden.x, warden and warden.z }
	-- the instrument duel (the debug panel's toggle, or director.duel from a test script): a regular fight
	-- is then the Warden's, and Balthazar's is a duel too
	local duel = false
	-- the ether combat (the debug panel's toggle, or director.ether): the Warden's fight, ahead of the duel
	local ether = false
	-- the rally combat (the debug panel's toggle, or director.rally): the Warden's fight, ahead of all others
	local rally = false
	if self.rally and warden and View.Rally.available("warden") then
		rally, enemy = true, "warden"
	elseif self.ether and warden and View.Ether.available("warden") then
		ether, enemy = true, "warden"
	elseif self.duel then
		local wanted = warden and "warden" or enemy
		if View.Duel.available(wanted) then
			duel, enemy = true, wanted
		end
	end
	self.battleView = View.create({
		duel = duel, ether = ether, rally = rally,
		config = Config, World = World, arenas = self.name, chapter = Level.chapter, enemy = enemy, opening = opening,
		boss = not warden, level = math.max(chapter.level, RaidProgress.level), xp = RaidProgress.xp,
		stage = Level.stage, stageRoot = actors.BossStage,
		player = { name = "hero", root = actors.Player, model = actors.PlayerModel, x = player.x, z = player.z },
		foe = foe, camera = actors.Camera, light = actors.KeyLight, guitar = actors.Guitar, hud = self.hud,
		ui = self.ui, sfx = self.sfx, fx = self.fx,
	})
	self.barks:watch(self.battleView, Level.chapter, enemy)
	self.state = "battle"
	self.hud:show("objective", false)
	self.hud:text("prompt", "")
	self.hud:overlay(true)
end

function Raid:updateBattle(dt)
	local view = self.battleView
	-- where a click anywhere goes on, it is a confirm
	local clicked = view:pointer() == "confirm" and Mouse.clicked ~= nil
	view:update(dt, function(name, what)
		if what == "down" then
			return self.keys[name].down
		end
		return self:pressed(name) or (clicked and name == "RaidConfirm")
	end)
	local result = view:over()
	if not result then
		return
	end
	local battle = view.battle
	view:close()
	self.barks:clear()
	self.battleView = nil
	self.hud:overlay(false)
	if result == "lost" then
		self:restart()
		return
	end
	RaidProgress.level, RaidProgress.xp = battle.player.level, battle.player.xp
	self.sfx:music("explore")

	-- Back to where the fight started
	local from = self.origin
	self.player.x, self.player.z = from[1], from[2]
	self.actors.PlayerModel.animatedModel:clearLookTarget()
	if from[3] then
		self.player.yaw = World.yawTo(from[3] - from[1], from[4] - from[2])
	end
	self.yaw, self.pitch = self.player.yaw - 0.35, Config.camera.startPitch
	self:placePlayer()
	Locomotion.reset(self.actors.PlayerModel, "crouchIdle")

	local warden = self.fighting
	if warden then
		warden.x, warden.z = from[3], from[4]
		warden.yaw = self.player.yaw + math.pi
		Wardens.setStage(self.wardens, nil)
		Wardens.putToSleep(warden)
		-- the fight already showed the fall
		warden.sleepFor = 2.0
		Anim.loop(warden.model, "sleep", 0.3)
		Wardens.calm(self.wardens)
		self:checkpoint()
		-- back where the fight started, out of the hub
		self.shutter:open()
		self.hud:show("objective", true)
		self.hud:text("hint", exploreHint())
		self.state = "play"
	else
		self.actors.BossModel.animatedModel:setVisible(false)
		Save.checkpoint(RaidProgress, { boss = true })
		self.hud:show("objective", true)
		self:startCapture()
	end
end

function Raid:startCapture()
	local player, stage = self.player, Level.cutscene
	local nx, nz = stage.npc[1], stage.npc[2]
	player.x, player.z = stage.player[1], stage.player[2]
	player.yaw = World.yawTo(nx - player.x, nz - player.z)
	self:placePlayer()
	Locomotion.reset(self.actors.PlayerModel, "idle")
	Wardens.hide(self.wardens)
	self.actors.NpcModel.animatedModel:setVisible(true)
	self.actors.KeyLight.pointLight:setDiffuseIntensity(8.0)

	-- Looks at a point between the two, a little closer to the one at the goal
	local x, y, z = stage.camera[1], 2.1, stage.camera[2]
	local dx, dy, dz = nx + (player.x - nx) * 0.45 - x, 1.3 - y, nz + (player.z - nz) * 0.45 - z
	self:placeCamera(x, y, z, World.yawTo(dx, dz), math.atan(dy / math.sqrt(dx * dx + dz * dz)))

	self.hud:show("hint", false)
	self.hud:text("prompt", "")
	self.hud:text("objective", "")
	self.barks:clear()
	self.hud:show("dialogue", true)
	self.state = "cutscene"
	-- Lines and choices come from the chapter's Ink story if it has one, else from say clips of the
	-- sequence, else from the level's own dialogue
	self.node = nil
	-- the replies picked, for the save
	self.said = {}
	self.talk = self:story("dialogue_" .. self.name)
	self.inkPath = "game/stealth/story/" .. self.name .. ".ink"
	local problem
	self.ink, problem = Ink.open(self.inkPath, Save.vars())
	if self.ink then
		self.opening = true
		self:showInk(self.ink:next())
	elseif problem then
		self:inkFailed(problem)
	elseif not self.node then
		self:showNode("start")
	end
end

-- node, problem: what Ink:next() or Ink:choose() gave
function Raid:showInk(node, problem)
	if problem then
		self:inkFailed(problem)
		return
	end
	if not node then
		self:endTalk()
		return
	end
	-- the sequence already stands at "start" when the conversation opens
	if node.beat and self.talk and not (self.opening and node.beat == "start") then
		self.talk:jump(node.beat)
		self.talk:update(0)
	end
	self.opening = false
	local choices
	if node.choices then
		choices = {}
		for i, text in ipairs(node.choices) do
			choices[i] = { text = self:rml(text), next = i }
		end
	end
	self:showLine({
		speaker = self:rml(node.speaker), line = self:rml(node.line), choices = choices, next = node.more or nil,
		ink = true,
	})
end

function Raid:rml(text)
	return (text:gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;"))
end

-- A story that can't be used: say why, and play the level's own dialogue from the start
function Raid:inkFailed(problem)
	print("[ink] ERROR in " .. self.inkPath .. ": " .. problem .. " (using the level's dialogue)")
	self.ink = nil
	self:showNode("start")
end

function Raid:endTalk()
	Save.story(Level.chapter, table.concat(self.said or {}, " | "), self.ink and self.ink:variables())
	if self.talk then
		self.talk:stop()
		self.talk = nil
	end
	if Level.nextScene then
		self:load(Level.nextScene)
	else
		self:showEnding("ending_" .. self.name)
	end
end

-- A node of the level's own dialogue
function Raid:showNode(name)
	self:showLine(Level.dialogue[name])
end

-- node: speaker, line, next (a node, or a marker of the dialogue sequence), choices {text, next};
-- from Ink (node.ink), next only says that there is more, and a choice's next is its number
function Raid:showLine(node)
	self.node = node
	-- A cue for each new line, another when someone else starts speaking: a sound, and a class on the
	-- dialogue box. The class goes on a frame later, so that the style starts over on every line.
	local changed = node.speaker ~= self.speaker
	self.speaker = node.speaker
	self.sfx:play(changed and "dialogue_speaker" or "dialogue_next")
	self:lineClass(nil)
	self.cue = changed and "speaker-change" or "line-change"
	self.hud:text("speaker", node.speaker)
	self.hud:text("line", node.line)
	-- the highlighted choice, and the topmost one on screen
	self.picked, self.first = 1, 1
	self:showAnswers()
end

-- The choices and what to press, for whichever of keyboard and pad is in use. A list longer than the
-- box scrolls to keep the highlighted one in it
function Raid:showAnswers()
	local node, pad = self.node, Input.device == "pad"
	local count = node.choices and #node.choices or 0
	self.first = math.max(1, self.picked - CHOICES + 1, math.min(self.first, self.picked))
	for slot = 1, CHOICES do
		local i = self.first + slot - 1
		local choice = node.choices and node.choices[i]
		local mark = pad and (i == self.picked and Input.glyph("a", 22) .. "  " or "") or (i .. ".  ")
		self.hud:text("choice" .. slot, choice and (mark .. choice.text) or "")
		local element = self.hud.document:GetElementById("choice" .. slot)
		if element then
			element:SetClass("picked", i == self.picked)
		end
		self.hud:show("choice" .. slot, choice ~= nil)
	end
	local footer = Input:say("Click or press Enter", "Press {a}")
	if node.choices then
		footer = Input:say("Up / Down or wheel to choose, Enter or click to answer", "{up}{down} choose   {a} answer")
		if count > CHOICES then
			footer = footer .. "   (" .. self.picked .. " of " .. count .. ")"
		end
	elseif not node.next then
		footer = Input:say("To be continued - click or press Enter", "To be continued - press {a}")
	end
	self.hud:text("continue", footer)
end

-- The speaker's plate slams in from their side when someone else starts talking
function Raid:popPlate(dt)
	local age = self.plateAge
	if not age then
		return
	end
	age = age + dt
	local v = Ease.bang(age / PLATE)
	local side = self.speaker == "You" and -1 or 1
	self.hud:style("speaker", "transform", string.format("translateX(%.1fpx) rotate(-2deg) scale(%.3f)",
		side * 90 * (1 - v), 1 + 0.45 * (1 - v)))
	self.plateAge = age < PLATE and age or nil
end

function Raid:lineClass(name)
	local box = self.hud.document:GetElementById("dialogue")
	if box then
		box:SetClass("line-change", name == "line-change")
		box:SetClass("speaker-change", name == "speaker-change")
	end
end

-- Card and dialogue text rolls out by itself: a press while it does only shows the rest
function Raid:skipTyping(pressed)
	-- only once per advance, so that text which never finishes can't hold the player
	if pressed and not self.skipped and self.ui:typing() then
		self.skipped = true
		self.ui:finishTyping()
		return true
	end
	if pressed then
		self.skipped = false
	end
	return false
end

function Raid:updateCapture()
	local node = self.node
	local choices = node.choices
	local slot = Mouse.number(Mouse.clicked, "choice")
	local hovered = Mouse.number(Mouse.hovered, "choice")
	if choices and hovered and choices[self.first + hovered - 1] then
		self.picked = self.first + hovered - 1
	end
	local keyed
	for i = 1, choices and math.min(#choices, 6) or 0 do
		if self:pressed("RaidChoice" .. i) then
			keyed = i
		end
	end
	if self:skipTyping(self:confirmed() or keyed ~= nil or Mouse.clicked ~= nil) then
		return
	end
	if choices then
		-- arrows, W and S, the d-pad and stick, and the wheel
		local move = ((self:pressed("RaidDown") or self:pressed("RaidBack")) and 1 or 0)
			- ((self:pressed("RaidUp") or self:pressed("RaidForward")) and 1 or 0)
		if move == 0 and Mouse.wheel ~= 0 then
			move = Mouse.wheel > 0 and 1 or -1
		end
		if move ~= 0 and #choices > 1 then
			self.picked = (self.picked - 1 + move) % #choices + 1
			self.sfx:play("ui_move")
		end
		self:showAnswers()
		local answer = keyed or (slot and self.first + slot - 1) or (self:confirmed() and self.picked)
		if answer and choices[answer] then
			table.insert(self.said, choices[answer].text)
			self:follow(choices[answer].next)
		end
		return
	end
	self:showAnswers()
	if self:confirmed() or Mouse.clicked then
		if node.ink then
			self:showInk(self.ink:next())
		elseif node.next then
			self:follow(node.next)
		else
			self:endTalk()
		end
	end
end

function Raid:follow(name)
	local shown = self.node
	if shown.ink then
		self:showInk(self.ink:choose(name))
		return
	end
	if self.talk then
		self.talk:jump(name)
		self.talk:update(0)
	end
	-- no say clip spoke for it
	if self.node == shown then
		self:showNode(name)
	end
end

function Raid:showEnding(name)
	self.state = "ending"
	Save.finish()
	self.finale = self:story(name)
	if not self.finale then
		self.hud:show("dialogue", false)
		self.hud:show("ending", true)
	end
end

function Raid:updateModules(dt)
	self.barks:update(dt)
	self.ui:update(dt)
	self.sfx:update(dt)
	-- A fight feeds effects its own time, which stops and slows with the blows
	if self.state ~= "battle" then
		self.fx:update(dt)
	end
end

function Raid:update(entity, delta)
	self:advance(entity, delta)
	local mode = self.pause and self:pointerMode()
	if mode then
		Mouse:set(mode)
	end
end

-- What the pointer is (mouse.lua): held while exploring and while notes are timed, a cursor kept in the
-- window wherever something can be clicked, free in pause and the debug panel
function Raid:pointerMode()
	if self.pause.open or (self.debug and self.debug.open) then
		return "free"
	end
	local state = self.state
	if state == "intro" or state == "cutscene" or state == "ending" then
		return "window"
	elseif state == "battle" then
		return self.battleView:pointer() and "window" or "held"
	elseif state == "play" or state == "engage" then
		return "held"
	end
end

function Raid:advance(entity, delta)
	if self.state == "loading" then
		self.name = entity:getName()
		self:setup(entity)
		return
	end
	if self.state == "leaving" then
		return
	end
	local dt = math.min(delta / 1000, 0.05)
	self:readKeys()
	Mouse:update()
	if self.debug then
		dt = self.debug:update(dt)
		if not dt then
			return
		end
	end
	if self.pause:update(delta / 1000) then
		self.sfx:update(dt)
		return
	end
	self:updateModules(dt)
	if self.state == "intro" or self.state == "play" then
		self.hud:text("hint", exploreHint())
	end
	self.hud:text("cardkeys", Input:say("&gt;&gt; Click or press Enter - 1 to 4 picks a chapter", "&gt;&gt; Press {a}"))
	self.hud:text("endingkeys",
		Input:say("Click or press Enter to play again from the first chapter",
			"Press {a} to play again from the first chapter"))
	Save.tick(dt)
	self.shutter:update(dt)
	if self.cue then
		self:lineClass(self.cue)
		if self.cue == "speaker-change" then
			self.plateAge = 0
		end
		self.cue = nil
	end
	self:popPlate(dt)
	-- Story sequences run alongside; a finished or waiting one costs nothing
	for _, key in ipairs({ "card", "talk", "finale" }) do
		if self[key] and not self[key]:update(dt) then
			self[key] = nil
		end
	end

	if self:pressed("RaidRestart") then
		self:restart()
		return
	end

	if self.state == "intro" then
		for i = 1, 4 do
			if self:pressed("RaidChoice" .. i) and Level.chapters[i] then
				-- jumping about is not saved over the game in the slot
				Save.detach()
				self:load(Level.chapters[i])
				return
			end
		end
		if (self:confirmed() or Mouse.clicked) and not self:skipTyping(true) then
			if self.card then
				self.card:resume()
				self.card:update(0)
			end
			self.hud:show("card", false)
			self.state = "play"
			if self.bossDown then
				self.actors.BossModel.animatedModel:setVisible(false)
				self:startCapture()
				return
			end
		end
	elseif self.state == "play" then
		self:updatePlay(dt)
		if self.state == "cutscene" then
			-- Reaching the goal has just placed the camera for the capture
			return
		end
	elseif self.state == "engage" then
		return
	elseif self.state == "battle" then
		self:updateBattle(dt)
		return
	elseif self.state == "cutscene" then
		self:updateCapture()
		return
	elseif self.state == "ending" then
		if (self:confirmed() or Mouse.clicked) and not self:skipTyping(true) then
			self:load(Level.firstScene)
		end
		return
	end

	self:followCamera()
end

function Raid:destroy(entity)
	if RaidDirector == self then
		RaidDirector = nil
	end
	if self.pause then
		self.pause.graphics:destroy()
	end
	-- the time played since the last save
	Save.write(true)
	if self.fx then
		self.fx:clear()
	end
	-- the debug panel may have gone with the level
	Mouse:release()
end

return Raid
