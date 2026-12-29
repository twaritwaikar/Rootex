-- Effect recipes, layered from three things:
--   * Effekseer effects (fx/effekseer/, written by gen_efk.py): flashes, shockwaves, crescents, smoke
--   * the engine's instanced particles (CPUParticlesComponent on the FxParticles entity): sparks, shards, dust
--   * RTX.VFX primitives (rootex/framework/systems/vfx_system.h): brush strokes, trails, glyphs, screen effects
-- Effekseer plays in real time; the other two follow the dt given to update()
--
--   local Fx = dofile("game/stealth/fx/fx.lua")   -- or dofile of battle/fx.lua, the same table
--   local fx = Fx.create(rootEntity)
--   local handle = fx:play(name, {x=,y=,z=}, opts)  -- pos is usually the target's chest
--   fx:update(dt)        -- seconds, every frame. Pass the slowed or stopped dt: effects follow it
--   fx:stop(handle)      -- or fx:stop("sleep_z"); fx:clear() removes everything
--   fx:screen("flash"|"desaturate"|"chromatic"|"blur"|"vignette"|"speedLines"|"tint", amount, seconds, color)
--   fx:project(pos) -> x, y   -- 0..1 screen coordinates, for damage numbers
--
-- opts: dir {x,z} or {x,y,z}, color {r,g,b}, scale, duration, from (caster position),
--       impactAt (seconds until spell_fang / eclipse land), follow (function returning a position)
local Fx = {}
Fx.__index = Fx

local TAU = math.pi * 2
-- Muted night palette: warm amber against deep indigo. Little goes past 1, so fighters stay readable
local PALETTE = {
	white = { 1.0, 0.92, 0.82 },
	gold = { 1.15, 0.78, 0.3 },
	amber = { 1.1, 0.55, 0.15 },
	red = { 0.95, 0.16, 0.14 },
	crimson = { 0.6, 0.02, 0.08 },
	violet = { 0.56, 0.36, 1.05 },
	magenta = { 0.9, 0.25, 0.75 },
	cyan = { 0.4, 0.72, 1.0 },
	teal = { 0.25, 0.85, 0.65 },
	ink = { 0.03, 0.01, 0.06 },
	smoke = { 0.11, 0.08, 0.17 },
}
local BRIGHTEST = 1.2
-- How much of each requested screen effect is applied
local SCREEN_STRENGTH = { flash = 0.45, desaturate = 0.35, chromatic = 0.6, blur = 0.6, vignette = 0.8, speedLines = 0.55, tint = 0.6 }
local EFFEKSEER = "game/stealth/fx/effekseer/"
-- The FxParticles entity's component, and the Effekseer handles still playing
local particles, playing = nil, {}

local function rand(a, b)
	return a + math.random() * (b - a)
end

local function rgba(c, a)
	return { c[1], c[2], c[3], a or 1 }
end

local function add3(p, x, y, z)
	return { p[1] + x, p[2] + y, p[3] + z }
end

local function mul3(v, k)
	return { v[1] * k, v[2] * k, v[3] * k }
end

local function onSphere()
	local y = rand(-1, 1)
	local a = rand(0, TAU)
	local r = math.sqrt(1 - y * y)
	return { r * math.cos(a), y, r * math.sin(a) }
end

local function point(p)
	return { p.x or p[1] or 0, p.y or p[2] or 0, p.z or p[3] or 0 }
end

local function direction(d)
	local v
	if not d then
		v = { 0, 0, -1 }
	elseif d.x then
		v = { d.x, d.z and d.y or 0, d.z or d.y }
	elseif #d == 2 then
		v = { d[1], 0, d[2] }
	else
		v = { d[1], d[2], d[3] }
	end
	local length = math.sqrt(v[1] ^ 2 + v[2] ^ 2 + v[3] ^ 2)
	if length < 0.001 then
		return { 0, 0, -1 }
	end
	return mul3(v, 1 / length)
end

-- Keeps a colour's hue while limiting how bright it gets
local function tame(c)
	local top = c and math.max(c[1], c[2], c[3]) or 0
	if top > BRIGHTEST then
		local k = BRIGHTEST / top
		return { c[1] * k, c[2] * k, c[3] * k, c[4] }
	end
	return c
end

local function efk(name, pos, scale, speed)
	local handle = RTX.VFX.PlayEffect(EFFEKSEER .. name .. ".efkefc", pos[1], pos[2], pos[3], scale or 1, speed or 1)
	if handle and handle >= 0 then
		playing[#playing + 1] = handle
		if #playing > 48 then
			table.remove(playing, 1)
		end
	end
end

local function spawn(t)
	t.color, t.color1 = tame(t.color), tame(t.color1)
	t.seed = t.seed or rand(0, 90)
	RTX.VFX.Spawn(t)
end

---------------------------------------------------------------- building blocks
local function glow(pos, size, color, life, extra)
	local t = { shape = "sprite", style = "glow", pos = pos, size = size * 0.45, size1 = size * 0.65,
		color = rgba(color, 0.45), color1 = rgba(color, 0), life = life, fadeOut = 0.6 }
	for k, v in pairs(extra or {}) do
		t[k] = v
	end
	spawn(t)
end

local function ring(pos, from, to, width, color, life, normal, delay, add)
	spawn({ shape = "ring", style = "shock", pos = pos, size = from, size1 = to, width = width, width1 = width * 0.15,
		color = rgba(color, 1), life = life, normal = normal, delay = delay, rot = rand(0, TAU), add = add })
end

local function sparks(pos, count, speed, color, scale, opts)
	opts = opts or {}
	local c = tame(color)
	if particles then
		particles:burst({ count = count, pos = pos, radius = 0.15 * scale, shape = 1, speedMin = speed * 0.3 * scale,
			speedMax = speed * scale, upBias = opts.up and 1 or 0, gravity = opts.gravity or 5, drag = opts.drag or 3.5,
			sizeMin = 0.025 * scale, sizeMax = 0.055 * scale, sizeEnd = 0.2, stretch = 0.035, lifeMin = 0.25,
			lifeMax = 0.65, delay = opts.delay or 0, add = 1, color = { c[1], c[2], c[3], 1 },
			color1 = { c[1] * 0.7, c[2] * 0.35, c[3] * 0.35, 0.3 } })
		return
	end
	for _ = 1, count do
		local v = onSphere()
		local s = rand(speed * 0.35, speed) * scale
		spawn({ shape = "streak", style = "spark", pos = pos, vel = mul3(v, s), drag = opts.drag or 3.5,
			gravity = opts.gravity or 5, size = rand(0.35, 0.9) * scale, width = rand(0.035, 0.08) * scale,
			color = rgba(c, 1), life = rand(0.25, 0.6), delay = opts.delay })
	end
end

local function smoke(pos, count, spread, size, color, life, opts)
	opts = opts or {}
	if particles then
		particles:burst({ count = count * 2, pos = pos, radius = spread * 0.4, shape = 3, vel = { 0, opts.rise or 0.3, 0 },
			speedMin = spread * 0.3, speedMax = spread, drag = 2.2, sizeMin = size * 0.3, sizeMax = size * 0.6,
			sizeEnd = 1.8, spin = 1, lifeMin = life * 0.7, lifeMax = life * 1.2, delay = opts.delay or 0, add = 0,
			color = { color[1], color[2], color[3], (opts.alpha or 0.85) * 0.8 } })
		return
	end
	for _ = 1, count do
		local v = onSphere()
		spawn({ shape = "sprite", style = "smoke", add = 0, pos = pos, vel = { v[1] * spread, v[2] * spread * 0.5, v[3] * spread },
			drag = 2.2, size = size * 0.5, size1 = size, rot = rand(0, TAU), color = rgba(color, opts.alpha or 0.85),
			life = life, fadeOut = 0.5, delay = opts.delay })
	end
end

local function shards(pos, count, speed, color, scale, delay)
	local c = tame(color)
	if particles then
		for _, look in ipairs({ { PALETTE.ink, 0, 0.35 }, { c, 0.75, 0.65 } }) do
			particles:burst({ count = math.ceil(count * look[3]), pos = pos, radius = 0.4 * scale, shape = 2,
				vel = { 0, 2.0, 0 }, speedMin = speed * 0.4, speedMax = speed * 1.1, gravity = 7, drag = 1.6,
				sizeMin = 0.07 * scale, sizeMax = 0.26 * scale, sizeEnd = 0.3, spin = 14, lifeMin = 0.7, lifeMax = 1.2,
				delay = delay or 0, add = look[2], color = { look[1][1], look[1][2], look[1][3], 1 } })
		end
		return
	end
	for _ = 1, count do
		local v = onSphere()
		spawn({ shape = "shard", style = "shard", pos = pos, vel = mul3(v, speed), gravity = 7, drag = 1.6, axis = onSphere(),
			spin = rand(-14, 14), size = rand(0.12, 0.38) * scale, color = rgba(c, 0.95), life = rand(0.7, 1.2), delay = delay })
	end
end

-- A painted crescent in the screen plane. angle turns the whole swing
local function crescent(pos, angle, radius, width, color, life, opts)
	opts = opts or {}
	local reach = opts.reach or 1.35
	spawn({ shape = "arc", style = opts.style or "brush", pos = pos, axis = { math.cos(angle), math.sin(angle), 0 },
		normal = opts.normal, angle0 = opts.flip and reach or -reach, angle1 = opts.flip and -reach or reach,
		size = radius * 0.9, size1 = radius * 1.12, width = width, width1 = width * (opts.shrink or 0.55),
		color = rgba(color, opts.alpha or 1), color1 = rgba(mul3(color, 0.7), opts.alpha or 1), add = opts.add,
		life = life, sweep = opts.sweep or 0.28, trail = opts.trail or 0.9, fadeOut = 0.45, delay = opts.delay,
		onTop = opts.onTop })
end

local function burst(pos, size, color, life, opts)
	opts = opts or {}
	size = size * (opts.add == 0 and 0.6 or 0.5)
	spawn({ shape = "sprite", style = "burst", pos = pos, size = size * 0.55, size1 = size, rot = opts.rot or rand(0, TAU),
		spin = rand(-0.6, 0.6), color = rgba(color, 1), add = opts.add, life = life, fadeOut = 0.4, delay = opts.delay,
		onTop = opts.onTop })
end

local function flare(pos, size, color, life, delay)
	size = size * 0.55
	spawn({ shape = "sprite", style = "flare", pos = pos, size = size, size1 = size * 0.35, rot = rand(-0.25, 0.25),
		color = rgba(color, 1), color1 = rgba(color, 0.6), life = life, delay = delay, onTop = true })
end

local function trail(from, to, width, color, life, opts)
	opts = opts or {}
	spawn({ shape = "beam", style = opts.style or "trail", pos = from, to = to, normal = opts.bulge, jag = opts.jag,
		width = width, width1 = width * 0.4, color = rgba(color, opts.alpha or 1), add = opts.add, life = life,
		sweep = opts.sweep or 0.35, trail = opts.trail or 0.8, fadeOut = 0.3, delay = opts.delay })
end

---------------------------------------------------------------- effects
local effects = {}

function effects.slash(fx, pos, o)
	local c, s = o.color or PALETTE.violet, o.scale
	local angle = o.angle or (math.random() < 0.5 and rand(0.5, 0.95) or rand(2.2, 2.65))
	local flip = math.cos(angle) > 0
	local centre = add3(pos, 0, 0, 0)
	crescent(centre, angle, 1.25 * s, 1.05 * s, PALETTE.ink, 0.55, { add = 0, flip = flip, sweep = 0.24, delay = 0.02 })
	crescent(centre, angle, 1.3 * s, 0.7 * s, c, 0.45, { flip = flip, sweep = 0.22 })
	crescent(centre, angle, 1.36 * s, 0.2 * s, PALETTE.white, 0.32, { flip = flip, sweep = 0.2, style = "trail" })
	for _ = 1, 14 do
		local a = angle + rand(-1.2, 1.2)
		spawn({ shape = "streak", style = "spark", pos = add3(pos, math.cos(a) * 0.9 * s, math.sin(a) * 1.1 * s, 0),
			vel = { math.cos(a) * rand(2, 6), math.sin(a) * rand(2, 6), rand(-2, 2) }, drag = 4, gravity = 3,
			size = rand(0.25, 0.6) * s, width = 0.05 * s, color = rgba(c, 1), life = rand(0.2, 0.45), delay = rand(0, 0.1) })
	end
	efk("slash", pos, s)
	fx:screen("chromatic", 0.35, 0.2)
end

function effects.impact(fx, pos, o)
	local c, s = o.color or PALETTE.gold, o.scale
	efk("impact", pos, 1.35 * s)
	burst(pos, 2.6 * s, PALETTE.ink, 0.3, { add = 0 })
	burst(pos, 1.9 * s, c, 0.22)
	sparks(pos, 18, 10, c, s)
	smoke(pos, 5, 0.9 * s, 1.0 * s, PALETTE.smoke, 0.55, { alpha = 0.6 })
	fx:screen("chromatic", 0.6, 0.2)
	fx:screen("blur", 0.4, 0.15)
end

function effects.crit_burst(fx, pos, o)
	local c, s = o.color or PALETTE.red, o.scale
	efk("crit", pos, s)
	burst(pos, 3.4 * s, PALETTE.ink, 0.5, { add = 0 })
	burst(pos, 2.6 * s, c, 0.4, { add = 0.2 })
	for i = 0, 1 do
		local angle = i == 0 and 0.75 or 2.4
		crescent(pos, angle, 1.7 * s, 0.95 * s, PALETTE.ink, 0.65, { add = 0, delay = i * 0.07, flip = i == 0, onTop = true })
		crescent(pos, angle, 1.75 * s, 0.55 * s, PALETTE.white, 0.5, { delay = i * 0.07, flip = i == 0, onTop = true })
	end
	sparks(pos, 46, 15, PALETTE.gold, s)
	shards(pos, 14, 5, c, s)
	smoke(pos, 9, 1.6 * s, 1.5 * s, PALETTE.ink, 0.8, { alpha = 0.7 })
	fx:screen("flash", 0.45, 0.14, { 1.0, 0.85, 0.8 })
	fx:screen("chromatic", 1.6, 0.45)
	fx:screen("blur", 0.9, 0.35)
	fx:screen("speedLines", 0.85, 0.45)
end

function effects.break_shatter(fx, pos, o)
	local c, s = o.color or PALETTE.cyan, o.scale
	efk("break", pos, s)
	burst(pos, 3.2 * s, PALETTE.ink, 0.5, { add = 0 })
	-- Cracks racing outwards
	for i = 1, 9 do
		local a = i / 9 * TAU + rand(-0.2, 0.2)
		local reach = rand(1.3, 2.4) * s
		trail(pos, add3(pos, math.cos(a) * reach, math.sin(a) * reach, rand(-0.4, 0.4)), 0.16 * s, PALETTE.white, 0.55,
			{ jag = 0.45 * s, sweep = 0.14, trail = 1 })
	end
	shards(pos, 46, 7, c, s * 1.15)
	shards(pos, 20, 4, PALETTE.white, s, 0.06)
	ring(add3(pos, 0, -1.0, 0), 0.3 * s, 3.4 * s, 0.8 * s, c, 0.6, { 0, 1, 0 })
	sparks(pos, 36, 12, PALETTE.white, s)
	fx:screen("flash", 0.65, 0.16, { 0.8, 0.95, 1.0 })
	fx:screen("desaturate", 0.9, 0.7)
	fx:screen("chromatic", 1.8, 0.55)
	fx:screen("blur", 0.8, 0.3)
end

function effects.parry_spark(fx, pos, o)
	local c, s = o.color or PALETTE.gold, o.scale
	efk("parry", pos, s)
	-- A hard horizontal gleam, like struck steel
	trail(add3(pos, -3.0 * s, -0.15, 0), add3(pos, 3.0 * s, 0.15, 0), 0.14 * s, c, 0.3, { sweep = 0.08, trail = 1 })
	sparks(pos, 34, 12, c, s, { gravity = 9, drag = 2.5 })
	fx:screen("flash", 0.3, 0.1, { 1.0, 0.95, 0.75 })
	fx:screen("desaturate", 0.75, 0.4)
	fx:screen("chromatic", 1.2, 0.3)
end

function effects.dodge_trail(fx, pos, o)
	local c, s, d = o.color or PALETTE.cyan, o.scale, o.dir
	for i = 0, 3 do
		-- Afterimages: tall strokes left along the path
		local at = add3(pos, -d[1] * i * 0.38, -d[2] * i * 0.38, -d[3] * i * 0.38)
		spawn({ shape = "beam", style = "brush", pos = add3(at, 0, -1.0 * s, 0), to = add3(at, rand(-0.1, 0.1), 0.75 * s, 0),
			width = 0.6 * s, width1 = 0.15 * s, color = rgba(c, 0.55 - i * 0.1), life = 0.42, sweep = 0.12, trail = 1,
			delay = (3 - i) * 0.035 })
	end
	for _ = 1, 9 do
		local y = rand(-0.8, 0.7) * s
		local from = add3(pos, -d[1] * 1.7, y - d[2], -d[3] * 1.7)
		trail(from, add3(pos, d[1] * 0.4, y + d[2] * 0.4, d[3] * 0.4), rand(0.04, 0.1) * s, PALETTE.white, rand(0.25, 0.4),
			{ delay = rand(0, 0.08) })
	end
	smoke(add3(pos, 0, -0.9, 0), 6, 0.8 * s, 0.8 * s, PALETTE.smoke, 0.6, { alpha = 0.55 })
	fx:screen("chromatic", 0.5, 0.25)
	fx:screen("blur", 0.5, 0.2)
end

function effects.spell_fang(fx, pos, o)
	local c, s = o.color or PALETTE.violet, o.scale
	local impact = o.impactAt or 0.4
	local from = o.from or add3(pos, -o.dir[1] * 3, 0, -o.dir[3] * 3)
	-- Charge at the caster
	efk("spell_cast", from, s, 24 / math.max(impact * 60, 12))
	for i = 1, 14 do
		local v = onSphere()
		trail(add3(from, v[1] * 1.2, v[2] * 1.2, v[3] * 1.2), from, 0.09, c, impact * 0.55, { sweep = 0.8, delay = i * 0.008 })
	end
	-- Two serpentine strands of shadow streak to the target
	local travel = impact * 0.65
	for side = -1, 1, 2 do
		local bulge = { -o.dir[3] * side * 0.9, 0.5 * side, o.dir[1] * side * 0.9 }
		trail(from, pos, 0.7 * s, PALETTE.ink, travel * 1.8, { add = 0, bulge = bulge, sweep = 0.55, delay = impact - travel })
		trail(from, pos, 0.34 * s, c, travel * 1.6, { bulge = bulge, sweep = 0.6, delay = impact - travel })
		trail(from, pos, 0.1 * s, PALETTE.white, travel * 1.4, { bulge = bulge, sweep = 0.68, jag = 0.22, delay = impact - travel })
	end
	fx:after(impact - 0.06, function()
		-- The jaws close: an upper and a lower row of fangs
		for half = -1, 1, 2 do
			local angle = half * math.pi / 2
			crescent(pos, angle, 1.25 * s, 0.65 * s, PALETTE.ink, 0.5, { add = 0, reach = 1.25, sweep = 0.16, onTop = true })
			crescent(pos, angle, 1.2 * s, 0.34 * s, c, 0.45, { reach = 1.25, sweep = 0.16, onTop = true })
			for i = -2, 2 do
				local x = i * 0.34 * s
				local root = add3(pos, x, half * (1.15 - i * i * 0.07) * s, 0)
				local tip = add3(pos, x * 0.75, half * (0.08 + 0.05 * math.abs(i)) * s, 0)
				trail(root, tip, (0.3 - 0.04 * math.abs(i)) * s, PALETTE.white, 0.36, { sweep = 0.22, trail = 1 })
			end
		end
	end)
	fx:after(impact, function()
		efk("spell_hit", pos, s)
		burst(pos, 2.4 * s, PALETTE.ink, 0.4, { add = 0 })
		sparks(pos, 26, 11, c, s)
		smoke(pos, 8, 1.3 * s, 1.3 * s, PALETTE.ink, 0.8)
		fx:screen("flash", 0.3, 0.12, { 0.6, 0.2, 0.9 })
		fx:screen("chromatic", 1.3, 0.35)
		fx:screen("blur", 0.7, 0.25)
	end)
	fx:screen("tint", 0.55, impact + 0.3, { 0.55, 0.35, 0.85 })
end

function effects.veil(fx, pos, o)
	local c, s = o.color or PALETTE.teal, o.scale
	local ground = add3(pos, 0, -1.05, 0)
	spawn({ shape = "sprite", style = "hex", pos = pos, size = 1.0 * s, size1 = 2.5 * s, color = rgba(c, 0.6),
		color1 = rgba(c, 0.5), life = 1.3, fadeIn = 0.08, fadeOut = 0.35 })
	glow(pos, 3.2 * s, mul3(c, 0.3), 1.2, { fadeIn = 0.15 })
	ring(ground, 1.9 * s, 0.7 * s, 0.35 * s, c, 0.8, { 0, 1, 0 })
	ring(ground, 0.3 * s, 2.2 * s, 0.25 * s, PALETTE.white, 0.6, { 0, 1, 0 }, 0.25)
	for i = 1, 10 do
		-- Ribbons winding upwards
		local a = i / 10 * TAU
		local from = add3(ground, math.cos(a) * 0.9 * s, 0, math.sin(a) * 0.9 * s)
		local to = add3(ground, math.cos(a + 2.0) * 0.6 * s, 2.6 * s, math.sin(a + 2.0) * 0.6 * s)
		trail(from, to, 0.13 * s, i % 3 == 0 and PALETTE.white or c, 0.9, { bulge = { math.cos(a + 1) * 0.6, 0, math.sin(a + 1) * 0.6 },
			delay = i * 0.04, sweep = 0.6, trail = 0.6 })
	end
	for i = 1, 30 do
		spawn({ shape = "sprite", style = i % 4 == 0 and "flare" or "glow", pos = add3(ground, rand(-1, 1) * s, rand(0, 0.8), rand(-1, 1) * s),
			vel = { 0, rand(0.8, 2.4), 0 }, size = rand(0.08, 0.28) * s, color = rgba(i % 5 == 0 and PALETTE.white or c, 1),
			life = rand(0.6, 1.3), delay = rand(0, 0.5), fadeIn = 0.2 })
	end
	fx:screen("vignette", 0.35, 1.0)
	fx:screen("tint", 0.35, 1.0, { 0.75, 1.1, 1.0 })
end

function effects.snuff_smoke(fx, pos, o)
	local c, s = o.color or PALETTE.violet, o.scale
	-- The light is pulled in, then a cloud swallows the head
	fx:after(0.26, function()
		efk("snuff", pos, s)
	end)
	ring(pos, 2.6 * s, 0.1, 0.5 * s, c, 0.32)
	for i = 1, 16 do
		local v = onSphere()
		trail(add3(pos, v[1] * 2.0, v[2] * 1.6, v[3] * 2.0), pos, 0.12 * s, c, 0.35, { sweep = 0.75, delay = i * 0.006 })
	end
	fx:after(0.26, function()
		smoke(pos, 22, 1.5 * s, 1.5 * s, PALETTE.ink, 1.3, { rise = 0.6, alpha = 0.95 })
		smoke(add3(pos, 0, 0.3, 0), 10, 1.2 * s, 1.1 * s, { 0.3, 0.12, 0.42 }, 1.1, { rise = 0.9, alpha = 0.6 })
		for i = 0, 2 do
			crescent(pos, i * TAU / 3 + rand(0, 1), 1.0 * s, 0.35 * s, c, 0.6, { reach = 2.0, sweep = 0.6, delay = i * 0.05 })
		end
		sparks(pos, 22, 5, PALETTE.amber, s * 0.6, { gravity = -1.5, drag = 3 })
		fx:screen("chromatic", 0.8, 0.3)
	end)
	fx:screen("desaturate", 0.7, 0.9)
	fx:screen("vignette", 0.7, 1.0)
end

function effects.eclipse(fx, pos, o)
	local s = o.scale
	local corona = o.color or { 1.2, 0.5, 0.22 }
	local impact = o.impactAt or 1.3
	local sun = add3(pos, 0, 1.25 * s, 0)
	local ground = add3(pos, 0, -1.05, 0)
	fx:screen("tint", 0.8, impact + 0.1, { 0.38, 0.22, 0.45 }, 0.3)
	fx:screen("vignette", 0.9, impact + 0.2, nil, 0.3)
	-- The black sun rises over the target
	efk("eclipse", sun, s, 1.3 / impact)
	ring(ground, 3.2 * s, 0.6 * s, 0.6 * s, corona, impact, { 0, 1, 0 })
	for i = 1, 60 do
		local v = onSphere()
		local delay = rand(0, impact - 0.35)
		trail(add3(sun, v[1] * 4, v[2] * 3, v[3] * 4), sun, rand(0.05, 0.14), i % 4 == 0 and PALETTE.white or corona, 0.34,
			{ delay = delay, sweep = 0.75, trail = 0.45 })
	end
	fx:after(impact, function()
		local low = add3(ground, 0, -0.1, 0)
		trail(add3(sun, 0, 3.5, 0), low, 2.6 * s, corona, 0.75, { sweep = 0.1, trail = 1 })
		trail(add3(sun, 0, 3.5, 0), low, 1.0 * s, PALETTE.white, 0.6, { sweep = 0.1, trail = 1 })
		burst(pos, 5.0 * s, PALETTE.ink, 0.7, { add = 0 })
		burst(pos, 3.4 * s, corona, 0.5, { add = 0.3 })
		ring(ground, 0.4, 5.5 * s, 1.3 * s, corona, 0.8, { 0, 1, 0 })
		crescent(pos, 0.6, 2.4 * s, 1.2 * s, PALETTE.white, 0.6, { onTop = true })
		crescent(pos, 2.55, 2.4 * s, 1.2 * s, corona, 0.6, { delay = 0.1, flip = true, onTop = true })
		sparks(pos, 70, 17, PALETTE.gold, s)
		shards(pos, 34, 8, corona, s * 1.2)
		smoke(ground, 14, 3.0 * s, 1.8 * s, PALETTE.ink, 1.2, { rise = 0.8 })
		fx:screen("flash", 0.85, 0.3, { 1.0, 0.92, 0.85 })
		fx:screen("chromatic", 2.2, 0.7)
		fx:screen("blur", 1.0, 0.45)
		fx:screen("speedLines", 1.0, 0.8)
	end)
end

function effects.ambush(fx, pos, o)
	local c, s = o.color or PALETTE.red, o.scale
	for i = 0, 2 do
		local angle = ({ 0.55, 2.55, 1.57 })[i + 1]
		local delay = i * 0.09
		crescent(pos, angle, 1.7 * s, 1.2 * s, PALETTE.ink, 0.65, { add = 0, delay = delay, flip = i ~= 1, onTop = true })
		crescent(pos, angle, 1.75 * s, 0.6 * s, c, 0.55, { delay = delay, flip = i ~= 1, onTop = true, add = 0.4 })
		crescent(pos, angle, 1.82 * s, 0.16 * s, PALETTE.white, 0.4, { delay = delay, flip = i ~= 1, style = "trail", onTop = true })
	end
	burst(pos, 3.6 * s, PALETTE.ink, 0.6, { add = 0, delay = 0.18 })
	burst(pos, 2.6 * s, c, 0.45, { delay = 0.18, add = 0.3 })
	fx:after(0.18, function()
		efk("impact", pos, 1.5 * s)
	end)
	sparks(pos, 34, 13, c, s, { delay = 0.18 })
	shards(pos, 16, 5, c, s, 0.18)
	fx:screen("flash", 0.55, 0.14, { 0.9, 0.05, 0.1 })
	fx:screen("speedLines", 1.0, 0.8)
	fx:screen("vignette", 0.75, 0.8)
	fx:screen("tint", 0.55, 0.6, { 1.15, 0.55, 0.6 })
	fx:screen("chromatic", 1.4, 0.5)
end

-- The two below last: they emit until their duration ends or fx:stop is called
function effects.sleep_z(fx, pos, o, handle)
	local c = o.color or { 0.55, 0.75, 1.9 }
	local n = 0
	fx:emit(handle, o.duration or 6, 0.45, function(at)
		n = n + 1
		local big = (0.22 + (n % 3) * 0.09) * o.scale
		local start = add3(at, 0.1, 0.25, 0)
		spawn({ shape = "sprite", style = "zed", pos = start, vel = { rand(0.1, 0.35), 0.55, rand(-0.1, 0.1) },
			size = big * 0.5, size1 = big * 1.5, rot = rand(-0.35, 0.35), spin = rand(-0.4, 0.4), color = rgba(c, 1),
			add = 0.25, life = 1.6, fadeIn = 0.15, fadeOut = 0.4 })
		glow(start, big * 2.2, mul3(c, 0.25), 0.8)
	end, pos, o.follow)
end

function effects.aura(fx, pos, o, handle)
	local c, s = o.color or PALETTE.red, o.scale
	local n = 0
	fx:emit(handle, o.duration or 1.5, 0.05, function(at)
		n = n + 1
		local ground = add3(at, 0, -1.05, 0)
		for _ = 1, 2 do
			local a = rand(0, TAU)
			local base = add3(ground, math.cos(a) * 0.55 * s, rand(0, 0.5), math.sin(a) * 0.55 * s)
			spawn({ shape = "beam", style = "brush", pos = base, to = add3(base, rand(-0.15, 0.15), rand(0.8, 1.8) * s, rand(-0.15, 0.15)),
				vel = { 0, 1.1, 0 }, width = rand(0.12, 0.34) * s, width1 = 0.02, color = rgba(c, 0.85), life = 0.55, sweep = 0.45,
				trail = 0.75, fadeIn = 0.15, add = n % 3 == 0 and 0 or 0.85 })
		end
		spawn({ shape = "sprite", style = "spark", pos = add3(ground, rand(-0.6, 0.6), rand(0, 1.2), rand(-0.6, 0.6)),
			vel = { 0, rand(1.2, 2.6), 0 }, size = rand(0.05, 0.16), rot = rand(0, TAU), color = rgba(c, 1), life = 0.7, fadeIn = 0.1 })
		if n % 8 == 1 then
			ring(ground, 0.4 * s, 1.3 * s, 0.3 * s, c, 0.6, { 0, 1, 0 })
			glow(at, 2.4 * s, mul3(c, 0.18), 0.5, { fadeIn = 0.3 })
		end
	end, pos, o.follow)
end

---------------------------------------------------------------- the module
local SCREEN_CHANNELS = { "desaturate", "chromatic", "blur", "vignette", "speedLines" }

function Fx.create(rootEntity)
	local self = setmetatable({ root = rootEntity, timers = {}, emitters = {}, impulses = {}, nextHandle = 0 }, Fx)
	if RTX.VFX then
		RTX.VFX.Clear()
	end
	self:attach(rootEntity)
	FxCurrent = self -- for test scripts, which want more than the game is handed
	return self
end

-- Finds the particle emitter and the camera among the level's entities, and turns anti-aliasing on
function Fx:attach(rootEntity)
	particles = nil
	if not rootEntity then
		return
	end
	local ok, problem = pcall(function()
		for _, child in pairs(rootEntity.scene.children) do
			if child.name == "FxParticles" then
				particles = child.entity.cpuParticles
				particles:clear()
			elseif child.name == "Camera" and child.entity.camera then
				child.entity.camera:setPostProcessing({ isPostProcessing = true, isFXAA = true })
			end
		end
	end)
	if not ok then
		print("Fx: could not attach: " .. tostring(problem))
	end
end

function Fx:after(delay, callback)
	table.insert(self.timers, { left = delay, callback = callback, handle = self.handle })
end

function Fx:emit(handle, duration, every, callback, pos, follow)
	table.insert(self.emitters, { handle = handle, left = duration, every = every, wait = 0, callback = callback, pos = pos, follow = follow })
end

-- A screen effect which starts at 'amount' and eases away over 'seconds'. hold keeps it full first (0..1)
function Fx:screen(kind, amount, seconds, color, hold)
	table.insert(self.impulses, { kind = kind, amount = amount, duration = math.max(seconds, 0.01), age = 0, color = color,
		hold = hold or ((kind == "tint" or kind == "vignette") and 0.6 or 0) })
end

function Fx:play(name, pos, opts)
	local effect = effects[name]
	if not effect or not RTX.VFX then
		if RTX.VFX then
			print("Fx: unknown effect " .. tostring(name))
		end
		return nil
	end
	local o = {}
	for k, v in pairs(opts or {}) do
		o[k] = v
	end
	o.scale = o.scale or 1
	o.dir = direction(o.dir)
	o.from = o.from and point(o.from)
	if o.color then
		-- Colors given as 0..1 are pushed over 1 so that they glow
		local c = point(o.color)
		local boost = math.max(c[1], c[2], c[3]) <= 1.0 and 1.8 or 1
		o.color = mul3(c, boost)
	end
	self.nextHandle = self.nextHandle + 1
	local handle = { id = self.nextHandle, name = name }
	self.handle = handle
	effect(self, point(pos), o, handle)
	self.handle = nil
	return handle
end

function Fx:stop(which)
	local function keep(item)
		return not (item.handle and (item.handle == which or item.handle.name == which))
	end
	for _, list in ipairs({ self.timers, self.emitters }) do
		for i = #list, 1, -1 do
			if not keep(list[i]) then
				table.remove(list, i)
			end
		end
	end
end

function Fx:clear()
	self.timers, self.emitters, self.impulses = {}, {}, {}
	if particles then
		pcall(particles.clear, particles) -- the level may already be gone
	end
	if RTX.VFX then
		for _, handle in ipairs(playing) do
			RTX.VFX.StopEffect(handle)
		end
		playing = {}
		RTX.VFX.Clear()
		if self.showing then
			RTX.VFX.Screen({})
			self.showing = false
		end
	end
end

-- Slows or freezes (0) the Effekseer layers still playing
function Fx:effectSpeed(speed)
	for _, handle in ipairs(playing) do
		RTX.VFX.EffectSpeed(handle, speed)
	end
end

function Fx:project(pos)
	local p = point(pos)
	return RTX.VFX.Project(p[1], p[2], p[3])
end

-- Writes to the screen only while this instance has something on it, so two instances do not fight
function Fx:updateScreen(dt)
	if #self.impulses == 0 and not self.showing then
		return
	end
	self.showing = #self.impulses > 0
	local screen = { centerX = 0.5, centerY = 0.5 }
	for i = #self.impulses, 1, -1 do
		local impulse = self.impulses[i]
		local progress = impulse.age / impulse.duration
		if progress >= 1 then
			table.remove(self.impulses, i)
		else
			local fade = 1
			if progress > impulse.hold then
				fade = 1 - (progress - impulse.hold) / (1 - impulse.hold)
			end
			local kind = impulse.kind
			local value = impulse.amount * fade * (SCREEN_STRENGTH[kind] or 1)
			if kind == "flash" or kind == "tint" then
				local current = screen[kind]
				if not current or current[4] < value then
					local c = impulse.color or { 1, 1, 1 }
					screen[kind] = { c[1], c[2], c[3], math.min(value, 1) }
				end
			else
				screen[kind] = math.max(screen[kind] or 0, value)
			end
			impulse.age = impulse.age + dt
		end
	end
	for _, channel in ipairs(SCREEN_CHANNELS) do
		screen[channel] = screen[channel] or 0
	end
	RTX.VFX.Screen(screen)
end

function Fx:update(dt)
	if not RTX.VFX then
		return
	end
	dt = dt or 0
	if dt > 1 then
		dt = dt / 1000 -- given in milliseconds
	end
	-- Hit stop still creeps forward, so an impact never freezes invisible
	dt = math.max(math.min(dt, 0.05), 0.0015)

	RTX.VFX.Update(dt)
	if particles then
		particles:advance(dt)
	end
	self:updateScreen(dt)

	for i = #self.timers, 1, -1 do
		local timer = self.timers[i]
		timer.left = timer.left - dt
		if timer.left <= 0 then
			table.remove(self.timers, i)
			self.handle = timer.handle
			timer.callback()
			self.handle = nil
		end
	end
	for i = #self.emitters, 1, -1 do
		local emitter = self.emitters[i]
		emitter.left = emitter.left - dt
		emitter.wait = emitter.wait - dt
		if emitter.wait <= 0 then
			emitter.wait = emitter.every
			local at = emitter.follow and emitter.follow()
			emitter.callback(at and point(at) or emitter.pos)
		end
		if emitter.left <= 0 then
			table.remove(self.emitters, i)
		end
	end
end

return Fx
