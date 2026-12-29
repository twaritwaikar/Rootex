-- The level's director: input, player, camera, game flow and HUD. Sits on the level's root entity.
local folder = "game/stealth/scripts/"
local Config = dofile(folder .. "config.lua")
local Hud = dofile(folder .. "hud.lua")
-- The current chapter and the modules which read it, loaded once the scene's name is known
local Level, World, Wardens

local KEYS = {
	"RaidForward", "RaidBack", "RaidLeft", "RaidRight", "RaidRun", "RaidRunRight", "RaidStrike",
	"RaidRestart", "RaidEscape", "RaidConfirm", "RaidSpace", "RaidChoice1", "RaidChoice2",
	"RaidChoice3", "RaidChoice4",
}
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
	local names = { "Player", "PlayerModel", "Camera", "HUD", "Npc", "NpcModel", "KeyLight" }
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
	World.ignore = actors.Player.scene

	self.player = {
		x = Level.start[1], z = Level.start[2], yaw = 0,
		visibility = 0, running = false, animation = "idle",
	}
	self.yaw, self.pitch = 0, Config.camera.startPitch
	self.wardens = Wardens.create(actors)
	self.hud = Hud.create(actors.HUD)
	self.keys = {}
	for _, name in ipairs(KEYS) do
		-- Keys already held when the level loads don't count as presses
		self.keys[name] = { down = RTX.Input.IsPressed(name), pressed = false }
	end
	self.wantMouse = true
	RTX.SetMouseCaptured(true)

	self.hud:text("title", Level.title)
	for i = 1, 4 do
		self.hud:text("card" .. i, Level.opening[i] or "")
	end
	self.hud:text("objective", Level.objective)
	self.state = "intro"
end

function Raid:readKeys()
	for name, key in pairs(self.keys) do
		local down = RTX.Input.IsPressed(name)
		key.pressed = down and not key.down
		key.down = down
	end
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

function Raid:animatePlayer(name)
	if self.player.animation ~= name then
		self.player.animation = name
		local model = self.actors.PlayerModel.animatedModel
		model:setAnimation("Armature|" .. name)
		-- Play the steps at the pace the player actually covers ground
		local speed = Config.player[name .. "Speed"]
		model:setSpeedMultiplier(speed and speed / Config.stride[name] or 1)
	end
end

function Raid:placePlayer()
	local player = self.player
	self.actors.Player.transform:setPosition(World.vec(player.x, 0, player.z))
	self.actors.PlayerModel.transform:setRotation(player.yaw + Config.modelYawOffset, 0, 0)
end

function Raid:movePlayer(dt)
	local player, keys, settings = self.player, self.keys, Config.player
	local ahead = (keys.RaidForward.down and 1 or 0) - (keys.RaidBack.down and 1 or 0)
	local side = (keys.RaidRight.down and 1 or 0) - (keys.RaidLeft.down and 1 or 0)
	local fx, fz = World.forward(self.yaw)
	-- Right of the camera is (-fz, fx)
	local dx, dz = fx * ahead - fz * side, fz * ahead + fx * side
	local length = math.sqrt(dx * dx + dz * dz)

	player.running = false
	if length > 0 then
		player.running = keys.RaidRun.down or keys.RaidRunRight.down
		local speed = player.running and settings.runSpeed or settings.walkSpeed
		dx, dz = dx / length, dz / length
		local x, z = player.x + dx * speed * dt, player.z + dz * speed * dt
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
		player.yaw = World.turnToward(player.yaw, World.yawTo(dx, dz), settings.turnSpeed * dt)
		self:animatePlayer(player.running and "run" or "walk")
	else
		self:animatePlayer("idle")
	end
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

	local tx, ty, tz = self.player.x, settings.targetHeight, self.player.z
	local fx, fz = World.forward(self.yaw)
	local flat = math.cos(self.pitch)
	local ax, ay, az = fx * flat, math.sin(self.pitch), fz * flat
	local distance = settings.distance
	if ay > 0 then
		-- Looking up: stay above the floor
		distance = math.min(distance, (ty - 0.3) / ay)
	end
	local hit = World.raycast(tx, ty, tz, tx - ax * distance, ty - ay * distance, tz - az * distance)
	if hit then
		distance = math.max(0.3, hit.distance - settings.wallMargin)
	end
	self:placeCamera(tx - ax * distance, ty - ay * distance, tz - az * distance, self.yaw, self.pitch)
end

function Raid:updatePlay(dt)
	local player = self.player
	self:movePlayer(dt)
	player.visibility = World.visibility(player.x, Config.player.chestHeight, player.z, self.wardens)
	local hidden = player.visibility < Config.light.shadowThreshold

	if Wardens.update(self.wardens, player, dt) then
		self.state = "caught"
		self.timer = Config.caughtSeconds
		self:animatePlayer("idle")
		self.hud:show("caught", true)
		self.hud:text("prompt", "")
		return
	end

	local prompt = ""
	local target = Wardens.behind(self.wardens, player)
	if target then
		if hidden then
			prompt = "E - Shadow strike"
			if self:pressed("RaidStrike") then
				Wardens.putToSleep(target)
				prompt = ""
			end
		else
			prompt = "Step into shadow to strike"
		end
	end
	self.hud:text("prompt", prompt)

	local gx, gz = player.x - Level.goal[1], player.z - Level.goal[2]
	if gx * gx + gz * gz < Level.goal[3] * Level.goal[3] then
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
	self.hud:bar("visfill", self.player.visibility)
	self.hud:bar("alertfill", alert)
end

function Raid:startCapture()
	local player, stage = self.player, Level.cutscene
	local nx, nz = stage.npc[1], stage.npc[2]
	player.x, player.z = stage.player[1], stage.player[2]
	player.yaw = World.yawTo(nx - player.x, nz - player.z)
	self:placePlayer()
	self:animatePlayer("idle")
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
	self.hud:show("dialogue", true)
	self.state = "cutscene"
	self:showNode("start")
end

function Raid:showNode(name)
	local node = Level.dialogue[name]
	self.node = node
	self.hud:text("speaker", node.speaker)
	self.hud:text("line", node.line)
	for i = 1, 2 do
		local choice = node.choices and node.choices[i]
		self.hud:text("choice" .. i, choice and (i .. ".  " .. choice.text) or "")
	end
	local footer = "Press Enter"
	if node.choices then
		footer = "Press 1 or 2"
	elseif not node.next then
		footer = "To be continued - press Enter"
	end
	self.hud:text("continue", footer)
end

function Raid:updateCapture()
	local node = self.node
	if node.choices then
		for i = 1, 2 do
			if self:pressed("RaidChoice" .. i) then
				self:showNode(node.choices[i].next)
				return
			end
		end
	elseif self:confirmed() then
		if node.next then
			self:showNode(node.next)
		elseif Level.nextScene then
			self:load(Level.nextScene)
		else
			self.hud:show("dialogue", false)
			self.hud:show("ending", true)
			self.state = "ending"
		end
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
		if self:confirmed() then
			self.hud:show("card", false)
			self.state = "play"
		end
	elseif self.state == "play" then
		self:updatePlay(dt)
		if self.state == "cutscene" then
			-- Reaching the goal has just placed the camera for the capture
			return
		end
	elseif self.state == "caught" then
		self.timer = self.timer - dt
		if self.timer <= 0 then
			self:restart()
			return
		end
	elseif self.state == "cutscene" then
		self:updateCapture()
		return
	elseif self.state == "ending" then
		if self:confirmed() then
			self:load(Level.firstScene)
		end
		return
	end

	self:followCamera()
	self:updateMeters()
end

function Raid:destroy(entity)
	RTX.SetMouseCaptured(false)
end

return Raid
