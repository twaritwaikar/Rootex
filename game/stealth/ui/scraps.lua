-- An enemy's shout as a ransom note: the words cut out on scraps of paper, card and iron, which burst out of
-- the speaker's head and then hold still beside it, clear of what the player has to read. It writes .scrap
-- and .edge elements into the HUD's #scraps (styled in ui/build.py); scripts/barks.lua says what and when.
-- They are new elements for every note: RmlUi keeps the old box of one whose words only change.
--
--   local scraps = Scraps.create(hud)
--   scraps:show(name, line, where)   where() gives {x, y, z} of the speaker's head and a list of screen
--                                    rectangles {left, top, right, bottom} (fractions) to stay off
--   scraps:update(dt)   scraps:hide()
local Scraps = {}
Scraps.__index = Scraps

local Ease = dofile("game/stealth/ui/ease.lua")

local TEXT = 0.043 -- font size as a share of the height of a 16:9 picture
local WIDEST = 9 -- ems of words in a row
local BURST = 0.35 -- seconds to slam into place
local STAGGER = 0.045 -- seconds from one scrap to the next
local SLACK = 0.03 -- of the screen's height: the head moves this far before the note follows
-- the papers of the words in turn
local PAPERS = { "", "iron", "card", "", "card", "iron", "" }
local TILT = { -4, 3, -2, 5, -3, 2, -5 }

local function clamp(x, a, b)
	return math.max(a, math.min(b, x))
end

-- One or two words to a scrap: a short word goes with the next
local function cut(line)
	local pieces, held = {}, nil
	for word in line:gmatch("%S+") do
		held = held and (held .. " " .. word) or word
		if #held > 3 or held:find("[%.%?!,]$") then
			pieces[#pieces + 1], held = held, nil
		end
	end
	if held then
		pieces[#pieces + 1] = held
	end
	return pieces
end

local function escape(s)
	return (s:gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;"))
end

function Scraps.create(hud)
	return setmetatable({ hud = hud, note = nil }, Scraps)
end

local function set(element, property, value)
	element.style[property] = value
end

function Scraps:element(id)
	return self.hud.document:GetElementById(id)
end

function Scraps:hide()
	self.note = nil
	self:element("scraps").inner_rml = ""
end

function Scraps:show(name, line, where)
	local words = cut(line)
	table.insert(words, 1, name)
	local screen = rmlui.contexts["default"].dimensions
	local font = math.min(screen.y, screen.x * 9 / 16) * TEXT
	local edges, papers, pieces = {}, {}, {}
	for i, word in ipairs(words) do
		local paper = i == 1 and "who" or PAPERS[(i - 2) % #PAPERS + 1]
		-- a shout ends in red
		if i == #words and word:find("!$") then
			paper = "blood"
		end
		local dark = paper == "iron" or paper == "who"
		if dark then
			edges[#edges + 1] = string.format('<div class="edge" id="edge%d"></div>', i)
		end
		-- unseen until it has been measured and has started to fly
		papers[i] = string.format('<div class="scrap %s" id="scrap%d" style="font-size: %dpx;">%s</div>', paper, i,
			math.floor(font * (i == 1 and 0.72 or 1) + 0.5), escape(word))
		pieces[i] = { dark = dark, tilt = TILT[(i - 1) % #TILT + 1] }
	end
	-- the edges first, so that they lie under
	self:element("scraps").inner_rml = table.concat(edges) .. table.concat(papers)
	self.note = { pieces = pieces, where = where, font = font, age = 0 }
end

-- Rows of words under the name, each centred: every scrap's place from the note's top left corner
function Scraps:arrange(note)
	local rows, row = {}, nil
	for i, piece in ipairs(note.pieces) do
		local element = self:element("scrap" .. i)
		piece.w, piece.h = element.offset_width, element.offset_height
		if piece.w <= 0 then
			return false
		end
		if i == 1 or i == 2 or row.width + piece.w > WIDEST * note.font then
			row = { width = 0, height = 0 }
			rows[#rows + 1] = row
		end
		row[#row + 1] = piece
		row.width = row.width + piece.w - note.font * 0.06
		row.height = math.max(row.height, piece.h)
	end
	local width = 0
	for _, r in ipairs(rows) do
		width = math.max(width, r.width)
	end
	local y = 0
	for n, r in ipairs(rows) do
		local x = n == 1 and 0 or (width - r.width) / 2
		for j, piece in ipairs(r) do
			piece.x, piece.y = x, y + (j % 2) * note.font * 0.08
			x = x + piece.w - note.font * 0.06
		end
		y = y + r.height * 0.98
	end
	note.width, note.height = width, y
	return true
end

-- Where the note may hang from a head at (x, y), best first: above, up to a side, beside, below
local function spots(note, x, y)
	local w, h, gap = note.width, note.height, note.font
	return {
		{ x - w / 2, y - h - gap * 0.6 },
		{ x + gap, y - h - gap * 0.3 },
		{ x - w - gap, y - h - gap * 0.3 },
		{ x + gap * 2, y },
		{ x - w - gap * 2, y },
		{ x - w / 2, y + gap * 6 },
	}
end

-- The share of the note which lies on something to keep clear
local function covered(note, left, top, keep, screen)
	local area = 0
	for _, r in ipairs(keep) do
		local w = math.min(left + note.width, r[3] * screen.x) - math.max(left, r[1] * screen.x)
		local h = math.min(top + note.height, r[4] * screen.y) - math.max(top, r[2] * screen.y)
		if w > 0 and h > 0 then
			area = area + w * h
		end
	end
	return area / (note.width * note.height)
end

function Scraps:update(dt)
	local note = self.note
	-- measured every frame: there are no sizes until the first has been laid out
	if not note or not self:arrange(note) then
		return
	end
	note.age = note.age + dt
	local screen = rmlui.contexts["default"].dimensions
	local head, keep = note.where()
	local u, v
	if RTX.VFX then
		u, v = RTX.VFX.Project(head[1], head[2], head[3])
	end
	-- behind the camera or off the picture: at the top edge, towards where it was
	local x = clamp(u or 0.5, 0.06, 0.94) * screen.x
	local y = clamp(v or 0.1, 0.1, 0.9) * screen.y
	-- held until the head has really moved, so that the words don't stir with the camera's breathing
	local slack = SLACK * screen.y
	if not note.ax then
		note.ax, note.ay = x, y
	end
	local far = math.sqrt((x - note.ax) ^ 2 + (y - note.ay) ^ 2)
	if far > slack then
		note.ax, note.ay = x + (note.ax - x) * slack / far, y + (note.ay - y) * slack / far
	end

	local margin = note.font * 0.4
	local function place(i)
		local spot = spots(note, note.ax, note.ay)[i]
		return clamp(spot[1], margin, screen.x - note.width - margin), clamp(spot[2], margin,
			screen.y - note.height - margin)
	end
	local left, top
	if note.spot then
		left, top = place(note.spot)
	end
	-- it stays in its spot until something it would hide turns up there
	if not note.spot or covered(note, left, top, keep, screen) > 0.02 then
		local best, least
		for i = 1, #spots(note, 0, 0) do
			local l, t = place(i)
			local hidden = covered(note, l, t, keep, screen)
			if not least or hidden < least - 0.02 then
				best, least = i, hidden
			end
		end
		note.spot = best
		left, top = place(best)
	end

	local edge = math.max(2, note.font * 0.07)
	for i, piece in ipairs(note.pieces) do
		local since = note.age - (i - 1) * STAGGER
		local t = Ease.bang(since / BURST)
		local shown = since > 0 and "visible" or "hidden"
		local px = math.floor(x + (left + piece.x - x) * t + 0.5)
		local py = math.floor(y + (top + piece.y - y) * t + 0.5)
		if t >= 1 then
			px, py = math.floor(left + piece.x + 0.5), math.floor(top + piece.y + 0.5)
		end
		local turn = string.format("rotate(%.1fdeg) scale(%.2f)", piece.tilt * (2 - t), 1.6 - 0.6 * t)
		local element = self:element("scrap" .. i)
		set(element, "visibility", shown)
		set(element, "left", px .. "px")
		set(element, "top", py .. "px")
		set(element, "transform", turn)
		if piece.dark then
			local under = self:element("edge" .. i)
			set(under, "visibility", shown)
			set(under, "left", math.floor(px - edge) .. "px")
			set(under, "top", math.floor(py - edge) .. "px")
			set(under, "width", math.floor(piece.w + edge * 2) .. "px")
			set(under, "height", math.floor(piece.h + edge * 2) .. "px")
			set(under, "transform", turn)
		end
	end
end

return Scraps
