-- The enemy's end of the lanes: an iron emblem to each line, the counterpart of the player's beat star, and the
-- short animation with which it puts a blow on its lane as the enemy throws it. Each instrument the enemy can
-- follow in an attack has its own, as a skill would; a heavy blow, twins and a bat-back add to it. The emblem is
-- still unless it is placing. It only draws: the blow is on the lane, and moving, from its first frame.
--
--   local emblem = FoeEmblem.create(view, { x = FOE, lines = { [0] = y, [3] = y } })
--   emblem:place(line, kind, { heavy, twin, bat })   -- kind: "drums" .. "choir"
--   emblem:update(dt)
-- view is rally_view's (show, move, style, text). Elements: ui/gen_rally.py (em<line>, and pl<i> with pl<i>_<k>).
local P = dofile("game/stealth/ui/palette.lua")

local FoeEmblem = {}
FoeEmblem.__index = FoeEmblem

-- how many placements can be playing, and how many pieces each has
FoeEmblem.SLOTS, FoeEmblem.PIECES = 8, 16
-- seconds a placing takes
FoeEmblem.SECONDS = 0.3

local BONE, IRON, INK, ROSE = P.text, "#a89ea2", P.shade, P.rose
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

-- Each kind: the pieces it puts down, and how the emblem itself moves: pose(u) -> degrees, across, down
local KINDS = {}

-- drums: a stamp. A heavy hoop slams down on the emblem and the skin jolts sideways
KINDS.drums = {
	emblem = function(u)
		local k = u < 0.3 and 1 - 0.35 * sin(u / 0.3 * pi) or 1
		return 0, 2 - k, k
	end,
	pieces = function()
		local list = { piece("ring_fat", 96, 96, BONE, function(u)
			local s = u < 0.3 and 1.9 - 3 * u or 1 + 0.15 * out((u - 0.3) / 0.7)
			return 0, 0, 0, s, s, fade(u, 0.45)
		end) }
		for _, side in ipairs({ -1, 1 }) do
			for _, y in ipairs({ -14, 14 }) do
				list[#list + 1] = piece(nil, 26, 6, IRON, function(u)
					local v = max(0, u - 0.3) / 0.7
					return side * (44 + 30 * out(v)), y, 0, 1 - 0.6 * v, 1, u < 0.3 and 0 or fade(v, 0.4)
				end)
			end
		end
		return list
	end,
}

-- guitar: a cut. A blade is drawn across the emblem and the blow falls out of it
KINDS.guitar = {
	emblem = function(u)
		return -50 * sin(min(1, u * 1.6) * pi), 1, 1
	end,
	pieces = function()
		local function blade(w, h, colour, late, drop)
			return piece("slash", w, h, colour, function(u)
				local v = min(1, max(0, u - late) / 0.35)
				return 46 - 92 * out(v), drop - 24 + 48 * out(v), -8, 0.4 + 0.9 * sin(v * pi * 0.75), 1,
					u < late and 0 or fade(u, 0.5)
			end)
		end
		return { blade(110, 42, INK, 0, 5), blade(104, 30, BONE, 0, 0), blade(80, 14, ROSE, 0.12, -9) }
	end,
}

-- bass: a swell. The emblem spreads wide and low and two thick rings roll out of it
KINDS.bass = {
	emblem = function(u)
		local k = sin(min(1, u * 1.4) * pi)
		return 0, 1 + 0.55 * k, 1 - 0.35 * k
	end,
	pieces = function()
		local function wave(late, colour)
			return piece("ring_fat", 80, 80, colour, function(u)
				local v = max(0, u - late) / (1 - late)
				local s = 0.5 + 1.3 * out(v)
				return 0, 0, 0, s * 1.35, s * 0.72, u < late and 0 or 1 - v
			end)
		end
		return { wave(0, ROSE), wave(0.28, BONE) }
	end,
}

-- synth: a glitch. Square slices of the emblem jump aside in steps
KINDS.synth = {
	emblem = function(u)
		local step = floor(u * 8)
		return step < 6 and step % 2 * 45 or 0, 1, 1
	end,
	pieces = function()
		local list = {}
		for i, bar in ipairs({ { -26, 54, BONE }, { -9, 40, ROSE }, { 8, 66, IRON }, { 24, 34, BONE } }) do
			list[#list + 1] = piece(nil, bar[2], 11, bar[3], function(u)
				local step = floor(u * 9)
				local x = ({ 44, -38, 30, -22, 14, -8, 4, 0, 0 })[step + 1] or 0
				return x * (i % 2 == 0 and -1 or 1), bar[1], 0, (step + i) % 4 == 0 and 0.5 or 1, 1, fade(u, 0.6)
			end)
		end
		return list
	end,
}

-- piano: keys. Five hammers fall one after another across the lane
KINDS.piano = {
	emblem = function(u)
		return 0, 1, 1 + 0.3 * abs(sin(u * pi * 5)) * (1 - u)
	end,
	pieces = function()
		local list = {}
		for i = 1, 5 do
			local late = (i - 1) * 0.11
			local function at(u)
				local v = min(1, max(0, u - late) / 0.22)
				return (i - 3) * 17, -54 + 54 * v * v, 0, 1, 1, u < late and 0 or fade(u, late + 0.4)
			end
			list[#list + 1] = piece(nil, 14, 46, INK, at)
			list[#list + 1] = piece(nil, 8, 40, i % 2 == 0 and IRON or BONE, at)
		end
		return list
	end,
}

-- choir: a gathering. Six shards of iron come in from a circle and close on the blow
KINDS.choir = {
	emblem = function(u)
		local s = u < 0.65 and 1 - 0.3 * u or 1 + 0.35 * sin((u - 0.65) / 0.35 * pi)
		return 60 * out(u) % 60, s, s
	end,
	pieces = function()
		local list = {}
		for i = 0, 5 do
			local a = i / 6 * 2 * pi
			list[#list + 1] = piece("diamond", 20, 20, i % 2 == 0 and BONE or ROSE, function(u)
				local v = min(1, u / 0.65)
				local r, turn = 62 * (1 - v * v) + 16, a + v * 1.4
				return r * cos(turn), r * sin(turn) * 0.75, math.deg(turn), 1.6, 0.7, fade(u, 0.65)
			end)
		end
		return list
	end,
}

-- a heavy blow: two iron chains clamp shut over it from above and below
local function heavy()
	local list = {}
	for _, side in ipairs({ -1, 1 }) do
		list[#list + 1] = piece("chain_iron", 104, 22, "#ffffff", function(u)
			local v = min(1, u / 0.3)
			return 0, side * (62 - 34 * v * v), side * 8, 1, 1, fade(u, 0.6)
		end)
	end
	return list
end

-- twins: an iron bar thrown between the two emblems (put down by the upper one's)
local function twin(gap)
	return { piece(nil, 12, gap, INK, function(u)
		return 0, gap / 2, 0, 1, out(min(1, u / 0.3)), fade(u, 0.6)
	end), piece(nil, 4, gap, BONE, function(u)
		return 0, gap / 2, 0, 1, out(min(1, u / 0.3)), fade(u, 0.6)
	end) }
end

-- a bat-back: a cross struck where it turns round
local function swat()
	local list = {}
	for _, turn in ipairs({ 30, -74 }) do
		list[#list + 1] = piece("slash", 112, 22, ROSE, function(u)
			local s = 0.3 + 1.1 * out(min(1, u / 0.25))
			return -8, 0, turn, s, 1, fade(u, 0.5)
		end)
	end
	return list
end

function FoeEmblem.create(view, layout)
	local self = setmetatable({ view = view, x = layout.x, lines = layout.lines, playing = {}, next = 0,
		-- the last placing of each line, which moves its emblem
		moving = {} }, FoeEmblem)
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
	for k = 1, FoeEmblem.PIECES do
		local id = "pl" .. slot .. "_" .. k
		-- a piece's picture is written over each time: forget what was cached of it
		self.view:text(id, list[k] and list[k].rml or "")
		self.view:show(id, false)
	end
end

function FoeEmblem:update(dt)
	local view = self.view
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
		local turn, sx, sy = 0, 1, 1
		if p and p.age < FoeEmblem.SECONDS then
			turn, sx, sy = p.emblem(p.age / FoeEmblem.SECONDS)
			if p.heavy then
				sx, sy = sx * 1.25, sy * 1.25
			end
			if p.bat then
				turn = turn + 180 * out(min(1, p.age / FoeEmblem.SECONDS))
			end
		end
		view:style("em" .. line, "transform", string.format(
			"translateX(%.1fpx) translateY(%.1fpx) rotate(%.1fdeg) scale(%.3f, %.3f)", self.x, self.lines[line], turn,
			sx, sy), true)
	end
end

return FoeEmblem
