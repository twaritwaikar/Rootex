-- How each hype level's name acts itself out: pose(act, t, i, n) is where letter i of n stands t seconds
-- after the level was reached. Which act a level has is in hype.lua's ACTS. No engine calls.
--   x, y    pixels of the badge's own design       sx, sy   stretch about the letter's middle
--   turn    degrees                                flare    0 to 1, how white-hot the letter is
local Ease = dofile("game/stealth/ui/ease.lua")

local Names = {}

local function clamp(u)
	return math.max(0, math.min(1, u))
end

local function smooth(u)
	u = clamp(u)
	return u * u * (3 - 2 * u)
end

-- up from a to b, held to c, down to d
local function swell(t, a, b, c, d)
	return math.min(smooth((t - a) / (b - a)), 1 - smooth((t - c) / (d - c)))
end

local function noise(seed)
	local v = math.sin(seed * 127.1) * 43758.5453
	return (v - math.floor(v)) * 2 - 1
end

local ACTS = {}

-- a crowd booing: the letters swell one after another, then the whole word loses heart and sags
function ACTS.boo(p, t, i, n)
	local u = t % 2.8
	local jeer = swell(u - i * 0.06, 0, 0.18, 0.2, 0.45)
	local sag = swell(u - i * 0.04, 0.8, 1.5, 2.2, 2.7)
	local side = i % 2 == 0 and 1 or -1
	p.sy = 1 + 0.4 * jeer - 0.22 * sag
	p.sx = 1 + 0.06 * sag
	p.y = -6 * jeer + 13 * sag + 3 * sag * (i / n)
	p.turn = side * 7 * sag
end

-- dull, and pressed down by what keeps arriving from above (the rows are hype_view.lua's)
function ACTS.boring(p, t)
	local press = swell((t * Names.ROW_RATE * Names.ROWS) % 1, 0, 0.35, 0.5, 1)
	p.sy = 0.86 - 0.16 * press
	p.y = 5 + 7 * press
end

-- the word opens like a mouth, the middle furthest, holds, and closes
function ACTS.yawn(p, t, i, n)
	local open = swell(t % 3, 0.1, 1.3, 1.8, 2.5)
	local middle = math.sin(math.pi * (i - 0.5) / n)
	p.sy = 1 + open * (0.08 + 0.62 * middle)
	p.sx = 1 + open * 0.1 * middle
	p.x = -(n - i) * 3.5 * open
	p.turn = (i - (n + 1) / 2) * 2.2 * open
end

-- eyes snapping open: half shut, then slammed wide one after another; half shut again before the next. Never
-- so flat that the word can't be read
function ACTS.snap(p, t, i)
	local u = t % 3
	local v = u - 0.15 - i * 0.09
	local open
	if v < 0.16 then
		open = 0.45 + 0.9 * Ease.hit(v / 0.16)
	else
		open = 1.35 - 0.35 * smooth((v - 0.16) / 0.25)
	end
	if u > 2.85 then
		open = 1 - 0.55 * smooth((u - 2.85) / 0.15)
	end
	p.sy = open
end

-- quaking, harder in fits
function ACTS.quake(p, t, i)
	local tick = math.floor(t * 30)
	local hard = 2.2 + 4 * math.max(swell(t, -0.1, 0, 0.2, 0.7), swell(t % 1.7, 0, 0.05, 0.25, 0.5))
	p.x = noise(tick * 3 + i * 17) * hard
	p.y = noise(tick * 5 + i * 31) * hard
	p.turn = noise(tick * 7 + i * 13) * hard * 1.3
end

-- a flare running along the word
function ACTS.flare(p, t, i, n)
	local at = (t % 1.5) / 1.5 * (n + 5) - 2
	local near = clamp(1 - math.abs(at - i) / 1.8)
	p.flare = smooth(near)
	p.sy = 1 + 0.22 * p.flare
	p.y = -5 * p.flare
end

-- shouted: each word slams down from large, then the mark; and it is shouted again every so often
function ACTS.shout(p, t, i, n, word)
	local u = t % 2.6
	local at = i == n and 0.62 or (word == 1 and 0.05 or 0.32)
	local big = i == n and 2.2 or 1.7
	-- the first time there is nothing there until its turn
	if t < at then
		p.sx, p.sy = 0, 0
		return
	end
	local k = u < at and 0 or 1 - Ease.hit(clamp((u - at) / 0.16))
	p.sx = 1 + (big - 1) * k * 0.25
	p.sy = 1 + (big - 1) * k
	p.y = -8 * k
	if i == n then
		p.turn = 12
		p.x = 4
	end
end

-- the tiles do the moving (ui_fire_pixel_shader.hlsl)
function ACTS.mosaic() end

-- the rows of BORING coming down: how many, and how many times a second one of them makes the whole way
Names.ROWS, Names.ROW_RATE = 2, 0.28

function Names.pose(act, t, i, n, word)
	local p = { x = 0, y = 0, sx = 1, sy = 1, turn = 0, flare = 0 }
	ACTS[act](p, t, i, n, word)
	return p
end

return Names
