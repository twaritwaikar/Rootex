-- The beat star, the player's cursor on a line of the rally's lanes: it turns a step on every beat, swells with
-- the bob and the drums and flares as a blow is met. It is drawn with a document's "starback<n>", "star<n>" and
-- "flare<n>" pictures (ui/gen_rally.py).
--
--   local star = Star.attach(document, "0")      -- star.colour keeps it one colour
--   star:beatStar({ beat, bob, drums, rest, dt }, x, y, scale, section, flare)
local Star = {}
Star.__index = Star

local P = dofile("game/stealth/ui/palette.lua")
local Ease = dofile("game/stealth/ui/ease.lua")

-- each line's colour, by the key of the same direction
Star.COLOURS = { left = P.amber, down = P.snare, right = P.cymbal, up = "#b678ff" }

local TURN = 22.5
-- as a blow is met
Star.FLASH = "#ffffff"
local STAR, RESTING = 0.85, 0.715 -- size of the star on the lane and at rest
local LEAP = 0.36 -- seconds of a jump to the lane or back
local CROUCH = 0.22 -- the share of it spent gathering to spring

local function clamp(x, a, b)
	return math.max(a, math.min(b, x))
end

local function lerp(a, b, t)
	return a + (b - a) * t
end

function Star:style(id, property, value)
	local key = id .. "." .. property
	value = self.tint and self.tint(id, property, value) or value
	if self.cache[key] ~= value then
		self.cache[key] = value
		local element = self.elements[id]
		if not element then
			element = assert(self.document:GetElementById(id), "no element " .. id)
			self.elements[id] = element
		end
		element.style[property] = value
	end
end

function Star:place(id, x, y, rotate, scale)
	self:style(id, "display", "block")
	self:style(id, "transform", string.format("translateX(%.1fpx) translateY(%.1fpx) rotate(%.1fdeg) scale(%.3f)",
		x, y, rotate or 0, scale or 1))
end

function Star.attach(document, suffix)
	return setmetatable({ document = document, elements = {}, cache = {}, away = 0, suffix = suffix }, Star)
end

-- The star's two layers, stretched by `long` along the direction `along` (degrees)
function Star:star(x, y, turn, size, along, long)
	for name, k in pairs({ starback = 1.18, star = 1 }) do
		local id = name .. (self.suffix or "")
		self:style(id, "display", "block")
		self:style(id, "transform", string.format(
			"translateX(%.1fpx) translateY(%.1fpx) rotate(%.1fdeg) scale(%.3f, %.3f) rotate(%.1fdeg) scale(%.3f)",
			x - 64, y - 64, along, long, 1 / math.sqrt(long), turn - along, size * k))
	end
end

-- The star's motion. It turns a step on every beat of
-- state.beat, and swells with state.bob and state.drums. section: there is something to press, so it is at
-- its place x, y (at scale s); otherwise it rests at state.rest, and jumps between the two over state.dt.
-- flare: nil, or { enemy, close, boost, spin } while a note is due or just met; spin, 0 to 1, is how far through
-- the half turn a perfect parry gives it, clockwise, star and flare together
function Star:beatStar(state, x, y, s, section, flare)
	-- on round by a step a beat, at rest too: it draws back and slams home on the beat. It swells and shrinks with the bob
	local beat = math.floor(state.beat)
	local into = state.beat - beat
	local angle = (beat + Ease.beat(into, 0, 1)) % (360 / TURN) * TURN
	local bob = state.bob or 0
	local met = flare and not flare.enemy
	if flare and flare.spin then
		local left = 1 - clamp(flare.spin, 0, 1)
		-- half a turn and no more: a shape of four points turned much faster reads as going backwards
		angle = angle + 180 * (1 - left * left)
	end
	local drums = state.drums
	local thud = drums and math.max(drums.kick, drums.snare * 0.7) or 0
	local pulse = 1 + 0.3 * bob + 0.18 * thud

	-- away: 0 at rest, 1 at its place
	local dt = state.dt or 0
	local flareId, starId = "flare" .. (self.suffix or ""), "star" .. (self.suffix or "")
	self.away = clamp(self.away + (section and dt or -dt) / LEAP, 0, 1)
	local a = self.away
	local rest = state.rest
	local sx, sy, along, long = x, y, 90, 1
	local k = (section and STAR or RESTING) * s * pulse
	if a > 0 and a < 1 then
		local from, to = rest, { x = x, y = y }
		if not section then
			from, to = to, rest
		end
		local u = section and a or 1 - a
		local dx, dy = to.x - from.x, to.y - from.y
		if u < CROUCH then
			-- gathered, leaning into the way it will go
			local g = math.sin(u / CROUCH * math.pi / 2)
			sx, sy = from.x, from.y
			along, long = math.deg(math.atan(dy, dx)), 1 - 0.4 * g
			k = (section and RESTING or STAR) * s
		else
			-- sprung: up in an arc and slammed into its place
			local v = (u - CROUCH) / (1 - CROUCH)
			local e = Ease.hit(v)
			local arc = math.sin(math.pi * v)
			sx, sy = from.x + dx * e, from.y + dy * e - arc * 130 * s
			local vy = dy - math.cos(math.pi * v) * math.pi * 130 * s
			along, long = math.deg(math.atan(vy, dx)), 1 + 1.3 * arc
			k = lerp(section and RESTING or STAR, section and STAR or RESTING, e) * s
		end
	else
		if a == 0 then
			sx, sy = rest.x, rest.y
			k = RESTING * s * pulse
		end
	end
	self:star(sx, sy, angle, k, along, long)
	-- self.colour: a star of one colour whatever happens
	self:style(starId, "image-color",
		met and Star.FLASH or self.colour or (flare and P.rose) or (bob > 0.5 and P.text or P.sand))
	if flare and a >= 1 then
		self:place(flareId, x - 96, y - 96, met and angle or -angle, s * STAR * (flare.close and 1.5 or 1.15) * (flare.boost or 1))
		self:style(flareId, "image-color", flare.enemy and P.rose or Star.FLASH)
	else
		self:style(flareId, "display", "none")
	end
end

return Star
