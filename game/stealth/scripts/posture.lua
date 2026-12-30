-- The player's semi-alert half crouch while exploring, laid over whatever clip plays: the hips sink
-- with the feet left where the clip has them (so nothing slides) and the back leans in, the head kept
-- level. Fights clear it: they have stances of their own.
--
--   Posture.apply(animatedModel) / Posture.clear(animatedModel)
local Config = dofile("game/stealth/scripts/config.lua")

local Posture = {}

local function turn(model, bone, pitch)
	-- about the character's right axis: negative leans forward
	model:setPoseTurn(bone, RTX.Vector3.new(pitch, 0, 0))
end

function Posture.apply(model)
	local lean = Config.player.stanceLean
	model:setPoseShift(RTX.Vector3.new(0, -Config.player.stanceDrop, 0))
	turn(model, "Spine", -lean * 0.65)
	turn(model, "Spine1", -lean * 0.35)
	turn(model, "Neck", lean * 0.4)
	turn(model, "Head", lean * 0.4)
end

function Posture.clear(model)
	model:clearPose()
end

return Posture
