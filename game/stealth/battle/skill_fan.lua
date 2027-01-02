-- The rally fight's skills, fanned out of the fighter's back, away from the enemy and where the blows fly: each a
-- slim, sharp, slanted row with a tab of its skill's colour, in as many segments as it needs charge (a perfect
-- parry fills one) with thin gaps the scene shows through, over a second layer in a colour which goes with it. The
-- chosen one stands further out with what it does, hangs on a chain and bobs on the beat; the others are tied by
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
-- the layer under each plate
local UNDER = { fire = "#ffc53d", lightning = "#9fe8ff", ward = "#5f6e8c", mend = "#c4ef6a", drain = "#ff6a95" }

-- a plate's design size (gen_rally.py), and how tall it is closed and with its description
local WIDE, CLOSED, OPEN = 260, 30, 48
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
		local scale = s * (on and 1.04 or 0.94) * lerp(0.4, 1, intro)
		-- its right end, well behind the fighter: the middle ones furthest
		local x = ax - b * (1.9 + 0.35 * (1 - d * d)) - (on and 22 * s * pick or 0)
		x = math.max(x, WIDE * s * 1.04 + 34 * s)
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

		local filled = battle.fill[i]
		local colour = COLOURS[skill.id]
		view:text(id .. "have", filled .. " / " .. skill.need)
		view:show(id .. "desc", self.open[i] > 0.6)
		view:style(id .. "tab", "image-color", colour, true)
		view:style(id .. "label", "color", on and P.text or P.sand)
		view:style(id .. "have", "color", on and P.text or P.sand)
		-- a bar for each charge it needs, across the whole plate
		local land = self.landed[i] and t - self.landed[i] or LAND
		for k = 1, skill.need do
			local bar = id .. "_" .. k
			-- as it goes off every bar is lit once more, white first
			local lit = k <= filled or going > 0.3
			local white = going > 0.6 or (k == filled and land < LAND / 2)
			view:style(bar, "image-color",
				white and P.text or (colour .. (lit and (on and "e8" or "90") or (on and "38" or "24"))), true)
			view:style(bar, "height", tall .. "px", true)
			view:style(id .. "b" .. k, "height", tall .. "px", true)
			view:style(id .. "u" .. k, "height", tall .. "px", true)
			view:style(id .. "r" .. k, "height", tall .. "px", true)
			view:style(id .. "r" .. k, "image-color", P.text .. (on and "ff" or "58"), true)
			view:style(id .. "b" .. k, "image-color", P.shade .. (on and "f6" or "c8"), true)
			view:style(id .. "u" .. k, "image-color", UNDER[skill.id] .. (on and "ff" or "48"), true)
		end

		view:show(link, not on and intro > 0.05)
		if on then
			ex, ey = px - 6 * s, py
		else
			strip(view, link, fromX, fromY, px - 4 * s, py, 256, 48, s)
		end
	end

	-- the chain the chosen one hangs on
	strip(view, "schain", fromX, fromY, ex, ey, 192, 28, s)
end

return SkillFan
