-- Gameplay tuning. Level geometry, lamp positions and patrol routes live in tools/build_level.py.
return {
	player = {
		-- The player is always crouched (locomotion.lua). The steps keep pace with the ground, so speed
		-- and stride set the cadence: about 0.8 cycles a second walking, 1 running
		walkSpeed = 1.5,
		runSpeed = 4.0, -- wardens chase at 3.3
		runStride = 1.15, -- longer steps than the sneak clip's
		radius = 0.35,
		turnSpeed = 12.0, -- radians per second
		chestHeight = 0.95, -- what wardens look for
	},
	camera = {
		distance = 5.0,
		targetHeight = 1.4, -- the player is crouched
		-- radians a second with the arrows held, at the middle "Look speed" setting
		turnSpeed = 2.6,
		tiltSpeed = 1.4,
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
	warden = {
		walkSpeed = 1.0,
		chaseSpeed = 3.3,
		runStride = 0.8, -- shorter steps than the run clip, which is faster than a chase
		engageRange = 1.9, -- a chasing warden this close starts the fight
		giveUpSeconds = 4.0, -- out of sight this long ends the chase
		turnSpeed = 2.6,
		pause = 1.4, -- seconds spent at each waypoint
		eyeHeight = 1.55,
		viewDistance = 9.0,
		viewHalfAngle = 0.65, -- radians
		lanternRange = 10.0,
		lanternHalfAngle = 0.52,
		fillRate = 0.5, -- suspicion a second, more up close; light makes no difference
		drainRate = 0.25,
		alertAt = 0.3, -- suspicion at which a warden stops and turns to look
		hearRadius = 5.0, -- running players are heard inside this
		hearRate = 0.5,
		strikeRange = 1.8,
		strikeBehind = -0.25, -- dot(warden forward, to player) must be below this
		radius = 0.35,
	},
	caughtSeconds = 2.8,
	-- Fights to the music's beat (battle/rhythm_view.lua); latency in milliseconds is taken off every
	-- press, for a screen or keyboard which is slow. The sound device's own delay is already counted
	rhythm = { latency = 0 },
	-- The ether combat (battle/ether_view.lua): the track each skill follows (1 Drums, 2 Bass, 3 Guitar,
	-- 4 Synth, 5 Piano, 6 Choir) and the difficulty, 1 to 4: the grid notes land on (battle/ether_data.lua)
	ether = { strike = 1, rage = 3, flood = 6, difficulty = 1 },
	-- The rally combat (battle/rally_view.lua): the enemy's level, 1 to 4 (battle/rally_data.lua); what the enemy
	-- plays (1 its own choice, then the tune, drums, guitar, bass, synth, piano, choir); the timing shift in ms,
	-- which moves the fight against the sound; whether the kick is lifted
	rally = { level = 1, plays = 1, offset = 0, kick = true, hit = 1, aura = 1 },
}
