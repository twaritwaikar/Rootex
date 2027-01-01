-- The input action layer: what the game pad does, and which device's keys to show. One table per run:
-- dofile it anywhere to get the same one (also the global RaidInput).
--
-- Keyboard keys stay in the scenes' input schemes; the pad is read here (XInput, through RTX.Input)
-- under the same action names, so a director takes a key or a button alike. The buttons of each action
-- are in Input.ACTIONS below; change them there.
--
-- A director calls Input.update() once a frame, then down(action), pressed(action), move(), look().
-- Test scripts stand in for a pad with Input.fake = { a = true, lx = 0.5, ... } (names as in BUTTONS
-- and AXES); Input.fake = { connected = false } unplugs it.
if RaidInput then
	return RaidInput
end

local Settings = dofile("game/stealth/scripts/settings.lua")

-- gainput::PadButton codes
local BUTTONS = {
	start = 44, back = 45, left = 46, right = 47, up = 48, down = 49, a = 50, b = 51, x = 52, y = 53,
	lb = 54, rb = 55, ls = 58, rs = 59,
}
local AXES = { lx = 0, ly = 1, rx = 2, ry = 3, lt = 4, rt = 5 }

local Input = {
	device = "keyboard", -- or "pad": the one used last
	now = {}, was = {}, axes = {}, connected = false,
}
RaidInput = Input

Input.ACTIONS = {
	-- menus, dialogue, skills
	RaidUp = { "up", "stickUp" },
	RaidDown = { "down", "stickDown" },
	NavLeft = { "left", "stickLeft" },
	NavRight = { "right", "stickRight" },
	RaidConfirm = { "a" },
	PadBack = { "b" },
	PadPause = { "start" },
	-- exploring
	RaidStrike = { "x" },
	RaidRun = { "rt" },
	PadRunToggle = { "ls" },
	-- rhythm combat: face buttons where the keys are under the hand, and the d-pad
	NoteUp = { "y", "up" },
	NoteLeft = { "x", "left" },
	NoteDown = { "a", "down" },
	NoteRight = { "b", "right" },
	NoteParry = { "rb", "lb" },
	-- the instrument duel: on the beat (right hand) and off it (left), and a button for each skill while
	-- choosing, in the menu's order
	DuelBeat = { "rb", "a" },
	DuelOff = { "lb", "up" },
	DuelPick1 = { "x" },
	DuelPick2 = { "y" },
	DuelPick3 = { "b" },
	DuelPick4 = { "lb" },
	DuelPick5 = { "rb" },
	-- the ether combat's two lanes, and a button for each skill
	EtherTop = { "rb" },
	EtherBottom = { "a" },
	EtherPick1 = { "left" },
	EtherPick2 = { "up" },
	EtherPick3 = { "right" },
	-- the rally combat: parries by the face button in the blow's direction, a skill held on each shoulder,
	-- trigger and the d-pad's down
	RallyUp = { "y" },
	RallyLeft = { "x" },
	RallyRight = { "b" },
	RallyDown = { "a" },
	RallySkill1 = { "lb" },
	RallySkill2 = { "rb" },
	RallySkill3 = { "lt" },
	RallySkill4 = { "rt" },
	RallySkill5 = { "down" },
	-- the click which ends a phrase (the left mouse button on the desk)
	DuelClick = { "rt" },
}

-- Radial dead zones, and how far a stick counts as fully pushed
local MOVE_DEAD, LOOK_DEAD, FULL = 0.22, 0.18, 0.95
local TRIGGER = 0.35
-- A stick used to choose: pushed this far, and let go again this far back
local PUSH, LET_GO = 0.6, 0.4
-- Radians a second with the right stick all the way, at the middle "Look speed" setting
local YAW_RATE, PITCH_RATE = 3.0, 1.8
-- Radians for each count the mouse moves, at the middle "Mouse speed" setting
local MOUSE_RATE = 0.0022

local function read(self)
	local axes, buttons = {}, {}
	local fake = self.fake
	if fake then
		self.connected = fake.connected ~= false
		for name in pairs(AXES) do
			axes[name] = self.connected and fake[name] or 0
		end
		for name in pairs(BUTTONS) do
			buttons[name] = self.connected and fake[name] or false
		end
	else
		self.connected = RTX.Input.IsPadConnected()
		for name, code in pairs(AXES) do
			axes[name] = self.connected and RTX.Input.GetPadAxis(code) or 0
		end
		for name, code in pairs(BUTTONS) do
			buttons[name] = self.connected and RTX.Input.IsPadDown(code) or false
		end
	end
	buttons.lt, buttons.rt = axes.lt > TRIGGER, axes.rt > TRIGGER
	local was = self.now
	for name, axis in pairs({ stickUp = axes.ly, stickDown = -axes.ly, stickRight = axes.lx, stickLeft = -axes.lx }) do
		buttons[name] = axis > (was[name] and LET_GO or PUSH)
	end
	return buttons, axes
end

-- Which device was used last
local function watch(self)
	local pad = false
	for name, down in pairs(self.now) do
		pad = pad or (down and not self.was[name])
	end
	local x, y, amount = self:move()
	local lx, ly, looking = self:look()
	pad = pad or amount > 0.3 or looking > 0.1

	local key = RTX.Input.IsAnyKeyDown() or RTX.WasMouseClicked()
	if pad then
		self.device = "pad"
	elseif key and not self.key then
		self.device = "keyboard"
	end
	self.key = key
end

function Input:update()
	local first = not self.started
	self.started = true
	local buttons, axes = read(self)
	-- held as the game starts is not a press
	self.was = first and buttons or self.now
	local unplugged = self.plugged and not self.connected
	self.plugged = self.connected
	self.now, self.axes = buttons, axes
	-- the pad in use was pulled out
	self.lost = unplugged and self.device == "pad" or false
	watch(self)
end

function Input:down(action)
	for _, button in ipairs(self.ACTIONS[action] or {}) do
		if self.now[button] then
			return true
		end
	end
	return false
end

-- Any one of its buttons went down this frame, whatever the others do
function Input:pressed(action)
	for _, button in ipairs(self.ACTIONS[action] or {}) do
		if self.now[button] and not self.was[button] then
			return true
		end
	end
	return false
end

-- A stick past its dead zone: its direction, and how far from 0 to 1
local function stick(x, y, dead)
	local length = math.sqrt(x * x + y * y)
	if length <= dead then
		return 0, 0, 0
	end
	return x / length, y / length, math.min(1, (length - dead) / (FULL - dead))
end

-- The left stick: x right, y ahead (a unit direction), amount 0 to 1
function Input:move()
	return stick(self.axes.lx or 0, self.axes.ly or 0, MOVE_DEAD)
end

-- The right stick: x right, y up, as shares of the fastest turn (squared, for aim near the middle)
function Input:look()
	local x, y, amount = stick(self.axes.rx or 0, self.axes.ry or 0, LOOK_DEAD)
	local speed = amount * amount * 0.7 + amount * 0.3
	return x * speed, y * speed, amount
end

-- How far to turn and tilt the camera over dt seconds
function Input:turn(dt)
	local x, y = self:look()
	local sensitivity = 0.2 + Settings.look / 100 * 1.6
	return x * YAW_RATE * sensitivity * dt, y * PITCH_RATE * sensitivity * dt
end

-- How far the mouse's movement in this frame turns and tilts the camera (right and up are positive). It is
-- a distance already, so no time comes into it. Zero unless the mouse is captured (raid.lua)
function Input:mouse()
	local moved = RTX.GetMouseDelta()
	local rate = MOUSE_RATE * (0.2 + Settings.mouse / 100 * 1.6)
	return moved.x * rate, -moved.y * rate
end

-- low and high frequency motors, 0 to 1. Nothing happens on the keyboard
function Input:rumble(low, high, seconds)
	if self.device ~= "pad" then
		return
	end
	if self.fake then
		self.rumbled = (self.rumbled or 0) + 1
	else
		RTX.Input.Rumble(low, high, seconds)
	end
end

-- Prompts --------------------------------------------------------------------

-- The drawn glyph of a button (ui/img/pad_*.png, from ui/gen_pad_art.py), as RML for documents in ui/
function Input.glyph(name, size)
	size = size or 26
	local wide = (name == "lb" or name == "rb" or name == "lt" or name == "rt") and 1.5 or 1
	return string.format('<img class="glyph" src="img/pad_%s.png" width="%d" height="%d"/>', name,
		math.floor(size * wide), size)
end

-- The left mouse button, which parries, drawn like the pad's glyphs
function Input.mouse_glyph(size)
	size = size or 26
	return string.format('<img class="glyph" src="img/mouse_left.png" width="%d" height="%d"/>',
		math.floor(size * 0.75), size)
end

-- keys: what to say on the keyboard. pad: what to say on the pad, {a} standing for that glyph
function Input:say(keys, pad, size)
	if self.device ~= "pad" then
		return keys
	end
	return (pad:gsub("{(%w+)}", function(name)
		return Input.glyph(name, size)
	end))
end

return Input
