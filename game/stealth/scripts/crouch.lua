-- The crouch button (C or left Ctrl, a toggle). Crouched the player is slower, silent and harder to
-- see, and low enough for benches and low walls to hide them. Running stands them up.
--
--   local crouch = loadfile(...)(Config, director)
--   crouch:update(dt, running) -> crouched        every frame while exploring, before moving
--   crouch:animate(model, ahead, side)            picks the clip; ahead and side are -1, 0 or 1
local Config, director = ...
local Anim = dofile("game/stealth/scripts/anim.lua")

local Crouch = { on = false, settling = 0 }
Crouch.__index = Crouch

-- Ground speed (m/s) each loop covers at speed 1. The character is drawn mirrored, so the clip
-- named Left steps to the player's right.
local STRIDE = { crouchWalk = 1.73, crouchWalkBack = 1.25, crouchWalkLeft = 1.38, crouchWalkRight = 1.2 }

local function create()
	-- gainput codes: C and left Ctrl
	for name, button in pairs({ RaidCrouch = 67, RaidCrouchAlt = 130 }) do
		RTX.Input.MapBool(name, 1, button)
		director.keys[name] = { down = RTX.Input.IsPressed(name), pressed = false }
	end
	return setmetatable({}, Crouch)
end

-- The clip into or out of the crouch, played out unless the player moves off first
function Crouch:set(on)
	if on == self.on then
		return
	end
	self.on = on
	local name, speed = on and "standToCrouch" or "crouchToStand", on and 1.8 or 1.3
	local model = director.actors.PlayerModel
	if Anim.has(name) then
		Anim.once(model, name, 0.12, speed)
		self.settling = Anim.duration(model, name) / speed - 0.1
	end
end

function Crouch:update(dt, running)
	self.settling = math.max(0, self.settling - dt)
	if director:pressed("RaidCrouch") or director:pressed("RaidCrouchAlt") then
		self:set(not self.on)
	elseif self.on and running then
		self.on, self.settling = false, 0
	end
	return self.on
end

function Crouch:animate(model, ahead, side)
	if ahead == 0 and side == 0 then
		if self.settling <= 0 then
			Anim.loop(model, self.on and "crouch" or "breathe", 0.25)
		end
		return
	end
	self.settling = 0
	local name = (ahead > 0 and "crouchWalk") or (ahead < 0 and "crouchWalkBack")
		or (side > 0 and "crouchWalkLeft") or "crouchWalkRight"
	if not Anim.has(name) then
		name = "sneak"
	end
	Anim.loop(model, name, 0.22, Config.player.crouchSpeed / (STRIDE[name] or Config.stride.sneak))
end

return create()
