-- The crouch button (C or left Ctrl, a toggle). Crouched the player is slower, silent and harder to
-- see, and low enough for benches and low walls to hide them. Running stands them up. The clips are
-- locomotion.lua's.
--
--   local crouch = loadfile(...)(Config, director)
--   crouch:update(running) -> crouched        every frame while exploring, before moving
local Config, director = ...

local Crouch = { on = false }
Crouch.__index = Crouch

local function create()
	-- gainput codes: C and left Ctrl
	for name, button in pairs({ RaidCrouch = 67, RaidCrouchAlt = 130 }) do
		RTX.Input.MapBool(name, 1, button)
		director.keys[name] = { down = RTX.Input.IsPressed(name), pressed = false }
	end
	return setmetatable({}, Crouch)
end

function Crouch:update(running)
	if director:pressed("RaidCrouch") or director:pressed("RaidCrouchAlt") then
		self.on = not self.on
	elseif self.on and running then
		self.on = false
	end
	return self.on
end

return create()
