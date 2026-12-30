-- Drives the post processing with the flow of the game: stronger in a fight, a jolt when a blow lands.
-- Set up by tools/post_entities.py; the look itself is in shaders/grade_pixel_shader.hlsl.
--
--   PostFx.setEnabled(false)   all post processing off (stays off across levels), true for on
--   PostFx.toggle()
--   PostFx.setStylised(false) the collage pass alone (grade and bloom stay); toggleStylised()
--   PostFx.setReflections(false), PostFx.setLampShadows(false), PostFx.setAmbientOcclusion(false)
--   PostFx.impact(0.8)         a jolt of the given strength, 0 to 1
local Post = class("PostFx")

-- The debug panel may have made the table first
PostFx = PostFx or { enabled = true, jolt = 0 }
for _, name in ipairs({ "stylise", "reflections", "lampShadows", "ao", "aoFine" }) do
	if PostFx[name] == nil then
		PostFx[name] = true
	end
end

function PostFx.setStylised(on)
	PostFx.stylise = on and true or false
end

function PostFx.toggleStylised()
	PostFx.setStylised(not PostFx.stylise)
end

function PostFx.setReflections(on)
	PostFx.reflections = on and true or false
end

function PostFx.setLampShadows(on)
	PostFx.lampShadows = on and true or false
end

function PostFx.setAmbientOcclusion(on)
	PostFx.ao = on and true or false
end

function PostFx.setEnabled(enabled)
	PostFx.enabled = enabled and true or false
end

function PostFx.toggle()
	PostFx.setEnabled(not PostFx.enabled)
end

function PostFx.impact(strength)
	PostFx.jolt = math.max(PostFx.jolt, math.min(strength or 1, 1))
end

function Post:initialize(entity)
	self.exports = {}
end

function Post:begin(entity)
	self.combat = 0
	self.health = nil
	PostFx.jolt = 0
	-- A little above the flat ambient the probes replace, so that figures read in these dim levels
	RTX.SetEnvironmentStrength(1.5)
end

local function health(battle)
	local total = battle.player.hp
	for _, enemy in ipairs(battle.enemies) do
		total = total + enemy.hp
	end
	return total
end

function Post:update(entity, delta)
	local director = RaidDirector
	local camera = RaidActors and RaidActors.Camera and RaidActors.Camera.camera
	if not director or not camera then
		return
	end
	local dt = math.min(delta / 1000, 0.05)

	local battle = director.state == "battle" and director.battleView and director.battleView.battle
	if battle then
		local now = health(battle)
		if self.health and now < self.health then
			PostFx.impact(0.35 + (self.health - now) / battle.player.maxHp * 1.6)
		end
		self.health = now
	else
		self.health = nil
	end
	if director.state == "caught" and self.state ~= "caught" then
		PostFx.impact(1)
	end
	self.state = director.state

	local target = battle and 1 or 0
	self.combat = self.combat + (target - self.combat) * math.min(dt * 4, 1)
	PostFx.jolt = math.max(0, PostFx.jolt - dt * 2.4)

	camera:setPostProcessing({
		isPostProcessing = PostFx.enabled,
		isPlanarReflections = PostFx.reflections,
		isLampShadows = PostFx.lampShadows,
		isASSAO = PostFx.ao,
		-- ASSAO quality: 2 is high, 0 costs about half as much
		assaoQualityLevel = PostFx.aoFine and 2 or 0,
		gradeStylise = PostFx.stylise and 1 or 0,
		gradeCombat = self.combat,
		gradeImpact = PostFx.jolt,
		bloomValue = 1.7 + 0.3 * self.combat + 0.5 * PostFx.jolt,
	})
end

function Post:destroy(entity)
end

return Post
