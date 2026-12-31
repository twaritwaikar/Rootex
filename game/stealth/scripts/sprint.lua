-- Sells the player's speed: a wider view while running (the sneak clip, locomotion.lua) and dust where the feet land.
-- Runs from actor.lua on PlayerModel; reads the pose, so it needs nothing from the director.
local Sprint = {}

local FOV_GAIN = 0.11 -- radians
local FAST = 3.0 -- metres per second

local speed, last, amount, baseFov = 0, nil, 0, nil
local down = { LeftToeBase = true, RightToeBase = true }

local function camera()
	local actor = RaidActors and RaidActors.Camera
	return actor and actor.camera
end

local function dust(x, y, z, vx, vz)
	for i = 1, 5 do
		local a, r = math.random() * 6.283, math.random() * 0.5
		RTX.VFX.Spawn({
			shape = "sprite", style = "smoke", pos = { x, y + 0.05, z },
			vel = { math.cos(a) * r - vx * 0.12, 0.25 + math.random() * 0.4, math.sin(a) * r - vz * 0.12 },
			drag = 2.5, size = 0.08, size1 = 0.34, life = 0.35 + math.random() * 0.25, add = 0.15,
			color = { 0.55, 0.52, 0.66, 0.5 }, seed = math.random() * 10,
		})
	end
end

function Sprint.update(entity, dt)
	local model = entity.animatedModel
	local hips = model:getBonePosition("Hips")
	if not hips or dt <= 0 then
		return
	end
	local vx, vz = 0, 0
	if last then
		vx, vz = (hips.x - last.x) / dt, (hips.z - last.z) / dt
	end
	last = { x = hips.x, z = hips.z }
	local now = math.sqrt(vx * vx + vz * vz)
	if now > 20 then -- a teleport
		now = 0
	end
	speed = speed + (now - speed) * math.min(1, dt * 10)

	local sprinting = model:getCurrentAnimation() == "sneak" and speed > FAST and model.visible
	amount = amount + ((sprinting and 1 or 0) - amount) * math.min(1, dt * (sprinting and 5 or 7))
	local view = camera()
	if view then
		if amount < 0.001 then
			-- Whatever else set the view (a fight, a cutscene) keeps it
			baseFov = nil
		else
			baseFov = baseFov or view:getFoV()
			view:setFoV(baseFov + FOV_GAIN * amount)
		end
	end

	local player = RaidActors and RaidActors.Player
	local floor = player and player.transform.position.y or 0
	for toe, was in pairs(down) do
		local p = model:getBonePosition(toe)
		if p then
			local is = p.y - floor < 0.09
			if is and not was and sprinting then
				dust(p.x, floor, p.z, vx, vz)
			end
			down[toe] = is
		end
	end
end

return Sprint
