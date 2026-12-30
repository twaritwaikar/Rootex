-- The paper portraits of whoever is talking (tools/gen_portrait_art.py draws them). It only reads what
-- the HUD shows (the speaker's and the barker's name), so it doesn't matter where the lines come from.
--   conversations: the player on the left, whoever they talk to on the right, the listener dimmed
--   barks: beside the right end of the bark plate
local PLAYER = "You"

-- speaker name as the HUD shows it -> picture in ui/portraits. A name which isn't here has none
local PICTURES = {
	["You"] = "you",
	["Ysolde"] = "ysolde",
	["Tamsin"] = "tamsin",
	["Balthazar"] = "balthazar",
	["Apprentice"] = "apprentice",
	["Warden"] = "warden",
	["Ward Caster"] = "caster",
	["The Waking Ward"] = "waking_ward",
}

local ASPECT = 600 / 720 -- of the pictures
local ENTER, LEAVE = 0.28, 0.16 -- seconds

local function clamp(x, low, high)
	return x < low and low or (x > high and high or x)
end

local function easeOut(t)
	t = 1 - clamp(t, 0, 1)
	return 1 - t * t * t
end

local function backOut(t)
	t = clamp(t, 0, 1) - 1
	return 1 + 2.7 * t * t * t + 1.7 * t * t
end

local Portraits = {}
Portraits.__index = Portraits

function Portraits.create()
	-- shown: 0 off screen to 1 in place; lit: 0 listening to 1 speaking
	local function slot(id, side)
		return { id = id, side = side, shown = 0, lit = 1, style = {} }
	end
	return setmetatable({
		left = slot("portrait-left", -1), right = slot("portrait-right", 1), bark = slot("portrait-bark", 1),
	}, Portraits)
end

local function set(element, slot, property, value)
	if slot.style[property] ~= value then
		slot.style[property] = value
		element.style[property] = value
	end
end

-- want: the name to show, or nil for nobody. box: x, y, width, height once in place. turn: degrees
local function move(document, slot, want, speaking, box, turn, dt)
	local element = document:GetElementById(slot.id)
	if not element then
		return
	end
	if want and not PICTURES[want] then
		want = nil
	end
	if want and want ~= slot.name then
		-- somebody else: they come in from the edge again
		slot.name, slot.shown = want, 0
		slot.lit = speaking and 1 or 0
		element:SetAttribute("src", "portraits/" .. PICTURES[want] .. ".png")
	end
	if want then
		slot.shown = math.min(1, slot.shown + dt / ENTER)
		slot.leaving = false
		slot.box = box
	else
		slot.shown = math.max(0, slot.shown - dt / LEAVE)
		slot.leaving = true
	end
	if slot.shown <= 0 then
		slot.name = nil
		set(element, slot, "display", "none")
		return
	end
	local goal = speaking and 1 or 0
	slot.lit = slot.lit + clamp(goal - slot.lit, -dt * 8, dt * 8)
	box = slot.box
	local lit, inPlace = slot.lit, slot.leaving and easeOut(slot.shown) or backOut(slot.shown)
	local away = (1 - inPlace) * box.width * 0.7 * slot.side
	local scale = 0.93 + 0.07 * lit
	set(element, slot, "display", "block")
	set(element, slot, "left", string.format("%dpx", math.floor(box.x + 0.5)))
	set(element, slot, "top", string.format("%dpx", math.floor(box.y + 0.5)))
	set(element, slot, "width", string.format("%dpx", math.floor(box.width + 0.5)))
	set(element, slot, "height", string.format("%dpx", math.floor(box.height + 0.5)))
	set(element, slot, "opacity", string.format("%.2f", clamp(slot.shown * 2.5, 0, 1)))
	-- the listener steps back into the dark
	local grey = math.floor(96 + 159 * lit + 0.5)
	set(element, slot, "image-color", string.format("#%02x%02x%02xff", grey, math.floor(grey * 0.94),
		math.floor(grey * 0.98)))
	set(element, slot, "transform", string.format("translateX(%.1fpx) translateY(%.1fpx) rotate(%.2fdeg) scale(%.3f)",
		away, (1 - lit) * box.height * 0.04, turn + (1 - inPlace) * 9 * slot.side, scale))
end

-- unset: what an element which no script has hidden or shown counts as
local function visible(element, unset)
	local display = element and element.style.display
	if not display or display == "" then
		return unset == true
	end
	return display == "block"
end

function Portraits:update(document, dt)
	local screen = rmlui.contexts["default"].dimensions
	local panel = document:GetElementById("dialogue")
	local talking = visible(panel) and panel.offset_width > 0
	local speaker = talking and document:GetElementById("speaker").inner_rml or nil
	if not talking then
		self.partner = nil
	elseif speaker ~= PLAYER then
		self.partner = speaker
	end
	-- Beside the dialogue box, standing on the bottom of the screen; the box is drawn over their edge
	local height = screen.y * 0.45
	local width = height * ASPECT
	local overlap = width * 0.08
	local x = talking and panel.offset_left or 0
	local right = talking and panel.offset_left + panel.offset_width or screen.x
	move(document, self.left, talking and PLAYER or nil, speaker == PLAYER,
		{ x = math.min(x + overlap - width, x * 0.5 - width * 0.5 + overlap), y = screen.y - height,
			width = width, height = height }, -1.5, dt)
	move(document, self.right, self.partner, speaker ~= PLAYER,
		{ x = math.min(math.max(right - overlap, (right + screen.x) * 0.5 - width * 0.5 - overlap), screen.x - width * 0.97),
			y = screen.y - height,
			width = width, height = height }, 1.5, dt)

	local plate = document:GetElementById("bark")
	local barking = visible(plate) and plate.offset_width > 0
	local box
	if barking then
		-- also held to the plate, whose text doesn't grow with the screen
		height = math.min(screen.y * (document:IsClassSet("battle") and 0.19 or 0.25),
			math.max(plate.offset_height * 3.5, screen.y * 0.16))
		width = height * ASPECT
		box = { x = plate.offset_left + plate.offset_width - width * 0.1,
			y = math.max(0, plate.offset_top + plate.offset_height * 0.5 - height * 0.5), width = width, height = height }
		-- while exploring, the objective hangs above that end of the plate: stand below it
		local objective = document:GetElementById("objective")
		if not document:IsClassSet("battle") and objective.inner_rml ~= "" and visible(objective, true)
			and box.x + width > objective.offset_left then
			box.y = math.max(box.y, objective.offset_top + objective.offset_height + screen.y * 0.02)
		end
	end
	move(document, self.bark, barking and document:GetElementById("barkname").inner_rml or nil, true, box, 2.5, dt)
end

return Portraits
