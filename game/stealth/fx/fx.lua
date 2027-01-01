-- Effect recipes, layered from:
--   * Effekseer effects (fx/effekseer/, written by gen_efk.py): contact flashes, textured smoke, flung debris
--   * RTX.VFX primitives (rootex/framework/systems/vfx_system.h): motion streaks, thin cuts, screen effects
-- Effekseer plays in real time; the rest follows the dt given to update()
--
--   local Fx = dofile("game/stealth/fx/fx.lua")   -- or dofile of battle/fx.lua, the same table
--   local fx = Fx.create(rootEntity)
--   local handle = fx:play(name, {x=,y=,z=}, opts)  -- pos is usually the target's chest
--   fx:update(dt)        -- seconds, every frame. Pass the slowed or stopped dt: effects follow it
--   fx:stop(handle)      -- or fx:stop("sleep_z"); fx:clear() removes everything
--   fx:screen("flash"|"desaturate"|"chromatic"|"blur"|"vignette"|"speedLines"|"tint", amount, seconds, color)
--   fx:project(pos) -> x, y   -- 0..1 screen coordinates, for damage numbers
--
-- Tone: hits and hurt are violent (streaks, grit, smoke, a screen punch), finishers dramatic, heals and
-- sleep restrained. No rings around bodies, no flat or cartoon shapes.
-- The fighters must stay readable: effects are small (SIZE), short, depth tested and set behind the body
-- as the camera sees it (back), so keep new ones off the front of the fighters. A position at the camera
-- (the hero, in first person) is drawn on the screen instead.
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
local SCREEN_STRENGTH = { flash = 0.45, desaturate = 0.4, chromatic = 0.45, blur = 0.3, vignette = 0.75, speedLines = 0.3, tint = 0.6 }
-- These smear or cover the picture, so they also pass quicker than asked
local SCREEN_TIME = { flash = 0.8, chromatic = 0.65, blur = 0.6, speedLines = 0.6 }
-- Multiplies the scale asked for, per effect
local SIZE = { slash = 0.55, impact = 0.55, hurt = 0.55, crit_burst = 0.5, break_shatter = 0.5, parry_spark = 0.6,
	dodge_trail = 0.7, spell_fang = 0.6, veil = 0.6, aura = 0.7, snuff_smoke = 0.55, eclipse = 0.55, ambush = 0.5,
	sleep_z = 0.7 }
local EFFEKSEER = "game/stealth/fx/effekseer/"
-- Effekseer handles still playing
local playing = {}
local camera = nil -- the camera's TransformComponent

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

-- pos moved level away from the camera, so that the body there covers the effect and not the other way round
local function back(pos, distance)
	if not camera then
		return pos
	end
	local eye = camera:getPosition()
	local x, z = pos[1] - eye.x, pos[3] - eye.z
	local length = math.sqrt(x * x + z * z)
	if length < 0.001 then
		return pos
	end
	local k = (distance or 0.6) / length
	return { pos[1] + x * k, pos[2], pos[3] + z * k }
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

local function ring(pos, from, to, width, color, life, normal, delay)
	spawn({ shape = "ring", style = "shock", pos = pos, size = from, size1 = to, width = width, width1 = width * 0.15,
		color = rgba(color, 1), life = life, normal = normal, delay = delay, rot = rand(0, TAU) })
end

-- A thin ribbon of light from one point to another
local function trail(from, to, width, color, life, opts)
	opts = opts or {}
	spawn({ shape = "beam", style = opts.style or "trail", pos = from, to = to, normal = opts.bulge, jag = opts.jag,
		width = width, width1 = width * 0.4, color = rgba(color, opts.alpha or 1), add = opts.add, life = life,
		sweep = opts.sweep or 0.35, trail = opts.trail or 0.8, fadeOut = 0.3, delay = opts.delay })
end

-- Where the camera is and which way it sees pos: eye, level distance, right
local function view(pos)
	if not camera then
		return nil, 10, { 1, 0, 0 }
	end
	local e = camera:getPosition()
	local x, z = pos[1] - e.x, pos[3] - e.z
	local length = math.sqrt(x * x + z * z)
	local right = length > 0.001 and { -z / length, 0, x / length } or { 1, 0, 0 }
	return { e.x, e.y, e.z }, length, right
end

-- A thin tapered cut drawn across the screen plane through pos. angle turns it, bend curves it
local function slice(pos, angle, length, width, color, life, opts)
	opts = opts or {}
	local _, _, right = view(pos)
	local ca, sa = math.cos(angle), math.sin(angle)
	local d = { right[1] * ca, sa, right[3] * ca }
	local side = { -right[1] * sa, ca, -right[3] * sa }
	local half = length / 2
	spawn({ shape = "beam", style = "trail", pos = add3(pos, -d[1] * half, -d[2] * half, -d[3] * half),
		to = add3(pos, d[1] * half, d[2] * half, d[3] * half), normal = mul3(side, opts.bend or length * 0.1),
		width = width, width1 = width * 0.25, color = rgba(color, opts.alpha or 1), add = opts.add, life = life,
		sweep = opts.sweep or 0.25, trail = 0.95, fadeOut = 0.4, delay = opts.delay, onTop = opts.onTop })
end

-- A layered blade cut: dark edge, coloured body, white-hot line
local function blade(pos, angle, length, width, color, life, delay, onTop)
	slice(pos, angle, length, width * 1.8, PALETTE.ink, life * 1.2, { add = 0, delay = delay, onTop = onTop })
	slice(pos, angle, length * 1.05, width, color, life, { delay = delay, onTop = onTop })
	slice(pos, angle, length * 1.1, width * 0.3, PALETTE.white, life * 0.7, { delay = delay, onTop = onTop })
end

local FLOOR = 0.1

-- Sparks stretched along their flight. dir throws them as a cone, spread 0..1 (1 is every way)
local function streaks(pos, count, speed, color, opts)
	opts = opts or {}
	local d, spread = opts.dir, opts.spread or 0.6
	local c = tame(color)
	for _ = 1, count do
		local v = onSphere()
		if d then
			v = direction({ d[1] + v[1] * spread, d[2] + v[2] * spread + 0.15, d[3] + v[3] * spread })
		end
		local pace = rand(0.3, 1) * speed
		local hot = math.random() < 0.25
		local start = opts.from or 0.08
		local from = add3(pos, v[1] * start, v[2] * start, v[3] * start)
		local vel, drag, gravity = mul3(v, pace), opts.drag or 4, opts.gravity or 7
		local life = rand(0.5, 1) * (opts.life or 0.34)
		-- a spark thrown from above the floor is not let fall into it: the least upward speed which ends its
		-- life at FLOOR or higher (drag and gravity as the engine's)
		if from[2] > FLOOR then
			local gone = (1 - math.exp(-drag * life)) / drag
			vel[2] = math.max(vel[2], (FLOOR + 0.15 - from[2] + gravity / drag * life) / gone - gravity / drag)
		end
		spawn({ shape = "streak", style = "trail", pos = from,
			vel = vel, drag = drag, gravity = gravity,
			size = rand(0.5, 1.4) * (opts.length or 0.42), width = rand(0.5, 1.2) * (opts.width or 0.028),
			color = rgba(hot and PALETTE.white or c, 1), color1 = rgba(mul3(c, 0.6), 0.8),
			life = life, delay = opts.delay, fadeOut = 0.45, add = opts.add })
	end
end

-- The air jolting: a hair-thin ring which is gone at once
local function shockwave(pos, radius, color, delay)
	spawn({ shape = "ring", style = "shock", pos = pos, size = radius * 0.25, size1 = radius, width = radius * 0.13,
		width1 = 0.01, color = rgba(color, 0.55), color1 = rgba(color, 0), life = 0.13, delay = delay, rot = rand(0, TAU) })
end

-- Blur and colour fringes burst out from where the blow lands
local function punch(fx, pos, strength)
	local x, y = fx:project(pos)
	if type(x) == "number" and type(y) == "number" and x > 0 and x < 1 and y > 0 and y < 1 then
		fx.center = { x, y }
	else
		fx.center = { 0.5, 0.5 }
	end
	fx:screen("chromatic", 1.1 * strength, 0.22)
	fx:screen("blur", 0.9 * strength, 0.2)
end

-- Is pos on the hero? They share "impact" with the foe, but take it very differently
local function onHero(pos)
	local director = RaidDirector
	local battle = director and director.state == "battle" and director.battleView
	local hero = battle and battle.hero
	if not hero then
		return false
	end
	local x, z = hero.x + (hero.ox or 0) - pos[1], hero.z + (hero.oz or 0) - pos[3]
	return x * x + z * z < 0.6 * 0.6
end

local function atCamera(pos)
	local _, distance = view(pos)
	return distance < 1.3
end

---------------------------------------------------------------- effects
local effects = {}

function effects.slash(fx, pos, o)
	local c, s = o.color or PALETTE.violet, o.scale
	if atCamera(pos) then
		return effects.hurt(fx, pos, o)
	end
	local angle = o.angle or (math.random() < 0.5 and rand(0.45, 0.8) or rand(2.35, 2.7))
	local centre = back(pos, 0.45)
	blade(centre, angle, 4.0 * s, 0.24 * s, c, 0.24)
	-- grit dragged off along the edge
	local _, _, right = view(pos)
	local along = { right[1] * math.cos(angle), math.sin(angle), right[3] * math.cos(angle) }
	streaks(centre, 16, 9, c, { dir = along, spread = 0.35, length = 0.4 * s / 0.55, delay = 0.05 })
	fx:screen("chromatic", 0.4, 0.15)
end

function effects.impact(fx, pos, o)
	if onHero(pos) then
		return effects.hurt(fx, pos, o)
	end
	local c, s = o.color or PALETTE.amber, o.scale
	local k = s / 0.55
	local behind = back(pos, 0.45)
	efk("impact", behind, 1.2 * s)
	streaks(pos, 26, 13 * k, c, { dir = o.dir, spread = 0.75, length = 0.5 * k, from = 0.15 })
	streaks(pos, 8, 6, PALETTE.gold, { life = 0.55, gravity = 12, length = 0.2 })
	shockwave(behind, 1.2 * k, PALETTE.white)
	fx:screen("flash", 0.22, 0.07, { 1.0, 0.9, 0.8 })
	punch(fx, pos, 0.8 * k)
end

function effects.hurt(fx, pos, o)
	local s = o.scale
	local red = { 1.0, 0.07, 0.05 }
	local dark = { 0.4, 0.0, 0.03 }
	local k = s / 0.55
	if atCamera(pos) then
		-- First person: the blow crosses the player's own eyes
		local eye = view(pos)
		local f = direction({ pos[1] - eye[1], 0, pos[3] - eye[3] })
		if o.from then
			f = direction({ o.from[1] - eye[1], 0, o.from[3] - eye[3] })
		end
		local foe = RaidDirector and RaidDirector.battleView and RaidDirector.battleView.foe
		if foe then
			f = direction({ foe.x - eye[1], 0, foe.z - eye[3] })
		end
		local front = add3(eye, f[1] * 1.0, -0.05, f[3] * 1.0)
		local angle = math.random() < 0.5 and rand(0.5, 0.8) or rand(2.35, 2.65)
		local _, _, right = view(front)
		for i = -1, 1 do
			local at = add3(front, right[1] * i * 0.11, 0.07 * i, right[3] * i * 0.11)
			slice(at, angle, 1.1 - math.abs(i) * 0.3, 0.028, red, 0.3, { delay = (i + 1) * 0.02, onTop = true })
		end
	else
		local behind = back(pos, 0.45)
		efk("hurt", behind, 1.25 * s)
		streaks(pos, 24, 10 * k, red, { dir = o.dir and mul3(o.dir, -1), spread = 0.8, length = 0.4 * k, gravity = 10, add = 0.7 })
		streaks(pos, 14, 6, dark, { gravity = 12, length = 0.3, width = 0.045, add = 0, life = 0.45 })
		blade(back(pos, 0.35), rand(2.3, 2.7), 3.2 * s, 0.2 * s, red, 0.2)
	end
	fx:screen("flash", 0.5, 0.1, { 0.7, 0.0, 0.0 })
	fx:screen("tint", 0.8, 0.45, { 1.0, 0.45, 0.42 }, 0.15)
	fx:screen("vignette", 1.0, 0.55)
	punch(fx, pos, 1.3)
end

function effects.crit_burst(fx, pos, o)
	local c, s = o.color or PALETTE.red, o.scale
	local k = s / 0.5
	local behind = back(pos, 0.65)
	efk("crit", behind, s)
	blade(behind, 0.7, 4.8 * s, 0.3 * s, c, 0.3)
	blade(behind, 2.45, 4.4 * s, 0.26 * s, PALETTE.gold, 0.28, 0.07)
	streaks(pos, 46, 17 * k, PALETTE.gold, { dir = o.dir, spread = 1.0, length = 0.7 * k, from = 0.2, life = 0.42 })
	streaks(pos, 18, 9, c, { gravity = 11, life = 0.6, length = 0.3 })
	shockwave(behind, 2.2 * k, PALETTE.white)
	shockwave(behind, 1.5 * k, c, 0.07)
	fx:screen("flash", 0.55, 0.1, { 1.0, 0.85, 0.75 })
	fx:screen("desaturate", 0.7, 0.3)
	fx:screen("vignette", 0.6, 0.4)
	fx:screen("speedLines", 0.8, 0.35)
	punch(fx, pos, 1.6)
end

function effects.break_shatter(fx, pos, o)
	local c, s = o.color or PALETTE.cyan, o.scale
	local k = s / 0.5
	local behind = back(pos, 0.6)
	efk("break", behind, s)
	-- The guard cracking: jagged hair lines racing outwards
	for i = 1, 8 do
		local a = i / 8 * TAU + rand(-0.3, 0.3)
		local reach = rand(1.6, 3.0) * s
		local _, _, right = view(pos)
		trail(behind, add3(behind, right[1] * math.cos(a) * reach, math.sin(a) * reach, right[3] * math.cos(a) * reach),
			0.07 * s, PALETTE.white, 0.28, { jag = 0.55 * s, sweep = 0.12, trail = 1 })
	end
	streaks(pos, 50, 14 * k, c, { gravity = 9, length = 0.55 * k, from = 0.25, life = 0.5 })
	streaks(pos, 20, 7, PALETTE.white, { gravity = 11, length = 0.22, life = 0.6 })
	shockwave(behind, 2.4 * k, PALETTE.white)
	fx:screen("flash", 0.65, 0.14, { 0.8, 0.92, 1.0 })
	fx:screen("desaturate", 0.9, 0.55)
	punch(fx, pos, 1.7)
end

-- The mouse note met on its beat: a hard flash, a ring driven outward and the picture jolted. o.perfect,
-- o.heat (0..1, the hype level)
function effects.note_hit(fx, pos, o)
	local k = (o.perfect and 1 or 0.6) * (1 + 0.6 * (o.heat or 0))
	local c = o.perfect and PALETTE.gold or PALETTE.white
	shockwave(pos, 1.5 * k, PALETTE.white)
	shockwave(pos, 2.4 * k, c, 0.05)
	streaks(pos, math.floor(14 * k), 12 * k, c, { spread = 1, length = 0.35 * k, gravity = 8, life = 0.3 })
	glow(pos, 1.6 * k, c, 0.12)
	fx:screen("flash", o.perfect and 0.35 or 0.15, 0.08, { 1.0, 0.92, 0.75 })
	punch(fx, pos, (o.perfect and 1.0 or 0.5) * (1 + 0.5 * (o.heat or 0)))
end

function effects.parry_spark(fx, pos, o)
	local c, s = o.color or PALETTE.gold, o.scale
	local k = s / 0.6
	efk("parry", back(pos, 0.3), s)
	-- Steel on steel: a flat fan of hot filings and one hard gleam
	local _, _, right = view(pos)
	for side = -1, 1, 2 do
		streaks(pos, 24, 16 * k, c, { dir = { right[1] * side, 0.35, right[3] * side }, spread = 0.55,
			length = 0.55 * k, width = 0.022, gravity = 13, drag = 3, life = 0.4 })
	end
	-- and a shower of finer sparks every way, with a few glints which wink out after the clash
	streaks(pos, 36, 11 * k, PALETTE.white, { spread = 1, length = 0.2 * k, width = 0.012, gravity = 9, drag = 2,
		life = 0.6 })
	for i = 1, 7 do
		local at = add3(pos, rand(-0.7, 0.7) * k, rand(-0.35, 0.7) * k, rand(-0.7, 0.7) * k)
		local delay = rand(0.03, 0.3)
		for _, angle in ipairs({ 0, TAU / 4 }) do
			slice(at, angle, 0.26 * k, 0.018, i % 2 == 0 and c or PALETTE.white, 0.14,
				{ bend = 0.001, sweep = 0.1, delay = delay })
		end
	end
	slice(pos, rand(-0.15, 0.15), 2.6 * s, 0.07 * s, PALETTE.white, 0.16, { bend = 0.001, sweep = 0.1 })
	shockwave(pos, 0.9 * k, PALETTE.white)
	fx:screen("flash", 0.35, 0.08, { 1.0, 0.95, 0.8 })
	fx:screen("desaturate", 0.75, 0.35)
	punch(fx, pos, 1.2)
end

function effects.dodge_trail(fx, pos, o)
	local c, s, d = o.color or PALETTE.cyan, o.scale, o.dir
	if not atCamera(pos) then
		for i = 1, 3 do
			-- Faint afterimages left along the path
			local at = back(add3(pos, -d[1] * i * 0.45, -d[2] * i * 0.45, -d[3] * i * 0.45), 0.4)
			trail(add3(at, 0, -1.0 * s, 0), add3(at, rand(-0.08, 0.08), 0.7 * s, 0), 0.32 * s, c, 0.24,
				{ alpha = 0.4 - i * 0.08, sweep = 0.1, trail = 1, delay = (3 - i) * 0.03 })
		end
		for _ = 1, 9 do
			local y = rand(-0.8, 0.7) * s
			local from = back(add3(pos, -d[1] * 1.7, y - d[2], -d[3] * 1.7), 0.35)
			trail(from, back(add3(pos, -d[1] * 0.3, y - d[2] * 0.3, -d[3] * 0.3), 0.35), rand(0.02, 0.05) * s,
				PALETTE.white, rand(0.16, 0.26), { delay = rand(0, 0.08) })
		end
	end
	fx:screen("chromatic", 0.6, 0.25)
	fx:screen("blur", 0.6, 0.2)
end

function effects.spell_fang(fx, pos, o)
	local c, s = o.color or PALETTE.violet, o.scale
	local impact = o.impactAt or 0.4
	local from = o.from or add3(pos, -o.dir[1] * 3, 0, -o.dir[3] * 3)
	local near = atCamera(from)
	if near then
		-- thrown from the hand, below and ahead of the eyes
		local f = direction({ pos[1] - from[1], 0, pos[3] - from[3] })
		from = add3(from, f[1] * 0.9 + f[3] * 0.25, -0.25, f[3] * 0.9 - f[1] * 0.25)
	else
		efk("spell_cast", back(from, 0.5), s, 24 / math.max(impact * 60, 12))
	end
	for i = 1, 14 do
		local v = onSphere()
		local reach = (near and 0.4 or 1.6 * s)
		trail(add3(from, v[1] * reach, v[2] * reach, v[3] * reach), from, near and 0.015 or 0.05, c, impact * 0.55,
			{ sweep = 0.8, delay = i * 0.008 })
	end
	-- Two serpentine strands of shadow streak to the target
	local travel = impact * 0.65
	for side = -1, 1, 2 do
		local bulge = { -o.dir[3] * side * 0.9, 0.5 * side, o.dir[1] * side * 0.9 }
		trail(from, pos, 0.5 * s, PALETTE.ink, travel * 1.8, { add = 0, bulge = bulge, sweep = 0.55, delay = impact - travel })
		trail(from, pos, 0.2 * s, c, travel * 1.6, { bulge = bulge, sweep = 0.6, delay = impact - travel })
		trail(from, pos, 0.07 * s, PALETTE.white, travel * 1.4, { bulge = bulge, sweep = 0.68, jag = 0.25, delay = impact - travel })
	end
	fx:after(impact - 0.06, function()
		-- The jaws close: long thin fangs stabbing in from above and below
		local _, _, right = view(pos)
		for half = -1, 1, 2 do
			for i = -2, 2 do
				local x = i * 0.34 * s
				local root = back(add3(pos, right[1] * x * 1.3, half * (1.7 - i * i * 0.1) * s, right[3] * x * 1.3), 0.3)
				local tip = back(add3(pos, right[1] * x * 0.5, half * 0.3 * s, right[3] * x * 0.5), 0.3)
				trail(root, tip, (0.16 - 0.025 * math.abs(i)) * s, half > 0 and PALETTE.white or c, 0.2, { sweep = 0.3, trail = 1 })
			end
		end
	end)
	fx:after(impact, function()
		local behind = back(pos, 0.6)
		efk("spell_hit", behind, s)
		streaks(pos, 30, 14, c, { dir = o.dir, spread = 1.0, length = 0.5, from = 0.2 })
		shockwave(behind, 1.8 * s / 0.6, c)
		fx:screen("flash", 0.35, 0.1, { 0.6, 0.2, 0.9 })
		punch(fx, pos, 1.3)
	end)
	fx:screen("tint", 0.55, impact + 0.3, { 0.55, 0.35, 0.85 })
end

-- A ward or a mending: quiet, slow light
function effects.veil(fx, pos, o)
	local c, s = o.color or PALETTE.teal, o.scale
	if not atCamera(pos) then
		local ground = add3(pos, 0, -1.05, 0)
		glow(back(pos, 0.7), 3.0 * s, mul3(c, 0.3), 0.9, { fadeIn = 0.25 })
		for i = 1, 22 do
			local a = rand(0, TAU)
			local from = add3(back(ground, 0.45), math.cos(a) * 1.1 * s, rand(0, 1.6), math.sin(a) * 0.8 * s)
			spawn({ shape = "streak", style = "trail", pos = from, vel = { 0, rand(0.5, 1.4), 0 }, drag = 0.8,
				size = rand(0.2, 0.55), width = rand(0.012, 0.028), color = rgba(i % 5 == 0 and PALETTE.white or c, 0.85),
				life = rand(0.5, 0.9), delay = rand(0, 0.35), fadeIn = 0.3, fadeOut = 0.5 })
		end
	end
	fx:screen("vignette", 0.3, 0.7)
	fx:screen("tint", 0.35, 0.8, { 0.75, 1.08, 1.0 })
end

function effects.snuff_smoke(fx, pos, o)
	local c, s = o.color or PALETTE.violet, o.scale
	-- The light is pulled in, then smoke takes the head
	local behind = back(add3(pos, 0, 0.15, 0), 0.6)
	for i = 1, 16 do
		local v = onSphere()
		trail(add3(behind, v[1] * 1.8 * s / 0.55, v[2] * 1.4, v[3] * 1.8 * s / 0.55), behind, 0.035, c, 0.35,
			{ sweep = 0.75, delay = i * 0.006 })
	end
	fx:after(0.26, function()
		efk("snuff", behind, s, 1.6)
	end)
	fx:screen("desaturate", 0.7, 0.6)
	fx:screen("vignette", 0.5, 0.7)
end

function effects.eclipse(fx, pos, o)
	local s = o.scale
	local corona = o.color or { 1.2, 0.5, 0.22 }
	local impact = o.impactAt or 1.3
	local sun = back(add3(pos, 0, 0.7 + 1.9 * s, 0), 0.8)
	local behind = back(pos, 0.8)
	local ground = add3(pos, 0, -1.05, 0)
	fx:screen("tint", 0.8, impact + 0.1, { 0.38, 0.22, 0.45 }, 0.3)
	fx:screen("vignette", 0.9, impact + 0.2, nil, 0.3)
	-- The black sun rises over the target and drinks the light
	efk("eclipse", sun, s, 1.3 / impact)
	for i = 1, 60 do
		local v = onSphere()
		local delay = rand(0, impact - 0.35)
		trail(add3(sun, v[1] * 4 * s, v[2] * 3 * s, v[3] * 4 * s), sun, rand(0.02, 0.06), i % 4 == 0 and PALETTE.white or corona,
			0.34, { delay = delay, sweep = 0.75, trail = 0.45 })
	end
	fx:after(impact, function()
		local low = back(add3(ground, 0, -0.1, 0), 0.8)
		trail(add3(sun, 0, 3.5, 0), low, 1.3 * s, corona, 0.4, { sweep = 0.1, trail = 1 })
		trail(add3(sun, 0, 3.5, 0), low, 0.4 * s, PALETTE.white, 0.32, { sweep = 0.1, trail = 1 })
		blade(behind, 0.6, 6.5 * s, 0.35 * s, corona, 0.34)
		blade(behind, 2.55, 6.5 * s, 0.35 * s, PALETTE.gold, 0.34, 0.09)
		streaks(pos, 80, 20, PALETTE.gold, { length = 0.8, life = 0.55, from = 0.3 })
		streaks(low, 30, 10, corona, { dir = { 0, 1, 0 }, spread = 1.2, gravity = 12, life = 0.7, length = 0.35 })
		ring(ground, 0.4, 4.5 * s, 0.35 * s, corona, 0.4, { 0, 1, 0 })
		shockwave(behind, 4.0 * s, PALETTE.white)
		fx:screen("flash", 0.85, 0.3, { 1.0, 0.92, 0.85 })
		fx:screen("speedLines", 1.0, 0.8)
		punch(fx, pos, 2.2)
	end)
end

function effects.ambush(fx, pos, o)
	local c, s = o.color or PALETTE.red, o.scale
	local near = atCamera(pos)
	local behind = back(pos, 0.7)
	if not near then
		for i, angle in ipairs({ 0.6, 2.5, 1.45 }) do
			blade(behind, angle, 5.0 * s, 0.26 * s, c, 0.28, (i - 1) * 0.08)
		end
		fx:after(0.18, function()
			efk("impact", behind, 1.5 * s)
			streaks(pos, 34, 15, c, { length = 0.6, from = 0.2 })
			shockwave(behind, 2.0 * s / 0.5, PALETTE.white)
			punch(fx, pos, 1.4)
		end)
	end
	fx:screen("flash", 0.55, 0.14, { 0.8, 0.03, 0.08 })
	fx:screen("speedLines", 1.0, 0.6)
	fx:screen("vignette", 0.75, 0.6)
	fx:screen("tint", 0.55, 0.6, { 1.15, 0.55, 0.6 })
end

-- The two below last: they emit until their duration ends or fx:stop is called
function effects.sleep_z(fx, pos, o, handle)
	-- Sleep is quiet: slow cold breath and motes drifting off the head
	local c = o.color or { 0.45, 0.55, 1.0 }
	local n = 0
	fx:emit(handle, o.duration or 6, 0.16, function(at)
		n = n + 1
		local start = add3(back(at, 0.25), rand(-0.2, 0.2), rand(0.6, 0.8), rand(-0.2, 0.2))
		spawn({ shape = "sprite", style = "glow", pos = start, vel = { rand(-0.08, 0.14), rand(0.18, 0.35), rand(-0.08, 0.08) },
			size = rand(0.08, 0.16), color = rgba(c, 0.9), color1 = rgba(c, 0.3), life = 2.0, fadeIn = 0.3, fadeOut = 0.5 })
		if n % 5 == 1 then
			trail(start, add3(start, rand(0.1, 0.25), rand(0.45, 0.7), 0), 0.09, c, 1.8,
				{ alpha = 0.35, bulge = { rand(-0.18, 0.18), 0, rand(-0.18, 0.18) }, sweep = 0.8, trail = 0.6 })
		end
	end, pos, o.follow)
end

function effects.aura(fx, pos, o, handle)
	local c, s = o.color or PALETTE.red, o.scale
	local n = 0
	fx:emit(handle, o.duration or 1.5, 0.05, function(at)
		n = n + 1
		if atCamera(at) then
			if n % 8 == 1 then
				fx:screen("vignette", 0.35, 0.5)
				fx:screen("tint", 0.25, 0.5, c)
			end
			return
		end
		local ground = add3(at, 0, -1.05, 0)
		for _ = 1, 3 do
			local a = rand(0, TAU)
			local base = add3(back(ground, 0.65 * s), math.cos(a) * 0.55 * s, rand(0, 0.9), math.sin(a) * 0.45 * s)
			spawn({ shape = "streak", style = "trail", pos = base, vel = { rand(-0.2, 0.2), rand(1.6, 3.4), 0 }, drag = 1,
				size = rand(0.3, 0.8) * s / 0.7, width = rand(0.015, 0.05), color = rgba(c, 0.85), life = rand(0.25, 0.45),
				fadeIn = 0.2 })
		end
		if n % 8 == 1 then
			glow(back(at, 0.6), 2.4 * s, mul3(c, 0.18), 0.5, { fadeIn = 0.3 })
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

-- Finds the camera among the level's entities, and turns anti-aliasing on
function Fx:attach(rootEntity)
	camera = nil
	if not rootEntity then
		return
	end
	local ok, problem = pcall(function()
		for _, child in pairs(rootEntity.scene.children) do
			if child.name == "Camera" and child.entity.camera then
				camera = child.entity.transform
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
	seconds = seconds * (SCREEN_TIME[kind] or 1)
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
	o.scale = (o.scale or 1) * (SIZE[name] or 1)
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

-- Effekseer reads an effect and its textures the first time it is played. Done under the opening
-- card (far below the floor, stopped at once) rather than in the middle of the first fight.
function Fx:prewarm()
	if not RTX.VFX then
		return
	end
	for _, name in ipairs({ "break", "crit", "eclipse", "hurt", "impact", "parry", "snuff", "spell_cast", "spell_hit" }) do
		local handle = RTX.VFX.PlayEffect(EFFEKSEER .. name .. ".efkefc", 0, -100, 0, 0.1, 1)
		if handle and handle >= 0 then
			RTX.VFX.StopEffect(handle)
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
	local center = self.center or { 0.5, 0.5 }
	local screen = { centerX = center[1], centerY = center[2] }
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
