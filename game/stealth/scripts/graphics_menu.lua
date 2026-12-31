-- The Graphics page, shared by the start menu (menu.lua) and the pause menu (pause.lua): a list on an iron
-- panel in its own document (ui/graphics.rml), worked by keys, the pad or the mouse.
--
--   local page = GraphicsMenu.create(sfx, x, y)   -- the panel's corner on a 1600 x 900 stage
--   page:show()   page:update(seconds)   page:input(pressed)   page:destroy()
--
-- pressed: { MenuUp = true, ... } with MenuUp, MenuDown, MenuLeft, MenuRight, MenuConfirm, MenuBack (and
-- MenuW, MenuS, MenuA, MenuD, MenuSpace for the same).
--
-- A change of display mode or resolution is picked with Left/Right, applied with Enter and then undone
-- unless the player keeps it in time.
local Graphics = dofile("game/stealth/scripts/graphics.lua")
local Input = dofile("game/stealth/scripts/input.lua")
local Mouse = dofile("game/stealth/scripts/mouse.lua")

local DOCUMENT = "game/stealth/ui/graphics.rml"
local W, H = 1600, 900

local REVERT_SECONDS = 12
local MODES = { [0] = "Windowed", "Borderless", "Fullscreen" }
local SWITCH = { [0] = "Off", "On" }

local Page = {}
Page.__index = Page

local function onOff(label, key)
	return { label = label, key = key, names = SWITCH }
end

local ROWS = {
	{ label = "Quality", kind = "preset" },
	{ label = "Display", kind = "mode" },
	{ label = "Resolution", kind = "resolution" },
	onOff("VSync", "vsync"),
	{ label = "Frame cap", key = "cap" },
	{ label = "Ambient occlusion", key = "ao", names = { [0] = "Off", "Low", "High" } },
	{ label = "Anti-aliasing", key = "aa", names = { [0] = "Off", "FXAA" } },
	onOff("Bloom", "bloom"),
	{ label = "Shadows", key = "shadows", names = { [0] = "Off", "Low", "High" } },
	onOff("Floor reflections", "reflections"),
	onOff("Collage filter", "collage"),
	{ label = "Reset to defaults", kind = "reset" },
	{ label = "Back", kind = "back" },
}

function Page.create(sfx, x, y)
	return setmetatable({ sfx = sfx, x = x, y = y, open = false, selected = 1 }, Page)
end

function Page:element(id)
	local element = self.elements[id]
	if not element then
		element = assert(self.document:GetElementById(id), "no element " .. id)
		self.elements[id] = element
	end
	return element
end

function Page:style(id, property, value)
	local key = id .. "." .. property
	if self.cache[key] ~= value then
		self.cache[key] = value
		self:element(id).style[property] = value
	end
end

function Page:text(id, value)
	local key = id .. ":text"
	if self.cache[key] ~= value then
		self.cache[key] = value
		self:element(id).inner_rml = value
	end
end

function Page:load()
	self.document = assert(rmlui.contexts["default"]:LoadDocument(DOCUMENT), "could not load " .. DOCUMENT)
	self.elements, self.cache = {}, {}
	local parts = {}
	for i, row in ipairs(ROWS) do
		parts[i] = string.format('<div id="g%d" class="grow" hit="gfx:%d" style="top: %dpx;"><div class="gname">%s</div>'
			.. '<div id="gl%d" class="garrow gless" hit="gfxless:%d">&lt;</div><div id="gv%d" class="gvalue"></div>'
			.. '<div id="gm%d" class="garrow gmore" hit="gfxmore:%d">&gt;</div></div>',
			i, i, 66 + (i - 1) * 48, row.label, i, i, i, i, i)
	end
	self:element("glist").inner_rml = table.concat(parts)
	self:style("gfx", "left", self.x .. "px")
	self:style("gfx", "top", self.y .. "px")
	self.document:Show()
end

function Page:destroy()
	if self.document then
		self.document:Close()
		self.document = nil
	end
	self.open = false
end

-- The window as it is chosen on the page, before it is applied
function Page:takeDisplay()
	self.mode, self.width, self.height = Graphics.mode, Graphics.width, Graphics.height
end

function Page:show()
	self.open, self.selected, self.asking = true, 1, nil
	self:takeDisplay()
	self:load()
	self.document:PullToFront()
	self:draw()
end

function Page:close()
	-- a window not yet kept goes back
	if self.asking then
		self:answer(false)
	end
	self:destroy()
	self.sfx:play("ui_back")
end

function Page:displayChanged()
	return self.mode ~= Graphics.mode or self.width ~= Graphics.width or self.height ~= Graphics.height
end

-- Tries the chosen window; it is only saved once the player says to keep it
function Page:applyDisplay()
	if not self:displayChanged() then
		return
	end
	Graphics.display(self.mode, self.width, self.height)
	self.asking = { left = REVERT_SECONDS, keep = false }
	self.sfx:play("menu_select")
end

function Page:answer(keep)
	self.asking = nil
	if keep then
		Graphics.mode, Graphics.width, Graphics.height = self.mode, self.width, self.height
		Graphics.save()
		self.sfx:play("menu_select")
	else
		Graphics.display(Graphics.mode, Graphics.width, Graphics.height)
		self:takeDisplay()
		self.sfx:play("ui_back")
	end
end

local function step(list, index, direction)
	return list[(index - 1 + direction) % #list + 1]
end

local function indexOf(list, value)
	for i, item in ipairs(list) do
		if item == value then
			return i
		end
	end
	return 1
end

function Page:sizeIndex(sizes)
	for i, size in ipairs(sizes) do
		if size[1] == self.width and size[2] == self.height then
			return i
		end
	end
	return 1
end

function Page:turn(row, direction)
	if row.kind == "preset" then
		-- from a custom mix, Right starts at Low and Left at High
		local index = Graphics.preset() or (direction > 0 and 0 or #Graphics.PRESETS + 1)
		Graphics.usePreset((index - 1 + direction) % #Graphics.PRESETS + 1)
	elseif row.kind == "mode" then
		self.mode = step(Graphics.VALUES.mode, self.mode + 1, direction)
		self.width, self.height = 0, 0
		-- back on the window as it is, so is its size: nothing is left to apply
		if self.mode == Graphics.mode then
			self.width, self.height = Graphics.width, Graphics.height
		end
	elseif row.kind == "resolution" then
		local sizes = Graphics.resolutions(self.mode)
		local size = step(sizes, self:sizeIndex(sizes), direction)
		self.width, self.height = size[1], size[2]
	elseif row.key then
		local values = Graphics.VALUES[row.key]
		Graphics.set(row.key, step(values, indexOf(values, Graphics[row.key]), direction))
	else
		return
	end
	self.sfx:play("ui_move")
end

function Page:accept(row)
	if row.kind == "back" then
		self:close()
	elseif row.kind == "reset" then
		Graphics.reset()
		self.mode, self.width, self.height = Graphics.WINDOWED, 0, 0
		self.sfx:play("menu_select")
		self:applyDisplay()
	elseif row.kind == "mode" or row.kind == "resolution" then
		self:applyDisplay()
	else
		self:turn(row, 1)
	end
end

-- The mouse chooses what it moves over; a click on a row takes it, on an arrow changes it
function Page:mouse()
	local hovered, clicked = Mouse.hovered, Mouse.clicked
	if self.asking then
		local keep = { gfxkeep = true, gfxrevert = false }
		if keep[hovered] ~= nil then
			self.asking.keep = keep[hovered]
		end
		if keep[clicked] ~= nil then
			self:answer(keep[clicked])
		end
		return
	end
	local over = Mouse.number(hovered, "gfx") or Mouse.number(hovered, "gfxless") or Mouse.number(hovered, "gfxmore")
	if over and over ~= self.selected then
		self.selected = over
		self.sfx:play("ui_move")
	end
	for hit, direction in pairs({ gfxless = -1, gfxmore = 1 }) do
		local i = Mouse.number(clicked, hit)
		if i then
			self.selected = i
			self:turn(ROWS[i], direction)
			return
		end
	end
	local i = Mouse.number(clicked, "gfx")
	if i then
		self.selected = i
		self:accept(ROWS[i])
	end
end

function Page:input(pressed)
	self:mouse()
	-- the click may have been on Back
	if not self.open then
		return
	end
	local up, down = pressed.MenuUp or pressed.MenuW, pressed.MenuDown or pressed.MenuS
	local left, right = pressed.MenuLeft or pressed.MenuA, pressed.MenuRight or pressed.MenuD
	local confirm = pressed.MenuConfirm or pressed.MenuSpace
	if self.asking then
		if up or down or left or right then
			self.asking.keep = not self.asking.keep
			self.sfx:play("ui_move")
		elseif confirm then
			self:answer(self.asking.keep)
		elseif pressed.MenuBack then
			self:answer(false)
		end
	elseif up or down then
		self.selected = (self.selected - 1 + (up and -1 or 1)) % #ROWS + 1
		self.sfx:play("ui_move")
	elseif left or right then
		self:turn(ROWS[self.selected], left and -1 or 1)
	elseif confirm then
		self:accept(ROWS[self.selected])
	elseif pressed.MenuBack then
		self:close()
	end
	if self.open then
		self:draw()
	end
end

function Page:value(row)
	if row.kind == "preset" then
		local index = Graphics.preset()
		return index and Graphics.PRESETS[index].name or "Custom"
	elseif row.kind == "mode" then
		return MODES[self.mode]
	elseif row.kind == "resolution" then
		if self.width > 0 then
			return self.width .. " x " .. self.height
		end
		return self.mode == Graphics.WINDOWED and "Maximised" or "Desktop"
	elseif row.key == "cap" then
		return Graphics.cap == 0 and "Off" or Graphics.cap .. " fps"
	elseif row.key then
		return row.names[Graphics[row.key]]
	end
end

function Page:draw()
	-- the stage is fitted to the window, as the menu's is
	local body = self:element("gbody")
	local width, height = body.offset_width, body.offset_height
	if width > 0 and height > 0 then
		self:style("gstage", "transform", string.format("translateX(%.1fpx) translateY(%.1fpx) scale(%.4f)",
			(width - W) / 2, (height - H) / 2, math.min(width / W, height / H)))
	end
	for i, row in ipairs(ROWS) do
		local chosen = i == self.selected
		self:style("g" .. i, "background-color", chosen and "#c9a97a" or "transparent")
		self:style("g" .. i, "color", chosen and "#0c0b0d" or "#ece6da")
		local value = self:value(row)
		for _, arrow in ipairs({ "gl", "gm" }) do
			self:style(arrow .. i, "display", value and chosen and "block" or "none")
		end
		if (row.kind == "mode" and self.mode ~= Graphics.mode)
			or (row.kind == "resolution" and (self.width ~= Graphics.width or self.height ~= Graphics.height)) then
			value = value .. " *"
		end
		self:text("gv" .. i, value or "")
	end

	local kind = ROWS[self.selected].kind
	local hint = Input:say("Left / Right to change - Esc goes back", "{up}{down} choose   {left}{right} change   {b} back", 22)
	if kind == "mode" or kind == "resolution" then
		hint = Input:say("Left / Right to choose - Enter applies it", "{left}{right} choose   {a} apply   {b} back", 22)
	end
	self:text("ghint", hint)

	self:style("gask", "display", self.asking and "block" or "none")
	if self.asking then
		self:text("gcount", "Reverting in " .. math.ceil(self.asking.left))
		for id, chosen in pairs({ gkeep = self.asking.keep, grevert = not self.asking.keep }) do
			self:style(id, "background-color", chosen and "#c9a97a" or "transparent")
			self:style(id, "color", chosen and "#0c0b0d" or "#ece6da")
		end
	end
end

function Page:update(seconds)
	if not self.open then
		return
	end
	if self.asking then
		self.asking.left = self.asking.left - seconds
		if self.asking.left <= 0 then
			self:answer(false)
		end
	end
	self:draw()
end

return Page
