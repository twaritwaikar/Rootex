-- Gameplay tuning. Level geometry, lamp positions and patrol routes live in tools/build_level.py.
return {
	player = {
		-- An unhurried walk whose feet don't slide: the steps keep pace with the ground, so speed and
		-- stride set the cadence (about 0.64 cycles a second)
		walkSpeed = 1.3,
		walkStride = 1.25, -- longer steps than the clip's
		runSpeed = 5.4,
		radius = 0.35,
		turnSpeed = 12.0, -- radians per second
		chestHeight = 1.1,
		crouchSpeed = 1.15,
		crouchChestHeight = 0.65, -- what lamps and wardens look for: low walls hide a crouched player
		crouchVisibility = 0.6, -- share of the light on a crouched player which gives them away
	},
	camera = {
		distance = 5.0,
		targetHeight = 1.6,
		sensitivity = 0.0028, -- radians per pixel
		startPitch = -0.25,
		minPitch = -1.0,
		maxPitch = 0.35,
		wallMargin = 0.3,
		drift = 0.1, -- most the player moves from their place on screen, as a share of its width or height
		followRate = 8, -- the spring which catches up with the player, per second; lower trails further
		followDepth = 0.8, -- most it trails toward or away from the camera, metres
	},
	-- Ground speed (m/s) which fight scripts' rates for the run clip assume (anim.lua). Walking about,
	-- locomotion.lua measures the clips instead
	stride = { run = 3.2 },
	-- Added to the yaw of character models, in case a model faces the other way (use math.pi)
	modelYawOffset = 0.0,
	light = {
		moon = 0.08, -- visibility everywhere
		falloff = 0.6, -- fraction of a lamp's range over which visibility fades to nothing
		shadowThreshold = 0.3, -- below this the player is hidden
	},
	warden = {
		walkSpeed = 1.0,
		chaseSpeed = 3.3,
		runStride = 0.8, -- shorter steps than the run clip, which is faster than a chase
		engageRange = 1.9, -- a chasing warden this close starts the fight
		giveUpSeconds = 4.0, -- out of sight this long ends the chase
		turnSpeed = 2.6,
		pause = 1.4, -- seconds spent at each waypoint
		eyeHeight = 1.55,
		viewDistance = 11.0,
		viewHalfAngle = 0.65, -- radians
		lanternRange = 10.0,
		lanternHalfAngle = 0.52,
		closeDistance = 1.8, -- always seen inside the view cone, even in the dark
		seeNear = 0.1, -- visibility needed to be seen up close
		seeFar = 0.55, -- and at the far end of the view distance
		fillRate = 0.8,
		drainRate = 0.25,
		alertAt = 0.3, -- suspicion at which a warden stops and turns to look
		hearRadius = 5.0, -- running players are heard inside this
		hearRate = 0.5,
		stepRadius = 2.2, -- walking upright is heard inside this; crouched steps are silent
		stepRate = 0.25,
		strikeRange = 1.8,
		strikeBehind = -0.25, -- dot(warden forward, to player) must be below this
		radius = 0.35,
	},
	caughtSeconds = 2.8,
	-- Fights to the music's beat (battle/rhythm_view.lua); latency in milliseconds is taken off every
	-- press, for a screen or keyboard which is slow. The sound device's own delay is already counted
	rhythm = { enabled = true, latency = 0 },
}
