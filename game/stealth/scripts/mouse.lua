-- The mouse, for every screen. One table per run: dofile it anywhere to get the same one (also the global
-- RaidMouse).
--
-- A document marks what can be taken with an attribute, hit="row:2"; the listeners are on the whole
-- context, so markup which is rewritten keeps working. A director calls Mouse:update() once a frame and
-- then reads
--   Mouse.clicked   the hit of what was clicked, "" elsewhere, nil without a click
--   Mouse.hovered   the hit of what the mouse has just been moved over ("" elsewhere), nil while it rests,
--                   so that a resting cursor never takes the highlight from the keys or the pad
--   Mouse.wheel     notches the wheel was turned, down positive
-- A click is a press and a release on the same thing under the same pointer mode: one which began on
-- another screen, in the debug panel or in feedback does nothing.
--
-- Mouse:set(mode) says what the pointer is now:
--   "held"    none: hidden and held in the window (exploring, timed notes)
--   "window"  a cursor which stays inside the window (cards, dialogue, choosing a skill)
--   "free"    a cursor which can leave (menus, pause, the debug panel)
if RaidMouse then
	return RaidMouse
end

local Input = dofile("game/stealth/scripts/input.lua")

-- A cursor moves this far before it counts, in UI pixels
local MOVED = 3

local Mouse = {}
RaidMouse = Mouse

-- Forgets what has been pressed and where the cursor was
function Mouse:reset()
	self.down, self.from, self.pendingClick, self.pendingHover = nil, nil, nil, nil
	self.clicked, self.hovered = nil, nil
	self.pendingWheel, self.wheel = 0, 0
end

function Mouse:set(mode)
	-- only the game has a say in the cursor, not the editor's play mode
	if not RTX.IsMouseless() then
		return
	end
	if mode ~= self.mode then
		self.mode = mode
		self:reset()
	end
	-- each frame, as feedback and the debug panel change it too
	if mode == "held" then
		RTX.SetMouseShown(false)
		RTX.SetMouseCaptured(true)
	else
		RTX.SetMouseCaptured(false)
		RTX.SetMouseShown(true)
	end
	RTX.SetMouseConfined(mode == "window")
end

-- Gives the cursor back as a scene goes
function Mouse:release()
	self.mode = nil
	self:reset()
	RTX.SetMouseCaptured(false)
	RTX.SetMouseConfined(false)
	RTX.SetMouseShown(false)
end

function Mouse:update()
	self.clicked, self.hovered = self.pendingClick, self.pendingHover
	self.pendingClick, self.pendingHover = nil, nil
	self.wheel, self.pendingWheel = self.pendingWheel or 0, 0
end

-- The number in "name:number", nil for anything else
function Mouse.number(hit, name)
	return hit and tonumber(hit:match("^" .. name .. ":(%d+)$"))
end

-- nil in the debug panel, which listens for itself
local function hitOf(element)
	while element do
		local hit = element:GetAttribute("hit")
		if hit then
			return tostring(hit)
		end
		if element.id == "debug-panel" then
			return nil
		end
		element = element.parent_node
	end
	return ""
end

local function ignored()
	local debug = RaidDirector and RaidDirector.debug
	return debug and debug.open
end

local function listen(name, handler)
	rmlui.contexts["default"]:AddEventListener(name, function(event)
		local ok, problem = pcall(handler, event)
		if not ok then
			print("ERROR: mouse: " .. tostring(problem))
		end
	end)
end

-- On down and up rather than "click", which RmlUi doesn't send for a press outside every document
listen("mousedown", function(event)
	if event.parameters.button == 0 then
		Mouse.down = not ignored() and hitOf(event.target_element) or nil
	end
end)

listen("mouseup", function(event)
	if event.parameters.button ~= 0 then
		return
	end
	local down = Mouse.down
	Mouse.down = nil
	if down and not ignored() and hitOf(event.target_element) == down then
		-- innermost wins: a row's arrow is not the row
		Mouse.pendingClick = down
		Input.device = "keyboard"
	end
end)

listen("mousescroll", function(event)
	if not ignored() then
		Mouse.pendingWheel = (Mouse.pendingWheel or 0) + event.parameters.wheel_delta
		Input.device = "keyboard"
	end
end)

listen("mousemove", function(event)
	local x, y = event.parameters.mouse_x, event.parameters.mouse_y
	local from = Mouse.from
	-- the first is where it lies, which a new screen or the cursor coming back also reports
	if from and math.abs(x - from[1]) + math.abs(y - from[2]) < MOVED then
		return
	end
	Mouse.from = { x, y }
	if from and not ignored() then
		Mouse.pendingHover = hitOf(event.target_element)
		Input.device = "keyboard"
	end
end)

return Mouse
