-- The level's director: input, player, camera, game flow and HUD. Sits on the level's root entity.
local folder = "game/stealth/scripts/"
local Config = dofile(folder .. "config.lua")
local Hud = dofile(folder .. "hud.lua")
local Anim = dofile(folder .. "anim.lua")
local Locomotion = dofile(folder .. "locomotion.lua")
local View = dofile("game/stealth/battle/view.lua")
local Modules = dofile(folder .. "modules.lua")
local Beats = dofile("game/stealth/battle/beats.lua")
Beats.register(dofile("game/stealth/battle/clips_story.lua"))
local Debug = dofile(folder .. "debug.lua")
local Barks = dofile(folder .. "barks.lua")
local Settings = dofile(folder .. "settings.lua")
local Ink = dofile(folder .. "ink.lua")
-- The current chapter and the modules which read it, loaded once the scene's name is known
local Level, World, Wardens

local KEYS = {
	"RaidForward", "RaidBack", "RaidLeft", "RaidRight", "RaidRun", "RaidRunRight", "RaidStrike",
	"RaidRestart", "RaidEscape", "RaidConfirm", "RaidSpace", "RaidChoice1", "RaidChoice2",
	"RaidChoice3", "RaidChoice4", "RaidChoice5", "RaidChoice6", "RaidParry", "RaidUp", "RaidDown", "RaidDodge",
}
local EXPLORE_HINT = "WASD move - C crouch - Shift run - Mouse look - E shadow strike (from behind, in shadow) - Esc mouse - R restart"
-- What the player has earned, kept from level to level
RaidProgress = RaidProgress or { level = 1, xp = 0 }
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
		visibility = 0, running = false,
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
	Locomotion.reset(actors.PlayerModel, "idle")
	self.yaw, self.pitch = 0, Config.camera.startPitch
	self.wardens = Wardens.create(actors)
	self.hud = Hud.create(actors.HUD)
	self.barks = Barks.create(self.hud, self.sfx, Config.warden.alertAt)
	Settings.reached(Level.chapter, RaidProgress)
	self.keys = {}
	for _, name in ipairs(KEYS) do
		-- Keys already held when the level loads don't count as presses
		self.keys[name] = { down = RTX.Input.IsPressed(name), pressed = false }
	end
	self.crouch = assert(loadfile(folder .. "crouch.lua"))(Config, self)
	self.chase = assert(loadfile(folder .. "follow.lua"))(Config.camera).new()
	self.restFov = self.actors.Camera.camera:getFoV()
	self.wantMouse = true
	RTX.SetMouseCaptured(true)

	self.hud:text("title", Level.title)
	for i = 1, 4 do
		self.hud:text("card" .. i, Level.opening[i] or "")
	end
	self.hud:text("objective", Level.objective)
	self.hud:text("hint", EXPLORE_HINT)
	self.state = "intro"
	-- F1 or `: the debug panel
	self.debug = Debug.attach(self, { config = Config, level = Level, world = World, wardens = Wardens }, entity)
	self.card = self:story("card_" .. self.name)
	local preview = os.getenv("RTX_SEQUENCE")
	if preview then
		self:previewSequence(preview:match("([^/\\]+)%.seq%.json$") or preview)
	end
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
		for _, id in ipairs({ "topleft", "hint", "objective" }) do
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

function Raid:readKeys()
	for name, key in pairs(self.keys) do
		-- test scripts hold keys down through director.held[key] = true
		local down = RTX.Input.IsPressed(name) or (self.held and self.held[name]) or false
		key.pressed = (down and not key.down) or self.injected[name] or false
		key.down = down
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

	local run = length > 0 and (keys.RaidRun.down or keys.RaidRunRight.down)
	local crouched = self.crouch:update(run)
	player.crouched = crouched
	player.running, player.walking = false, false
	local oldX, oldZ, oldYaw, oldPace = player.x, player.z, player.yaw, player.pace or 0
	local ik = self.actors.PlayerModel.animatedModel:isIKEnabled()
	local speed = 0
	if length > 0 then
		player.running, player.walking = run, not run and not crouched
		speed = run and settings.runSpeed or (crouched and settings.crouchSpeed or settings.walkSpeed)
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
		-- Crouched, the player keeps facing where the camera looks and steps sideways or back
		local facing = crouched and self.yaw or World.yawTo(dx, dz)
		local off = math.abs((facing - player.yaw + math.pi) % (2 * math.pi) - math.pi)
		-- Turns quickly at first and settles into the new heading
		local turn = ik and math.min(settings.turnSpeed, off * 14 + 1) or settings.turnSpeed
		player.yaw = World.turnToward(player.yaw, facing, turn * dt)
	end
	-- the direction of travel as the body sees it
	local bx, bz = World.forward(player.yaw)
	Locomotion.update(self.actors.PlayerModel, dt, {
		moving = length > 0, run = run, crouched = crouched, speed = covered, top = speed,
		forward = dx * bx + dz * bz, right = dz * bx - dx * bz,
		stride = not run and not crouched and settings.walkStride or 1,
	})
	-- Leans into turns and into speeding up or slowing down
	local roll, pitch = 0, 0
	if ik and dt > 0 and not crouched then
		local turned = (player.yaw - oldYaw + math.pi) % (2 * math.pi) - math.pi
		roll = World.clamp(turned / dt * covered * 0.006, -0.12, 0.12)
		pitch = -World.clamp((player.pace - oldPace) / dt * 0.006, -0.08, 0.1)
	end
	local ease = 1 - math.exp(-8 * dt)
	player.roll = (player.roll or 0) + (roll - (player.roll or 0)) * ease
	player.pitch = (player.pitch or 0) + (pitch - (player.pitch or 0)) * ease
	self.sfx:footsteps(self.actors.PlayerModel.animatedModel:getStepCount(), length > 0, player.running, crouched)
	self:placePlayer()
end

function Raid:placeCamera(x, y, z, yaw, pitch)
	local transform = self.actors.Camera.transform
	transform:setPosition(World.vec(x, y, z))
	transform:setRotation(yaw, pitch, 0)
end

function Raid:followCamera()
	local settings = Config.camera
	if self.wantMouse and RTX.IsMouseCaptured() then
		local delta = RTX.GetMouseDelta()
		self.yaw = self.yaw - delta.x * settings.sensitivity
		self.pitch = World.clamp(self.pitch - delta.y * settings.sensitivity, settings.minPitch, settings.maxPitch)
	end

	local px, ty, pz = self.player.x, settings.targetHeight, self.player.z
	local dt = self.cameraDt or 0
	local ox, oz = self.chase:update(px, pz, dt)
	local fx, fz = World.forward(self.yaw)
	local flat = math.cos(self.pitch)
	local ax, ay, az = fx * flat, math.sin(self.pitch), fz * flat
	local longest = settings.distance
	if ay > 0 then
		-- Looking up: stay above the floor
		longest = math.min(longest, (ty - 0.3) / ay)
	end
	-- What the player's place on screen depends on
	local view = {
		fx = fx, fz = fz, pitch = self.pitch, distance = math.min(longest, self.reach or longest),
		fov = self.actors.Camera.camera:getFoV(), restFov = self.restFov, shoulder = settings.shoulder or 0,
		rise = (self.player.height or Config.player.chestHeight) - ty,
	}
	ox, oz = self.chase.soften(view, ox, oz)
	ox, oz = self.chase:clear(World, px, ty, pz, ox, oz, dt)
	local function room()
		local tx, tz = px + ox, pz + oz
		local hit = World.raycast(tx, ty, tz, tx - ax * longest, ty - ay * longest, tz - az * longest)
		return hit and math.max(0.3, hit.distance - settings.wallMargin) or longest
	end
	local distance = room()
	-- A camera pushed close by a wall leaves less room to drift. Trailing less moves the camera, which
	-- may bring it closer again, so look again until the two agree
	for _ = 1, 4 do
		view.distance = math.min(view.distance, distance)
		local lx, lz = self.chase.limit(view, ox, oz)
		if lx == ox and lz == oz then
			break
		end
		ox, oz = lx, lz
		distance = room()
	end
	self.trailX, self.trailZ = ox, oz
	local tx, tz = px + ox, pz + oz
	-- In at once, so that it never sits inside a wall, but out gently: a ray grazing a post hits and
	-- misses on alternate frames, which made the picture jump
	if self.reach and distance > self.reach then
		distance = self.reach + (distance - self.reach) * (1 - math.exp(-5 * (self.cameraDt or 0)))
	end
	self.reach = distance
	self:placeCamera(tx - ax * distance, ty - ay * distance, tz - az * distance, self.yaw, self.pitch)
end

function Raid:updatePlay(dt)
	local player = self.player
	self.cameraDt = dt
	self:movePlayer(dt)
	local crouched = player.crouched
	player.height = crouched and Config.player.crouchChestHeight or Config.player.chestHeight
	player.visibility = World.visibility(player.x, player.height, player.z, self.wardens)
		* (crouched and Config.player.crouchVisibility or 1)
	local hidden = player.visibility < Config.light.shadowThreshold
	self.hidden = hidden

	local engaged, spotted = Wardens.update(self.wardens, player, dt)
	self:lookAround()
	self.barks:explore(Level.chapter, View.Data.chapters[Level.chapter].enemies, self.wardens, dt)
	-- Stepping out of the dark, but not on every flicker along the edge of a lamp's light
	if hidden then
		self.darkFor = (self.darkFor or 0) + dt
	else
		if (self.darkFor or 0) > 0.6 then
			self.sfx:play("exposed")
		end
		self.darkFor = 0
	end
	local chased = false
	for _, warden in ipairs(self.wardens) do
		chased = chased or warden.chasing
	end
	self.sfx:loop("chasing", chased)
	if spotted then
		self.sfx:play("detected")
		self.fx:play("ambush", { x = spotted.x, y = 2.1, z = spotted.z })
	end
	if engaged then
		self:startBattle(engaged, "spotted")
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
		if hidden then
			prompt = "E - Shadow strike"
			if self:pressed("RaidStrike") then
				self:startBattle(target, "ambush")
				return
			end
		else
			prompt = "Step into shadow to strike"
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
	self.crouch.on, player.crouched = false, false
	player.pace, player.roll, player.pitch = 0, 0, 0
	self.fighting = warden
	-- a fight ends on a camera looking straight at the player again
	self.chase:reset()
	self.reach = nil
	-- the fight is staged at a spot of its own; both go back to where it started
	self.origin = { player.x, player.z, warden and warden.x, warden and warden.z }
	self.battleView = View.create({
		config = Config, World = World, arenas = self.name, chapter = Level.chapter, enemy = enemy, opening = opening,
		boss = not warden, level = math.max(chapter.level, RaidProgress.level), xp = RaidProgress.xp,
		stage = Level.stage, stageRoot = actors.BossStage,
		player = { name = "hero", root = actors.Player, model = actors.PlayerModel, x = player.x, z = player.z },
		foe = foe, camera = actors.Camera, light = actors.KeyLight, guitar = actors.Guitar, hud = self.hud,
		ui = self.ui, sfx = self.sfx, fx = self.fx,
	})
	self.barks:watch(self.battleView, Level.chapter, enemy)
	self.state = "battle"
	for _, id in ipairs({ "topleft", "objective" }) do
		self.hud:show(id, false)
	end
	self.hud:text("prompt", "")
	self.hud:overlay(true)
end

function Raid:updateBattle(dt)
	local view = self.battleView
	view:update(dt, function(name) return self:pressed(name) end)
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
	Locomotion.reset(self.actors.PlayerModel, "idle")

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
		self.hud:show("topleft", true)
		self.hud:show("objective", true)
		self.hud:text("hint", EXPLORE_HINT)
		self.state = "play"
	else
		self.actors.BossModel.animatedModel:setVisible(false)
		self.hud:show("objective", true)
		self:startCapture()
	end
end

function Raid:updateMeters()
	local alert = 0
	for _, warden in ipairs(self.wardens) do
		alert = math.max(alert, warden.suspicion)
	end
	local hidden = self.player.visibility < Config.light.shadowThreshold
	self.hud:text("status", hidden and "Hidden" or "Exposed")
	self.hud:style("status", "color", hidden and "#8fa8ff" or "#f0b35a")
	self.hud:text("vislabel", self.player.crouched and "// VISIBILITY - CROUCHED" or "// VISIBILITY")
	self.hud:bar("visfill", self.player.visibility)
	self.hud:bar("alertfill", alert)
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

	self.hud:show("topleft", false)
	self.hud:show("hint", false)
	self.hud:text("prompt", "")
	self.hud:text("objective", "")
	self.barks:clear()
	self.hud:show("dialogue", true)
	self.state = "cutscene"
	-- Lines and choices come from the chapter's Ink story if it has one, else from say clips of the
	-- sequence, else from the level's own dialogue
	self.node = nil
	self.talk = self:story("dialogue_" .. self.name)
	self.inkPath = "game/stealth/story/" .. self.name .. ".ink"
	local problem
	self.ink, problem = Ink.open(self.inkPath)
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
		if #node.choices > 2 then
			print("[ink] " .. self.inkPath .. ": only 2 of " .. #node.choices .. " choices fit on screen")
		end
		choices = {}
		for i = 1, math.min(#node.choices, 2) do
			choices[i] = { text = self:rml(node.choices[i]), next = i }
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
	for i = 1, 2 do
		local choice = node.choices and node.choices[i]
		self.hud:text("choice" .. i, choice and (i .. ".  " .. choice.text) or "")
	end
	local footer = "Press Enter"
	if node.choices then
		footer = node.choices[2] and "Press 1 or 2" or "Press 1"
	elseif not node.next then
		footer = "To be continued - press Enter"
	end
	self.hud:text("continue", footer)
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
	if self:skipTyping(self:confirmed() or self:pressed("RaidChoice1") or self:pressed("RaidChoice2")) then
		return
	end
	if node.choices then
		for i = 1, 2 do
			if node.choices[i] and self:pressed("RaidChoice" .. i) then
				self:follow(node.choices[i].next)
				return
			end
		end
	elseif self:confirmed() then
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
	if self.debug then
		dt = self.debug:update(dt)
		if not dt then
			return
		end
	end
	self:updateModules(dt)
	if self.cue then
		self:lineClass(self.cue)
		self.cue = nil
	end
	-- Story sequences run alongside; a finished or waiting one costs nothing
	for _, key in ipairs({ "card", "talk", "finale" }) do
		if self[key] and not self[key]:update(dt) then
			self[key] = nil
		end
	end

	if self:pressed("RaidEscape") then
		self.wantMouse = not self.wantMouse
		RTX.SetMouseCaptured(self.wantMouse)
	end
	if self:pressed("RaidRestart") then
		self:restart()
		return
	end

	if self.state == "intro" then
		for i = 1, 4 do
			if self:pressed("RaidChoice" .. i) and Level.chapters[i] then
				self:load(Level.chapters[i])
				return
			end
		end
		if self:confirmed() and not self:skipTyping(true) then
			if self.card then
				self.card:resume()
				self.card:update(0)
			end
			self.hud:show("card", false)
			self.state = "play"
		end
	elseif self.state == "play" then
		self:updatePlay(dt)
		if self.state == "cutscene" then
			-- Reaching the goal has just placed the camera for the capture
			return
		end
	elseif self.state == "battle" then
		self:updateBattle(dt)
		return
	elseif self.state == "cutscene" then
		self:updateCapture()
		return
	elseif self.state == "ending" then
		if self:confirmed() and not self:skipTyping(true) then
			self:load(Level.firstScene)
		end
		return
	end

	self:followCamera()
	self:updateMeters()
end

function Raid:destroy(entity)
	if RaidDirector == self then
		RaidDirector = nil
	end
	if self.fx then
		self.fx:clear()
	end
	RTX.SetMouseCaptured(false)
end

return Raid
