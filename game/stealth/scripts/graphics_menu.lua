-- The Graphics page of the start menu: a list over the iron panel (#gfx in ui/menu.rml), worked with the
-- menu's own keys. menu.lua owns it:
--
--   local page = GraphicsMenu.create(menu)   page:show()   page:input(pressed)   page:update(seconds)
--
-- A change of display mode or resolution is picked with Left/Right, applied with Enter and then undone
-- unless the player keeps it in time.
local Graphics = dofile("game/stealth/scripts/graphics.lua")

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

function Page.create(menu)
	local self = setmetatable({ menu = menu, open = false, selected = 1 }, Page)
	local parts = {}
	for i, row in ipairs(ROWS) do
		parts[i] = string.format('<div id="g%d" class="grow" style="top: %dpx;"><div class="gname">%s</div>'
			.. '<div id="gv%d" class="gvalue"></div></div>', i, 66 + (i - 1) * 48, row.label, i)
	end
	menu:element("glist").inner_rml = table.concat(parts)
	return self
end

-- The window as it is chosen on the page, before it is applied
function Page:takeDisplay()
	self.mode, self.width, self.height = Graphics.mode, Graphics.width, Graphics.height
end

function Page:show()
	self.open, self.selected, self.asking = true, 1, nil
	self:takeDisplay()
	self:draw()
end

function Page:close()
	self.open = false
	self.menu:style("gfx", "display", "none")
	self.menu.sfx:play("ui_back")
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
	self.menu.sfx:play("menu_select")
end

function Page:answer(keep)
	self.asking = nil
	if keep then
		Graphics.mode, Graphics.width, Graphics.height = self.mode, self.width, self.height
		Graphics.save()
		self.menu.sfx:play("menu_select")
	else
		Graphics.display(Graphics.mode, Graphics.width, Graphics.height)
		self:takeDisplay()
		self.menu.sfx:play("ui_back")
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
	self.menu.sfx:play("ui_move")
end

function Page:accept(row)
	if row.kind == "back" then
		self:close()
	elseif row.kind == "reset" then
		Graphics.reset()
		self.mode, self.width, self.height = Graphics.WINDOWED, 0, 0
		self.menu.sfx:play("menu_select")
		self:applyDisplay()
	elseif row.kind == "mode" or row.kind == "resolution" then
		self:applyDisplay()
	else
		self:turn(row, 1)
	end
end

function Page:input(pressed)
	local up, down = pressed.MenuUp or pressed.MenuW, pressed.MenuDown or pressed.MenuS
	local left, right = pressed.MenuLeft or pressed.MenuA, pressed.MenuRight or pressed.MenuD
	local confirm = pressed.MenuConfirm or pressed.MenuSpace
	if self.asking then
		if up or down or left or right then
			self.asking.keep = not self.asking.keep
			self.menu.sfx:play("ui_move")
		elseif confirm then
			self:answer(self.asking.keep)
		elseif pressed.MenuBack then
			self:answer(false)
		end
	elseif up or down then
		self.selected = (self.selected - 1 + (up and -1 or 1)) % #ROWS + 1
		self.menu.sfx:play("ui_move")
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
	local menu = self.menu
	menu:style("gfx", "display", "block")
	for i, row in ipairs(ROWS) do
		local chosen = i == self.selected
		menu:style("g" .. i, "background-color", chosen and "#c9a97a" or "transparent")
		menu:style("g" .. i, "color", chosen and "#0c0b0d" or "#ece6da")
		local value = self:value(row)
		if value and chosen then
			value = "&lt; " .. value .. " &gt;"
		end
		if (row.kind == "mode" and self.mode ~= Graphics.mode)
			or (row.kind == "resolution" and (self.width ~= Graphics.width or self.height ~= Graphics.height)) then
			value = value .. " *"
		end
		menu:text("gv" .. i, value or "")
	end

	local kind = ROWS[self.selected].kind
	local hint = "Left / Right to change - Esc goes back"
	if kind == "mode" or kind == "resolution" then
		hint = "Left / Right to choose - Enter applies it"
	end
	menu:text("ghint", hint)

	menu:style("gask", "display", self.asking and "block" or "none")
	if self.asking then
		menu:text("gcount", "Reverting in " .. math.ceil(self.asking.left))
		for id, chosen in pairs({ gkeep = self.asking.keep, grevert = not self.asking.keep }) do
			menu:style(id, "background-color", chosen and "#c9a97a" or "transparent")
			menu:style(id, "color", chosen and "#0c0b0d" or "#ece6da")
		end
	end
end

function Page:update(seconds)
	if not (self.open and self.asking) then
		return
	end
	self.asking.left = self.asking.left - seconds
	if self.asking.left <= 0 then
		self:answer(false)
	end
	self:draw()
end

return Page
