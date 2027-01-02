-- The enemy's end of the lanes: their emblem on each line, the counterpart of the player's beat star, and the
-- short animation with which it puts a blow on its lane as the enemy throws it. Each instrument the enemy can
-- follow in an attack has its own, as a skill would; a heavy blow, twins and a bat-back add to it. The emblem is
-- still unless it is placing. It only draws: the blow is on the lane, and moving, from its first frame.
--
--   local emblem = FoeEmblem.create(view, { x = FOE, lines = { [0] = y, [3] = y }, foe = "warden" })
--   emblem:place(line, kind, { heavy, twin, bat })   -- kind: "drums" .. "choir"; turns it counterclockwise
--   emblem:hurt(line)                                -- the enemy is hit: turns it clockwise
--   emblem:update(dt)
-- view is rally_view's (show, move, style, text). foe: the enemy's id (data.lua), which gives the shape.
-- Elements: ui/gen_rally.py (em<line>, and pl<i> with pl<i>_<k>).
local P = dofile("game/stealth/ui/palette.lua")

local FoeEmblem = {}
FoeEmblem.__index = FoeEmblem

-- how many placements can be playing, and how many pieces each has
FoeEmblem.SLOTS, FoeEmblem.PIECES = 8, 16
-- seconds a placing takes
FoeEmblem.SECONDS = 0.3
-- seconds a turn takes, and how long the turn for a hit is left to run before a blow may turn it back. A whole turn
-- any quicker reads as going backwards on the six pointed shapes
local TURNING, HURT = 0.6, 0.35

local BONE, ROSE = P.text, P.rose
local sin, cos, pi, max, min, abs, floor = math.sin, math.cos, math.pi, math.max, math.min, math.abs, math.floor

-- a picture (or, with none, a plain bar) w by h, its middle at the piece's place
local function piece(picture, w, h, colour, pose)
	local box = string.format("left: %dpx; top: %dpx; width: %dpx; height: %dpx;", -w // 2, -h // 2, w, h)
	local rml = picture and string.format('<img src="img/%s.png" style="%s image-color: %s;"/>', picture, box, colour)
		or string.format('<div style="%s background-color: %s;"></div>', box, colour)
	-- pose(u, line) -> x, y, degrees, scale across, scale down, opacity; u runs 0 to 1
	return { rml = rml, pose = pose }
end

local function out(u)
	return 1 - (1 - u) * (1 - u)
end
local function fade(u, from)
	return u < from and 1 or max(0, 1 - (u - from) / (1 - from))
end

-- Each kind: the pieces it puts down, and how the emblem itself is squashed as it turns: emblem(u) -> across, down
local KINDS = {}

-- drums: a stamp. A hoop slams down on the emblem
KINDS.drums = {
	emblem = function(u)
		local k = u < 0.3 and 1 - 0.35 * sin(u / 0.3 * pi) or 1
		return 2 - k, k
	end,
	pieces = function()
		return { piece("ring_fat", 96, 96, BONE, function(u)
			local s = u < 0.3 and 1.9 - 3 * u or 1 + 0.15 * out((u - 0.3) / 0.7)
			return 0, 0, 0, s, s, fade(u, 0.45)
		end) }
	end,
}

-- guitar: a cut. A blade is drawn across the emblem and the blow falls out of it
KINDS.guitar = {
	emblem = function(u)
		return 1, 1
	end,
	pieces = function()
		return { piece("slash", 112, 24, BONE, function(u)
			local v = min(1, u / 0.35)
			return 46 - 92 * out(v), -24 + 48 * out(v), -28, 0.4 + 0.9 * sin(v * pi * 0.75), 1, fade(u, 0.5)
		end) }
	end,
}

-- bass: a swell. The emblem spreads wide and low and a thick ring rolls out of it
KINDS.bass = {
	emblem = function(u)
		local k = sin(min(1, u * 1.4) * pi)
		return 1 + 0.55 * k, 1 - 0.35 * k
	end,
	pieces = function()
		return { piece("ring_fat", 80, 80, ROSE, function(u)
			local s = 0.5 + 1.3 * out(u)
			return 0, 0, 0, s * 1.35, s * 0.72, 1 - u
		end) }
	end,
}

-- synth: a glitch. Three bars jump aside in steps
KINDS.synth = {
	emblem = function(u)
		return 1, 1
	end,
	pieces = function()
		local list = {}
		for i, bar in ipairs({ { -20, 58 }, { 2, 74 }, { 22, 40 } }) do
			list[#list + 1] = piece(nil, bar[2], 7, i == 2 and ROSE or BONE, function(u)
				local step = floor(u * 9)
				local x = ({ 44, -38, 30, -22, 14, -8, 4, 0, 0 })[step + 1] or 0
				return x * (i % 2 == 0 and -1 or 1), bar[1], 0, 1, 1, fade(u, 0.6)
			end)
		end
		return list
	end,
}

-- piano: keys. Three hammers fall one after another across the lane
KINDS.piano = {
	emblem = function(u)
		return 1, 1 + 0.3 * abs(sin(u * pi * 3)) * (1 - u)
	end,
	pieces = function()
		local list = {}
		for i = 1, 3 do
			local late = (i - 1) * 0.14
			list[i] = piece(nil, 8, 40, BONE, function(u)
				local v = min(1, max(0, u - late) / 0.22)
				return (i - 2) * 22, -54 + 54 * v * v, 0, 1, 1, u < late and 0 or fade(u, late + 0.4)
			end)
		end
		return list
	end,
}

-- choir: a gathering. Four shards come in from a circle and close on the blow
KINDS.choir = {
	emblem = function(u)
		local s = u < 0.65 and 1 - 0.3 * u or 1 + 0.35 * sin((u - 0.65) / 0.35 * pi)
		return s, s
	end,
	pieces = function()
		local list = {}
		for i = 0, 3 do
			local a = i / 4 * 2 * pi + pi / 4
			list[#list + 1] = piece("diamond", 20, 20, BONE, function(u)
				local v = min(1, u / 0.65)
				local r, turn = 62 * (1 - v * v) + 16, a + v * 0.8
				return r * cos(turn), r * sin(turn) * 0.75, math.deg(turn), 1.6, 0.6, fade(u, 0.65)
			end)
		end
		return list
	end,
}

-- a heavy blow: a wide hoop closes on it
local function heavy()
	return { piece("ring_fat", 128, 128, ROSE, function(u)
		local s = 1.5 - 0.8 * out(min(1, u / 0.3))
		return 0, 0, 0, s, s, fade(u, 0.6)
	end) }
end

-- twins: a line thrown between the two emblems (put down by the upper one's)
local function twin(gap)
	return { piece(nil, 4, gap, BONE, function(u)
		return 0, gap / 2, 0, 1, out(min(1, u / 0.3)), fade(u, 0.6)
	end) }
end

-- a bat-back: a cross struck where it turns round
local function swat()
	local list = {}
	for _, turn in ipairs({ 30, -74 }) do
		list[#list + 1] = piece("slash", 112, 18, ROSE, function(u)
			local s = 0.3 + 1.1 * out(min(1, u / 0.25))
			return -8, 0, turn, s, 1, fade(u, 0.5)
		end)
	end
	return list
end

function FoeEmblem.create(view, layout)
	local self = setmetatable({ view = view, x = layout.x, lines = layout.lines, playing = {}, next = 0,
		-- the last placing of each line, which moves its emblem
		-- each line's turn: from, to (degrees, clockwise up), age, hurt; and the angle it is at
		moving = {}, turns = {} }, FoeEmblem)
	-- the enemy's own shape, from one of the two sets (ui/gen_rally.py's FOES); RTX_EMBLEMS=b shows the other
	local set = os.getenv("RTX_EMBLEMS") == "b" and "b" or "a"
	local picture = "img/foe_" .. set .. "_" .. (layout.foe or "apprentice") .. ".png"
	local face = set == "b" and ' style="image-color: ' .. BONE .. ';"' or ""
	for line in pairs(self.lines) do
		view:text("em" .. line, string.format('<img class="emback" src="%s"/><img class="emface" src="%s"%s/>',
			picture, picture, face))
	end
	return self
end

-- opts: heavy, twin (true on one of the two: the upper), bat
function FoeEmblem:place(line, kind, opts)
	opts = opts or {}
	local spec = KINDS[kind] or KINDS.choir
	local list = spec.pieces()
	local function add(more)
		for _, p in ipairs(more) do
			list[#list + 1] = p
		end
	end
	if opts.heavy then
		add(heavy())
	end
	if opts.twin then
		add(twin(abs(self.lines[0] - self.lines[3])))
	end
	if opts.bat then
		add(swat())
	end
	self.next = self.next % FoeEmblem.SLOTS + 1
	local slot = self.next
	local p = { age = 0, line = line, kind = kind, heavy = opts.heavy, twin = opts.twin, bat = opts.bat,
		list = list, emblem = spec.emblem }
	self.playing[slot] = p
	self.moving[line] = p
	-- the latest, for tests and captures
	self.last = p
	-- a blow thrown, or one batted back
	self:turn(line, -1)
	for k = 1, FoeEmblem.PIECES do
		local id = "pl" .. slot .. "_" .. k
		-- a piece's picture is written over each time: forget what was cached of it
		self.view:text(id, list[k] and list[k].rml or "")
		self.view:show(id, false)
	end
end

-- A turn of line's emblem from where it is to upright again: way 1 clockwise, -1 counterclockwise. Never less than
-- half a turn, so that it is seen
function FoeEmblem:turn(line, way, hurt)
	local now = self.turns[line]
	if now and now.hurt and not hurt and now.age < HURT then
		return
	end
	local from = now and now.angle or 0
	local to = way > 0 and (floor(from / 360) + 1) * 360 or -(floor(-from / 360) + 1) * 360
	if abs(to - from) < 180 then
		to = to + way * 360
	end
	self.turns[line] = { from = from, to = to, age = 0, angle = from, hurt = hurt }
end

function FoeEmblem:hurt(line)
	self:turn(line, 1, true)
end

function FoeEmblem:update(dt)
	local view = self.view
	for _, turning in pairs(self.turns) do
		turning.age = turning.age + dt
		local left = 1 - min(1, turning.age / TURNING)
		turning.angle = turning.to + (turning.from - turning.to) * left * left
	end
	for slot = 1, FoeEmblem.SLOTS do
		local p = self.playing[slot]
		if p then
			p.age = p.age + dt
			local u = p.age / FoeEmblem.SECONDS
			if u >= 1 then
				self.playing[slot] = nil
				view:show("pl" .. slot, false)
			else
				view:show("pl" .. slot, true)
				view:move("pl" .. slot, self.x, self.lines[p.line])
				for k, part in ipairs(p.list) do
					local id = "pl" .. slot .. "_" .. k
					local x, y, turn, sx, sy, opacity = part.pose(u)
					view:show(id, true)
					view:style(id, "transform", string.format(
						"translateX(%.1fpx) translateY(%.1fpx) rotate(%.1fdeg) scale(%.3f, %.3f)", x, y, turn, sx, sy), true)
					view:style(id, "opacity", string.format("%.2f", opacity), true)
				end
			end
		end
	end
	for line in pairs(self.lines) do
		local p = self.moving[line]
		local turn, sx, sy = self.turns[line] and self.turns[line].angle or 0, 1, 1
		if p and p.age < FoeEmblem.SECONDS then
			sx, sy = p.emblem(p.age / FoeEmblem.SECONDS)
			if p.heavy then
				sx, sy = sx * 1.25, sy * 1.25
			end
		end
		view:style("em" .. line, "transform", string.format(
			"translateX(%.1fpx) translateY(%.1fpx) rotate(%.1fdeg) scale(%.3f, %.3f)", self.x, self.lines[line], turn,
			sx, sy), true)
	end
end

return FoeEmblem
