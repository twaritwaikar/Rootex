-- The pause menu (#pause in ui/hud.rml), on Esc or the pad's Start button. It holds the level still and offers
-- the sound, camera and graphics settings, a restart and the way back to the start menu. raid.lua calls update(seconds) every frame and does nothing else while it returns true.
--
-- A fight can only be paused while a skill is being chosen (the ether and rally fights: at any time, the stream being
-- held with it): its blows run on the music's time. Start
-- or Esc pressed between them, or the pad pulled out, pauses at the next chance.
local Input = dofile("game/stealth/scripts/input.lua")
local Settings = dofile("game/stealth/scripts/settings.lua")
local GraphicsMenu = dofile("game/stealth/scripts/graphics_menu.lua")
local Mouse = dofile("game/stealth/scripts/mouse.lua")

local MENU = "game/stealth/scenes/menu.scene.json"
local ROWS = {
	{ "Resume" }, { "Volume", "master" }, { "Music", "music" }, { "Effects", "sfx" }, { "Look speed", "look" },
	{ "Mouse speed", "mouse" }, { "Graphics" }, { "Restart level" }, { "Main menu" },
}

local Pause = {}
Pause.__index = Pause

function Pause.create(director)
	local self = setmetatable({ director = director, open = false, selected = 1 }, Pause)
	director.hud:show("pause", false)
	self.graphics = GraphicsMenu.create(director.sfx, 480, 65)
	return self
end

function Pause:allowed()
	local director = self.director
	if director.state == "battle" then
		local view = director.battleView
		-- the ether fight has no menu, and its stream can be held where it is
		local music = view and (view.ether or view.rally)
		if music then
			return not view.ending and not music.over
		end
		return view and view.menuOpen and view.battle.phase == "command" or false
	end
	return director.state == "play" or director.state == "intro" or director.state == "cutscene"
end

-- The bodies which walk about stand still under the menu
function Pause:hold(still)
	local director = self.director
	local view = director.state == "battle" and director.battleView
	local music = view and (view.ether or view.rally)
	if music then
		music.audio:setHeld(still)
	end
	if director.state ~= "play" then
		return
	end
	local models = { director.actors.PlayerModel }
	for _, warden in ipairs(director.wardens) do
		models[#models + 1] = warden.model
	end
	for _, model in ipairs(models) do
		if still then
			model.animatedModel:stop()
		else
			model.animatedModel:play()
		end
	end
	if still then
		director.sfx:loop("chasing", false)
	end
end

function Pause:show(open)
	local director = self.director
	self.open, self.wanted, self.selected = open, false, 1
	director.hud:show("pause", open)
	if open then
		director.hud.document:PullToFront()
	end
	self:hold(open)
end

function Pause:draw()
	local hud = self.director.hud
	for i, row in ipairs(ROWS) do
		hud:text("pausel" .. i, row[1])
		hud:text("pausev" .. i, row[2] and tostring(Settings[row[2]]) or "")
		for _, id in ipairs({ "pauseless", "pausev", "pausemore" }) do
			hud:show(id .. i, row[2] ~= nil)
		end
		local element = hud.document:GetElementById("pause" .. i)
		if element then
			element:SetClass("picked", i == self.selected)
		end
	end
	hud:text("pausekeys", Input:say("Click, or arrows / WASD and Enter - Esc resume",
		"{up}{down} choose   {left}{right} change   {a} take   {b} resume", 24))
end

function Pause:turn(direction)
	local key = ROWS[self.selected][2]
	if not key then
		return
	end
	local value = math.max(0, math.min(100, Settings[key] + 10 * direction))
	if value ~= Settings[key] then
		Settings[key] = value
		Settings.save()
		self.director.sfx:play("ui_move")
	end
end

function Pause:take()
	local label = ROWS[self.selected][1]
	local director = self.director
	if ROWS[self.selected][2] then
		return
	end
	if label == "Graphics" then
		director.sfx:play("ui_select")
		director.hud:show("pause", false)
		self.graphics:show()
		return
	end
	self:show(false)
	director.sfx:play("ui_select")
	if label == "Restart level" then
		director:restart()
	elseif label == "Main menu" then
		director:load(MENU)
	end
end

-- The Graphics page has the keys and the pad until it is left
function Pause:updateGraphics(seconds, pressed)
	local director = self.director
	self.graphics:update(seconds)
	if Input:pressed("PadPause") then
		self.graphics:close()
	else
		self.graphics:input({
			MenuUp = pressed("RaidUp", "RaidForward"), MenuDown = pressed("RaidDown", "RaidBack"),
			MenuLeft = pressed("NavLeft", "RaidLeft"), MenuRight = pressed("NavRight", "RaidRight"),
			MenuConfirm = pressed("RaidConfirm", "RaidSpace"), MenuBack = pressed("PadBack", "RaidEscape"),
		})
	end
	if not self.graphics.open then
		director.hud:show("pause", true)
		self:draw()
	end
end

-- The mouse chooses what it moves over; a click takes a row or changes it by its arrows
function Pause:mouse()
	local hovered, clicked = Mouse.hovered, Mouse.clicked
	local over = Mouse.number(hovered, "pause") or Mouse.number(hovered, "less") or Mouse.number(hovered, "more")
	if over and over ~= self.selected then
		self.selected = over
		self.director.sfx:play("ui_move")
	end
	for hit, direction in pairs({ less = -1, more = 1 }) do
		local i = Mouse.number(clicked, hit)
		if i then
			self.selected = i
			self:turn(direction)
			return
		end
	end
	local i = Mouse.number(clicked, "pause")
	if i then
		self.selected = i
		self:take()
	end
end

-- Returns true while the game is to stand still
function Pause:update(seconds)
	local director = self.director
	local function pressed(...)
		for _, name in ipairs({ ... }) do
			if director:pressed(name) then
				return true
			end
		end
		return false
	end
	if not self.open then
		self.wanted = self.wanted or Input:pressed("PadPause") or director:pressed("RaidEscape") or Input.lost
		if self.wanted and not (director.debug and director.debug.open) and self:allowed() then
			self:show(true)
			self:draw()
			return true
		end
		return false
	end
	if self.graphics.open then
		self:updateGraphics(seconds, pressed)
		return true
	end
	if Input:pressed("PadPause") or pressed("PadBack", "RaidEscape") then
		self:show(false)
		director.sfx:play("ui_back")
		-- the press which closed it is not for the game
		return true
	end
	local move = (pressed("RaidDown", "RaidBack") and 1 or 0) - (pressed("RaidUp", "RaidForward") and 1 or 0)
	if move ~= 0 then
		self.selected = (self.selected - 1 + move) % #ROWS + 1
		director.sfx:play("ui_move")
	end
	local side = (pressed("NavRight", "RaidRight") and 1 or 0) - (pressed("NavLeft", "RaidLeft") and 1 or 0)
	if side ~= 0 then
		self:turn(side)
	end
	if pressed("RaidConfirm", "RaidSpace") then
		self:take()
	elseif self.open then
		self:mouse()
	end
	if self.open and not self.graphics.open then
		self:draw()
	end
	return true
end

return Pause
