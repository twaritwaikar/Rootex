-- The rally fight's skills, fanned out of the fighter's back, away from the enemy and where the blows fly: each a
-- slim, sharp, slanted row with a tab of its skill's colour, its name on a black plate, a segment for each charge it
-- needs (a perfect parry fills one) and the count on a chip at its end. One parry short, the last segment stays
-- empty and pulses; full, the whole row floods with the skill's colour as it goes off. The chosen one is framed,
-- larger, stands further out with what it does, hangs on a chain and bobs on the beat; the others are tied by
-- hairlines and stay still. One is always chosen (rally_rules.lua), and rally_view.lua moves through them. The
-- pieces are ui/rally.rml's (ui/gen_rally.py).
--
--   fan:update(view, battle view, battle, dt, beat's bob)   each frame the lanes are up
--   fan:charged(i) / fan:fired(i)               as the rules say so
local P = dofile("game/stealth/ui/palette.lua")

local SkillFan = {}
SkillFan.__index = SkillFan

-- each skill by its colour, as rally_stage.lua's LOOK tells it on the fighters (Ward's is silver here, to be told
-- from Lightning's blue)
local COLOURS = { fire = "#f2661a", lightning = "#3f97f2", ward = "#aab6c4", mend = "#1fae84", drain = "#c81436" }
-- a plate's design size (gen_rally.py), and how tall it is closed and with its description
local WIDE, CLOSED, OPEN = 260, 30, 48
-- where the segments start, how far the count's chip reaches past the row, and the slant's lean (gen_rally.py)
local SEGMENTS, CHIP, LEAN = 138, 50, 9
-- from one plate to the next
local STEP = 62
-- seconds: the burst out of the back, a change of choice, a bar landing, a skill going off
local OUT, PICK, LAND, FIRE = 0.22, 0.12, 0.25, 0.45

local function clamp(x, a, b)
	return x < a and a or (x > b and b or x)
end

local function lerp(a, b, t)
	return a + (b - a) * t
end

-- from 0 to 1 fast and to a dead stop: nothing here swings back or bounces
local function snap(u)
	u = 1 - clamp(u, 0, 1)
	return 1 - u * u * u * u
end

-- data: the skills (rally_data.lua)
function SkillFan.create(data)
	return setmetatable({ data = data, time = 0, open = {}, landed = {}, firedAt = {} }, SkillFan)
end

-- The list bursts out again the next time it shows
function SkillFan:close()
	self.since, self.ax = nil, nil
end

function SkillFan:charged(i)
	self.landed[i] = self.time
end

function SkillFan:fired(i)
	self.firedAt[i] = self.time
end

-- Where the fighter is on screen (its chest), and the chest-to-head distance; held still unless the camera goes
-- somewhere else, or the words would move with it
function SkillFan:anchor(battleView, w, h)
	local hero = battleView.hero
	local x, y, b = 0.31 * w, 0.4 * h, 0.09 * h
	if hero then
		local u, v = battleView:project(hero.x, 1.15, hero.z)
		local _, top = battleView:project(hero.x, 1.7, hero.z)
		x, y = clamp(u, 0.2, 0.5) * w, clamp(v, 0.3, 0.5) * h
		b = clamp(v - top, 0.06, 0.14) * h
	end
	local function held(name, value, slack)
		self[name] = clamp(self[name] or value, value - slack, value + slack)
		return self[name]
	end
	return held("ax", x, 0.05 * w), held("ay", y, 0.07 * h), held("b", b, 0.03 * h)
end

-- A strip (length by height) laid from one point to another
local function strip(view, id, x1, y1, x2, y2, length, height, s)
	local dx, dy = x2 - x1, y2 - y1
	view:style(id, "transform", string.format("translateX(%.1fpx) translateY(%.1fpx) rotate(%.2fdeg) scale(%.4f, %.4f)",
		x1, y1 - height / 2, math.deg(math.atan(dy, dx)), math.sqrt(dx * dx + dy * dy) / length, s))
end

local function place(view, id, x, y, scale, rotate)
	view:style(id, "transform", string.format("translateX(%.1fpx) translateY(%.1fpx) rotate(%.2fdeg) scale(%.3f)",
		x, y, rotate, scale), true)
end

-- a plate laid from `from` to `to` along a row
local function span(view, id, from, to, top, height, colour)
	view:show(id, true)
	view:style(id, "height", height .. "px", true)
	view:style(id, "transform", string.format("translateX(%.1fpx) translateY(%.1fpx) scaleX(%.4f)",
		(from + to) / 2 - WIDE / 2, top, (to - from) / WIDE), true)
	view:style(id, "image-color", colour, true)
end

-- One row's plates and segments. r: id, need, filled, on (chosen), full, tall, colour, time, landing
local function draw(view, r)
	local id, tall, need = r.id, r.tall, r.need
	local beat = 0.5 + 0.5 * math.sin(r.time * 11)
	local short = not r.full and r.filled == need - 1
	-- p1 the chosen one's frame, p2 the body, p3 the pulsing rim of the last empty segment, p4 the count's chip
	if r.on then
		local edge = r.full and 8 + 3 * beat or 6
		span(view, id .. "p1", -edge, WIDE + edge, -edge, tall + 2 * edge, P.text .. "ff")
	else
		view:show(id .. "p1", false)
	end
	if r.full then
		span(view, id .. "p2", 0, WIDE, 0, tall, r.colour .. (r.on and "ff" or "c0"))
	else
		span(view, id .. "p2", 0, r.on and WIDE or SEGMENTS + 2, 0, tall, P.shade .. (r.on and "ff" or "e8"))
	end
	local share = (WIDE - LEAN) / need
	local f = (WIDE - SEGMENTS) / WIDE
	if short then
		local from = SEGMENTS + (WIDE - SEGMENTS) * (need - 1) / need
		span(view, id .. "p3", from - 4 - 3 * beat, WIDE + 4 + 3 * beat, -6 - 4 * beat, tall + 12 + 8 * beat,
			P.text .. string.format("%02x", math.floor(90 + 165 * beat)))
	else
		view:show(id .. "p3", false)
	end
	span(view, id .. "p4", WIDE + 3, WIDE + CHIP, 2, tall - 4, P.shade .. "f4")
	for k = 1, need do
		-- each picture is scaled about its own middle, then moved to where the squeezed row has it
		local mid = (k - 0.5) * share + LEAN / 2
		local move = string.format("translateX(%.1fpx) scaleX(%.4f)", SEGMENTS + mid * f - mid, f)
		local lit = k <= r.filled and not r.full
		local last = short and k == need
		for _, bar in ipairs({ id .. "b" .. k, id .. "_" .. k }) do
			view:style(bar, "height", tall .. "px", true)
			view:style(bar, "transform", move, true)
		end
		view:show(id .. "b" .. k, not r.full and not lit)
		view:style(id .. "b" .. k, "image-color", last and P.shade .. "ff" or P.sand .. (r.on and "48" or "30"), true)
		view:show(id .. "_" .. k, lit)
		-- (white as it lands)
		view:style(id .. "_" .. k, "image-color", (k == r.filled and r.landing) and P.text or r.colour .. "ff", true)
	end
end

function SkillFan:update(view, battleView, battle, dt, bob)
	self.time = self.time + dt
	local t, count = self.time, #self.data
	local chosen = battle:skill()
	if not self.since then
		self.since, self.chosen, self.picked = t, chosen, t
	elseif chosen ~= self.chosen then
		self.chosen, self.picked = chosen, t
	end
	local size = rmlui.contexts["default"].dimensions
	local w, h = size.x, size.y
	local s = math.max(0.45, math.min(2.4, math.min(w / 1600, h / 900)))
	local ax, ay, b = self:anchor(battleView, w, h)
	local pick = snap((t - self.picked) / PICK)

	-- the chosen plate grows to hold its description, and the ones under it make room
	local total = 0
	for i = 1, count do
		local open = self.open[i] or 0
		open = open + ((i == chosen and 1 or 0) - open) * math.min(1, dt * 24)
		self.open[i] = open
		total = total + open * (OPEN - CLOSED)
	end
	local mid = (count + 1) / 2
	local top = ay - b * 0.7 - (mid - 1) * STEP * s - total * s / 2
	local above = 0
	-- where they all come from: behind the shoulders
	local fromX, fromY = ax - b * 0.45, ay - b * 0.15
	local ex, ey
	for i, skill in ipairs(self.data) do
		local id, link, on = "sk" .. i, "sl" .. i, i == chosen
		local intro = snap((t - self.since - (i - 1) * 0.025) / OUT)
		local d = (i - mid) / (mid - 1)
		local extra = self.open[i] * (OPEN - CLOSED)
		local age = self.firedAt[i] and t - self.firedAt[i]
		local going = age and age < FIRE and 1 - age / FIRE or 0
		local scale = s * (on and 1.1 or 0.92) * lerp(0.4, 1, intro)
		-- its right end, well behind the fighter: the middle ones furthest
		local x = ax - b * (1.9 + 0.35 * (1 - d * d)) - (on and 22 * s * pick or 0)
		x = math.max(x, WIDE * s * 1.1 + 24 * s)
		local y = top + (i - 1) * STEP * s + above
		above = above + extra * s
		local out = on and math.min(6, 4.7 * (bob or 0)) * s or 0
		local way = math.atan(y - fromY, x - fromX)
		local px = lerp(fromX, x, intro) + math.cos(way) * out
		local py = lerp(fromY, y, intro) + math.sin(way) * out
		local tall = math.floor(CLOSED + extra + 0.5)
		for _, part in ipairs({ "", "tab" }) do
			view:style(id .. part, "height", tall .. "px", true)
		end
		-- (a plate grows about the middle of its right end)
		place(view, id, px - WIDE, py - CLOSED / 2, scale, -d * 5)

		-- (a skill which goes off is spent at once: it stays flooded while it goes)
		local full = going > 0 or battle.fill[i] >= skill.need
		local filled = full and skill.need or battle.fill[i]
		local colour = COLOURS[skill.id]
		view:text(id .. "have", filled .. " / " .. skill.need)
		view:show(id .. "desc", self.open[i] > 0.6)
		view:style(id .. "tab", "image-color", colour, true)
		view:style(id .. "label", "color", (on or full) and P.text or P.sand)
		view:style(id .. "have", "color", on and P.text or P.sand)
		draw(view, { id = id, need = skill.need, filled = filled, on = on, full = full, tall = tall, colour = colour,
			time = t, landing = self.landed[i] ~= nil and t - self.landed[i] < LAND / 2 })

		view:show(link, not on and intro > 0.05)
		if on then
			ex, ey = px + (CHIP - 6) * s, py
		else
			strip(view, link, fromX, fromY, px + (CHIP - 4) * s, py, 256, 48, s)
		end
	end

	-- the chain the chosen one hangs on
	strip(view, "schain", fromX, fromY, ex, ey, 192, 28, s)
end

return SkillFan
