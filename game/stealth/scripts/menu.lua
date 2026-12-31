-- The start menu: a black iron panel on chains over moving paper collage. Sits on the root of
-- scenes/menu.scene.json (tools/build_menu.py); the layout is ui/menu.rml.
--
-- New Game, Load Game and Continue work on the three save slots (save.lua).
--
-- Up/Down or W/S or the d-pad to choose, Enter/Space or A to take it, Left/Right or A/D to
-- change a volume, Esc or B to go back; or point and click (mouse.lua). Test scripts press keys with RaidMenu.injected.MenuDown = true.
local Sfx = dofile("game/stealth/battle/sfx.lua")
local Settings = dofile("game/stealth/scripts/settings.lua")
local Save = dofile("game/stealth/scripts/save.lua")
local Data = dofile("game/stealth/battle/data.lua")
local Input = dofile("game/stealth/scripts/input.lua")
local Mouse = dofile("game/stealth/scripts/mouse.lua")
local GraphicsMenu = dofile("game/stealth/scripts/graphics_menu.lua")
local FIRST = dofile("game/stealth/scripts/levels/raid.lua")

local W, H = 1600, 900
local ROWS = 7
local ROW_TOP, ROW_HEIGHT = 372, 62
local NUMERALS = { "I", "II", "III", "IV" }
local LEAVE_SECONDS = 0.9

local KEYS = { "MenuUp", "MenuDown", "MenuLeft", "MenuRight", "MenuW", "MenuS", "MenuA", "MenuD",
	"MenuConfirm", "MenuSpace", "MenuBack" }
-- the pad's action for each (scripts/input.lua)
local PAD = { MenuUp = "RaidUp", MenuDown = "RaidDown", MenuLeft = "NavLeft", MenuRight = "NavRight",
	MenuConfirm = "RaidConfirm", MenuBack = "PadBack" }

local Menu = class("Menu")

function Menu:initialize(entity)
	self.exports = {}
end

local function chapterName(number)
	local scene = FIRST.chapters[number]
	local name = scene and scene:match("([^/]+)%.scene%.json$")
	return name and dofile("game/stealth/scripts/levels/" .. name .. ".lua").title
end

local function playTime(seconds)
	local minutes = math.floor(seconds / 60)
	if minutes < 60 then
		return minutes .. " min"
	end
	return string.format("%d h %02d min", math.floor(minutes / 60), minutes % 60)
end

-- A slot's two lines: what it is, and its figures
local function describe(slot, state, data)
	if state == "empty" then
		return slot .. " - Empty", "Nothing saved here"
	elseif state == "newer" then
		return slot .. " - Newer save", "Made by a later version of the game"
	elseif state ~= "ok" then
		return slot .. " - Damaged save", "Can't be read. Delete it or start over it"
	end
	local chapter = Data.chapters[data.chapter]
	-- a fight is fought at the chapter's level at least
	local level = math.max(chapter.level, data.level)
	local hp = Data.tuning.player.hp + (level - 1) * Data.tuning.player.hpPerLevel
	local title = slot .. " - " .. NUMERALS[data.chapter] .. ". " .. (chapterName(data.chapter) or "?")
	local stats = string.format("Lv %d, HP %d, %d skills, %d won%s", level, hp, #chapter.skills, data.fights,
		data.completed and ", FINISHED" or "")
	return title, stats .. "<br/>" .. playTime(data.playtime) .. " played, " .. os.date("%d %b %Y %H:%M", data.saved)
end

-- Every page is a list of rows: label, and go() or a volume key; a slot's row has a note too.
-- Returns them, the heading, and what Back does.
function Menu:rows(page, slot)
	local rows = {}
	local function add(label, go, value, note)
		rows[#rows + 1] = { label = label, go = go, value = value, note = note }
	end
	local function back(to, from)
		local go = function() self:open(to, from) end
		add("Back", go)
		return go
	end
	local function slots(choose)
		for i = 1, Save.SLOTS do
			local state, data = Save.read(i)
			local label, note = describe(i, state, data)
			add(label, choose(i, state), nil, note)
		end
	end
	if page == "chapters" then
		for i, numeral in ipairs(NUMERALS) do
			local title = chapterName(i)
			if title then
				add(numeral .. ".  " .. title, function() self:start(i) end)
			end
		end
		return rows, "// CHOOSE A CHAPTER - NOT SAVED", back("main", "Chapters")
	elseif page == "settings" then
		add("Volume", nil, "master")
		add("Music", nil, "music")
		add("Effects", nil, "sfx")
		add("Look speed", nil, "look")
		add("Mouse speed", nil, "mouse")
		add("Graphics", function() self.graphics:show() end)
		return rows, "// SETTINGS", back("main", "Settings")
	elseif page == "new" then
		slots(function(i, state)
			return function()
				if state == "empty" then
					self:newGame(i)
				else
					self:open("overwrite", nil, i)
				end
			end
		end)
		return rows, "// NEW GAME - PICK A SLOT", back("main", "New Game")
	elseif page == "load" then
		slots(function(i, state)
			return state == "ok" and function() self:continue(i) end or nil
		end)
		add("Delete a Save", function() self:open("delete") end)
		return rows, "// LOAD GAME", back("main", "Load Game")
	elseif page == "delete" then
		slots(function(i, state)
			return state ~= "empty" and function() self:open("erase", nil, i) end or nil
		end)
		return rows, "// DELETE WHICH SAVE?", back("load", "Delete a Save")
	elseif page == "overwrite" or page == "erase" then
		local from = page == "overwrite" and "new" or "delete"
		local no = function()
			self:open(from)
			self:choose(slot)
		end
		-- the harmless answer is the one already chosen
		add("No, keep it", no)
		if page == "overwrite" then
			add("Yes, overwrite", function() self:newGame(slot) end)
			return rows, "// SLOT " .. slot .. " IS IN USE. OVERWRITE IT?", no
		end
		add("Yes, delete", function()
			Save.delete(slot)
			self:open("load")
		end)
		return rows, "// DELETE SLOT " .. slot .. " FOR GOOD?", no
	end
	local latest = Save.latest()
	if latest then
		add("Continue", function() self:continue(latest) end)
	end
	add("New Game", function() self:open("new") end)
	if Save.hasAny() then
		add("Load Game", function() self:open("load") end)
	end
	add("Chapters", function() self:open("chapters") end)
	add("Settings", function() self:open("settings") end)
	add("Quit", function() self:start(nil) end)
	return rows, ""
end

function Menu:element(id)
	local element = self.elements[id]
	if not element then
		element = assert(self.document:GetElementById(id), "no element " .. id)
		self.elements[id] = element
	end
	return element
end

function Menu:style(id, property, value)
	local key = id .. "." .. property
	if self.cache[key] ~= value then
		self.cache[key] = value
		self:element(id).style[property] = value
	end
end

function Menu:text(id, value)
	local key = id .. ":text"
	if self.cache[key] ~= value then
		self.cache[key] = value
		self:element(id).inner_rml = value
	end
end

function Menu:open(page, from, slot)
	local heading
	self.items, heading, self.back = self:rows(page, slot)
	self.page, self.selected, self.pageAge = page, 1, 0
	for i, row in ipairs(self.items) do
		if row.label == from then
			self.selected = i
		end
	end
	self:text("heading", heading)
	for i = 1, ROWS do
		local row = self.items[i]
		self:style("row" .. i, "display", row and "block" or "none")
		if row then
			self:element("row" .. i):SetClass("slot", row.note ~= nil)
			self:text("label" .. i, row.label)
			self:text("note" .. i, row.note or "")
			self:style("volume" .. i, "display", row.value and "block" or "none")
		end
	end
	if self.opened then
		self.sfx:play("chain", { volume = 0.7 })
	end
	self.opened = true
end

function Menu:newGame(slot)
	Save.new(slot)
	self:depart(1, 1, 0)
end

-- Plays on from a slot
function Menu:continue(slot)
	local data = Save.load(slot)
	if not data then
		-- it has gone or broken since the page was drawn
		self:open("main")
		return
	end
	self:depart(data.chapter, data.level, data.xp)
end

-- A chapter from the list, without a slot; chapter nil: quit
function Menu:start(chapter)
	Save.detach()
	self:depart(chapter, 1, 0)
end

function Menu:depart(chapter, level, xp)
	if self.leaving then
		return
	end
	if chapter then
		RaidProgress = { level = level, xp = xp }
	end
	self.leaving = { time = 0, scene = chapter and FIRST.chapters[chapter] }
	self.sfx:play("iron")
	self.sfx:music("none")
end

function Menu:leave()
	for _, track in pairs(self.sfx.tracks) do
		track.component:stop()
	end
	self.left = true
	if self.leaving.scene then
		RTX.LoadScene(self.leaving.scene, {})
	else
		RTX.Call("QuitWindowRequest", true)
	end
end

function Menu:choose(index)
	if self.selected ~= index then
		self.selected = index
		self.sfx:play("ui_move")
	end
end

function Menu:accept(index)
	local row = self.items[index]
	if not row or self.leaving then
		return
	end
	self.selected = index
	if row.go then
		self.sfx:play("menu_select")
		row.go()
	end
end

function Menu:turn(index, direction)
	local row = self.items[index]
	if not (row and row.value) or self.leaving then
		return
	end
	self.selected = index
	local value = math.max(0, math.min(100, Settings[row.value] + 10 * direction))
	if value ~= Settings[row.value] then
		Settings[row.value] = value
		Settings.save()
		-- heard at the new volume
		self.sfx:play(row.value == "music" and "ui_move" or "chain", { volume = 0.8 })
	end
end

function Menu:setup(entity)
	for _, child in pairs(entity:getScene().children) do
		if child.name == "MenuUI" then
			self.document = rmlui.contexts["default"].documents[child.entity.ui:getDocumentID()]
		end
	end
	self.elements, self.cache = {}, {}
	self.sfx = Sfx.create(entity)
	self.sfx:music("explore")
	self.time, self.selectedShown = 0, 1

	-- The moving pieces: pose="x y w h turn(deg) drift(px) period(s) swing(deg)", by their centre
	self.pieces = {}
	local child = self:element("art").first_child
	while child do
		local n = {}
		for value in tostring(child:GetAttribute("pose")):gmatch("%S+") do
			n[#n + 1] = tonumber(value)
		end
		self.pieces[#self.pieces + 1] = { id = child.id, x = n[1], y = n[2], w = n[3], h = n[4], r = n[5],
			drift = n[6], period = n[7], swing = n[8], phase = #self.pieces * 1.7 }
		child = child.next_sibling
	end

	self.keys = {}
	for _, name in ipairs(KEYS) do
		-- Keys already held don't count as presses
		self.keys[name] = RTX.Input.IsPressed(name)
	end
	RaidMenu = self
	self.injected = {}
	self.graphics = GraphicsMenu.create(self.sfx, 88, 92)
	Input:update()
	Mouse:reset()
	Mouse:set("free")
	self:open("main")
end

-- What the pointer is over is chosen as it moves there; a click takes it
function Menu:mouse()
	local hovered, clicked = Mouse.hovered, Mouse.clicked
	local row = Mouse.number(hovered, "row") or Mouse.number(hovered, "less") or Mouse.number(hovered, "more")
	if row and self.items[row] then
		self:choose(row)
	end
	if Mouse.number(clicked, "row") then
		self:accept(Mouse.number(clicked, "row"))
	elseif Mouse.number(clicked, "less") then
		self:turn(Mouse.number(clicked, "less"), -1)
	elseif Mouse.number(clicked, "more") then
		self:turn(Mouse.number(clicked, "more"), 1)
	end
end

function Menu:input()
	Input:update()
	Mouse:set("free")
	Mouse:update()
	local pressed = {}
	for name, was in pairs(self.keys) do
		local now = RTX.Input.IsPressed(name)
		pressed[name] = (now and not was) or Input:pressed(PAD[name]) or self.injected[name] or false
		self.keys[name] = now
	end
	self.injected = {}
	if self.leaving then
		return
	end
	if self.graphics.open then
		self.graphics:input(pressed)
		return
	end
	self:mouse()
	local count = #self.items
	if pressed.MenuUp or pressed.MenuW then
		self:choose((self.selected - 2) % count + 1)
	elseif pressed.MenuDown or pressed.MenuS then
		self:choose(self.selected % count + 1)
	elseif pressed.MenuLeft or pressed.MenuA then
		self:turn(self.selected, -1)
	elseif pressed.MenuRight or pressed.MenuD then
		self:turn(self.selected, 1)
	elseif pressed.MenuConfirm or pressed.MenuSpace then
		self:accept(self.selected)
	elseif pressed.MenuBack and self.back then
		self.sfx:play("ui_back")
		self.back()
	end
end

local Ease = dofile("game/stealth/ui/ease.lua")

local function easeOut(t)
	t = 1 - math.max(0, math.min(1, t))
	return 1 - t * t * t
end

function Menu:draw(dt)
	local body = self:element("black")
	local width, height = body.offset_width, body.offset_height
	if width > 0 and height > 0 then
		local k = math.min(width / W, height / H)
		self:style("stage", "transform",
			string.format("translateX(%.1fpx) translateY(%.1fpx) scale(%.4f)", (width - W) / 2, (height - H) / 2, k))
		-- black bars where the window is not 16:9
		local side, top = math.ceil((width - W * k) / 2), math.ceil((height - H * k) / 2)
		for id, box in pairs({ bar_left = { 0, 0, side, height }, bar_right = { width - side, 0, side, height },
			bar_top = { 0, 0, width, top }, bar_bottom = { 0, height - top, width, top } }) do
			self:style(id, "left", box[1] .. "px")
			self:style(id, "top", box[2] .. "px")
			self:style(id, "width", math.max(box[3], 0) .. "px")
			self:style(id, "height", math.max(box[4], 0) .. "px")
		end
	end

	for i, piece in ipairs(self.pieces) do
		local wave = self.time * 6.2832 / piece.period + piece.phase
		-- the collage is dealt into place when the menu opens
		local from = (1 - easeOut((self.time - i * 0.06) / 1.2)) * 420
		self:style(piece.id, "transform", string.format("translateX(%.1fpx) translateY(%.1fpx) rotate(%.2fdeg)",
			piece.x - piece.w / 2 + piece.drift * math.sin(wave) + from,
			piece.y - piece.h / 2 + piece.drift * 0.4 * math.cos(wave * 0.8),
			piece.r + piece.swing * math.sin(wave * 0.9 + 1)))
	end
	-- the rays turn all the way round
	self:style("rays", "transform", string.format("translateX(580px) translateY(-250px) rotate(%.2fdeg)", self.time * 4 % 360))

	-- The panel slams down on its chains and keeps swaying a little
	local rise = Ease.bang(self.time / 0.8, 0.1)
	local leaving = self.leaving and easeOut(self.leaving.time / LEAVE_SECONDS) or 0
	self:style("hanging", "transform", string.format("translateY(%.1fpx) rotate(%.3fdeg)",
		-900 * (1 - rise), 0.25 * math.sin(self.time * 0.9)))
	-- the title is stamped on once the panel is home
	self:style("title", "transform", string.format("rotate(-4deg) scale(%.3f)",
		1 + 1.4 * (1 - Ease.bang((self.time - 0.7) / 0.5))))
	self:style("title", "opacity", string.format("%.2f", easeOut((self.time - 0.7) / 0.2)))

	-- The plate behind the chosen row slides to it
	self.pageAge = self.pageAge + dt
	self.selectedShown = self.selectedShown + (self.selected - self.selectedShown) * math.min(1, dt * 16)
	local y = ROW_TOP + (self.selectedShown - 1) * ROW_HEIGHT
	self:style("cursor", "transform", string.format("translateY(%.1fpx) rotate(-1.6deg)", y))
	self:style("shackle", "transform", string.format("translateY(%.1fpx) rotate(%.1fdeg)", y + 18,
		12 * math.sin(self.time * 4)))

	for i, row in ipairs(self.items) do
		local slide = (1 - Ease.bang((self.pageAge - (i - 1) * 0.05) / 0.35)) * -90
		self:style("row" .. i, "transform", string.format("translateX(%.1fpx)", slide + (i == self.selected and 26 or 0)))
		self:style("row" .. i, "color", i == self.selected and "#0c0b0d" or "#ece6da")
		if row.value then
			self:style("fill" .. i, "width", math.floor(Settings[row.value] * 1.2 + 0.5) .. "px")
			self:style("fill" .. i, "background-color", i == self.selected and "#0c0b0d" or "#c9a97a")
			self:text("number" .. i, tostring(Settings[row.value]))
		end
	end

	self:text("hint", Input:say("Click, or Up / Down and Enter - Esc goes back",
		"{up}{down} choose   {left}{right} change   {a} take   {b} back", 22))

	local frame = math.floor(self.time * 12)
	self:style("grain", "transform", string.format("translateX(%dpx) translateY(%dpx)",
		-((frame * 37) % 59), -((frame * 23) % 53)))
	local fade = math.max(1 - self.time / 0.8, leaving)
	self:style("fade", "opacity", string.format("%.2f", math.max(0, math.min(1, fade))))
end

function Menu:update(entity, delta)
	if self.left then
		return
	end
	if not self.sfx then
		self:setup(entity)
		return
	end
	local dt = math.min(delta / 1000, 0.05)
	self.time = self.time + dt
	self.graphics:update(delta / 1000)
	self:input()
	self.sfx:update(dt)
	if self.leaving then
		self.leaving.time = self.leaving.time + dt
		if self.leaving.time >= LEAVE_SECONDS then
			self:leave()
			return
		end
	end
	self:draw(dt)
end

function Menu:destroy(entity)
	if self.graphics then
		self.graphics:destroy()
	end
	RaidMenu = nil
	Mouse:release()
end

return Menu
