-- The in-game debug panel (F1 or `). raid.lua attaches it once the level is set up and calls
-- update() every frame. Changed settings are saved at once to a local file (not in git) and applied
-- on every later launch; "Restore defaults" deletes it. Without that file nothing is altered.
--
--   local debugPanel = Debug.attach(director, { config, level, world, wardens }, rootEntity)
--   dt = debugPanel:update(dt)   -- the dt the game should use, or nil while the panel pauses it
--
-- Test runs (RTX_TEST_SCRIPT) leave the player's settings alone. RTX_DEBUG_SETTINGS names another file.
local Debug = {}
Debug.__index = Debug

local FILE = os.getenv("RTX_DEBUG_SETTINGS")
if not FILE and not os.getenv("RTX_TEST_SCRIPT") then
	FILE = "game/stealth/debug_settings.lua"
end

-- Numbers: id, label, Config section and key, lowest, highest, step
local NUMBERS = {
	{ "walkSpeed", "Walk speed", "player", "walkSpeed", 0.6, 8, 0.2 },
	{ "runSpeed", "Run speed", "player", "runSpeed", 1.2, 16, 0.4 },
	{ "distance", "Cam distance", "camera", "distance", 1.5, 14, 0.5 },
	{ "height", "Cam height", "camera", "targetHeight", 0.6, 5, 0.2 },
	{ "shoulder", "Shoulder offset", "camera", "shoulder", -2.5, 2.5, 0.25 },
	{ "turnSpeed", "Turn speed", "camera", "turnSpeed", 1, 5, 0.2 },
	{ "gameSpeed", "Game speed", "debug", "gameSpeed", 0.25, 3, 0.25 },
	{ "latency", "Beat latency (ms)", "rhythm", "latency", -200, 200, 10, "%d" },
}
local TOGGLES = {
	{ "unseen", "Wardens cannot detect you", false, "Unseen" },
	{ "godMode", "HP and AP stay full", false, "God mode" },
	{ "effects", "Particles and screen effects", true, "Effects" },
	{ "shake", "Camera shake", true, "Shake" },
	{ "breathe", "Combat camera breathing", true, "Breathing" },
	{ "stylise", "Collage look (post process)", true, "Collage" },
	{ "environment", "Environment lighting", true, "Env light" },
	{ "spots", "Show combat spots", false, "Spots" },
	{ "ik", "Foot IK, look-at, reach and lean", true, "Body IK" },
}
local ACTIONS = {
	{ "resume", "Resume" },
	{ "reset", "Reset level" },
	{ "newGame", "Restart game" },
	{ "chapter1", "Ch 1" },
	{ "chapter2", "Ch 2" },
	{ "chapter3", "Ch 3" },
	{ "chapter4", "Ch 4" },
	{ "warden", "Fight warden" },
	{ "ambush", "Ambush warden" },
	{ "boss", "Fight boss" },
	{ "win", "Win this fight" },
	{ "lose", "Lose this fight" },
	{ "refill", "Refill HP/AP" },
	{ "defaults", "Restore defaults" },
}
local MARKERS = 18
local LOOKS = dofile("game/stealth/scripts/collage.lua")
-- Collage sliders: the amount, then the look's three values: lowest, highest, step
local SLIDERS = { [0] = { 0, 1, 0.05 }, { 0, 2, 0.1 }, { 0, 2, 0.1 }, { 0, 2, 0.1 } }
-- design pixels at 1080 lines; everything in debug.rml is in em of it
local FONT = 18

local function clamp(x, low, high)
	return math.max(low, math.min(high, x))
end

local function round(x)
	return math.floor(x * 10000 + 0.5) / 10000
end

-- Saved settings ------------------------------------------------------------

local function readSaved()
	local saved = {}
	local file = FILE and io.open(FILE, "r")
	if not file then
		return saved
	end
	local text = file:read("*a")
	file:close()
	-- only "name = number or boolean" lines, so nothing in the file is ever run
	for name, value in text:gmatch("(%a+)%s*=%s*([%w%.%-]+)") do
		if value == "true" or value == "false" then
			saved[name] = value == "true"
		else
			saved[name] = tonumber(value)
		end
	end
	return saved
end

function Debug:save()
	if not FILE then
		return
	end
	local names = {}
	for name in pairs(self.saved) do
		names[#names + 1] = name
	end
	table.sort(names)
	if #names == 0 then
		os.remove(FILE)
		return
	end
	local file, problem = io.open(FILE, "w")
	if not file then
		print("Debug: could not save settings: " .. tostring(problem))
		return
	end
	file:write("-- Written by the in-game debug panel (F1). Delete to restore the defaults.\nreturn {\n")
	for _, name in ipairs(names) do
		file:write("\t", name, " = ", tostring(self.saved[name]), ",\n")
	end
	file:write("}\n")
	file:close()
end

-- Setup ---------------------------------------------------------------------

function Debug:section(name)
	if name == "debug" then
		return self.values
	end
	return self.config[name]
end

function Debug:number(spec)
	return self:section(spec[3])[spec[4]]
end

function Debug:toggle(id)
	return self.values[id]
end

-- Puts the saved settings over the defaults
function Debug:apply()
	for _, spec in ipairs(NUMBERS) do
		local value = self.saved[spec[1]]
		if type(value) ~= "number" then
			value = self.defaults[spec[1]]
		end
		self:section(spec[3])[spec[4]] = clamp(value, spec[5], spec[6])
	end
	for _, spec in ipairs(TOGGLES) do
		local value = self.saved[spec[1]]
		if type(value) ~= "boolean" then
			value = spec[3]
		end
		self.values[spec[1]] = value
	end
	local look = self.saved.collage
	self.look = LOOKS[type(look) == "number" and look or 0] and (type(look) == "number" and look or 0) or 0
	self:applyDetection()
	self:applyRender()
end

-- The saved name of a slider's value: the amount is shared, the rest belong to the look
function Debug:sliderName(slot)
	if slot == 0 then
		return "collageAmount"
	end
	return LOOKS[self.look].key .. LOOKS[self.look].values[slot][1]
end

function Debug:slider(slot)
	local value = self.saved[self:sliderName(slot)]
	local range = SLIDERS[slot]
	return type(value) == "number" and clamp(value, range[1], range[2]) or 1
end

function Debug:setSlider(slot, value)
	local range = SLIDERS[slot]
	value = round(clamp(math.floor(value / range[3] + 0.5) * range[3], range[1], range[2]))
	if value ~= self:slider(slot) then
		self:remember(self:sliderName(slot), value, 1)
		self:applyRender()
	end
end

function Debug:setLook(look)
	self.look = look % (LOOKS.count + 1)
	self:remember("collage", self.look, 0)
	self:applyRender()
end

-- The renderer's switches live in scripts/post.lua
function Debug:applyRender()
	PostFx = PostFx or { enabled = true, jolt = 0 }
	PostFx.stylise = self.values.stylise
	PostFx.collage = { look = self.look, amount = self:slider(0), self:slider(1), self:slider(2), self:slider(3) }
	-- read by battle/view.lua
	PostFx.breathe = self.values.breathe
	RTX.SetEnvironmentLighting(self.values.environment)
	local actors = self.director.actors
	if actors then
		actors.PlayerModel.animatedModel:setIKEnabled(self.values.ik)
	end
end

function Debug:applyDetection()
	local warden = self.config.warden
	if self.values.unseen then
		warden.fillRate, warden.hearRate = 0, 0
		if self.director.wardens then
			self.wardens.calm(self.director.wardens)
		end
	else
		warden.fillRate, warden.hearRate = self.defaults.fillRate, self.defaults.hearRate
	end
end

-- Changes made to the running game without touching its code
function Debug:wrap()
	local director, debug = self.director, self

	local fx = director.fx
	for _, name in ipairs({ "play", "screen" }) do
		local original = fx[name]
		fx[name] = function(...)
			if debug.values.effects then
				return original(...)
			end
		end
	end
end

local function row(id, label, control)
	return string.format('<div class="row" id="r_%s"><span class="label">%s</span>%s</div>', id, label, control)
end

local function stepper(id)
	return string.format('<button id="minus_%s">-</button><span class="value" id="v_%s"></span><button id="plus_%s">+</button>',
		id, id, id)
end

function Debug:build()
	local collage = { '<div class="head">COLLAGE</div>',
		'<div class="row" id="r_look"><button id="minus_look">&lt;</button><span class="pick" id="v_look"></span>'
			.. '<button id="plus_look">&gt;</button></div>' }
	for slot = 0, 3 do
		local range = SLIDERS[slot]
		collage[#collage + 1] = string.format('<div class="row" id="r_slide%d"><span class="label" id="l%d">Amount</span>'
			.. '<input type="range" id="s%d" min="%g" max="%g" step="%g" value="%g"/><span class="value" id="v_slide%d"></span></div>',
			slot, slot, slot, range[1], range[2], range[3], self:slider(slot), slot)
	end
	self:element("collage").inner_rml = table.concat(collage)

	local settings = { '<div class="head">SETTINGS</div>' }
	for _, spec in ipairs(NUMBERS) do
		settings[#settings + 1] = row(spec[1], spec[2], stepper(spec[1]))
	end
	for _, spec in ipairs(TOGGLES) do
		settings[#settings + 1] = string.format('<div class="toggle" id="r_%s"><span id="v_%s"></span> %s</div>',
			spec[1], spec[1], spec[4] or spec[2])
	end
	self:element("settings").inner_rml = table.concat(settings)

	local actions = { '<div class="head">ACTIONS</div>' }
	for _, spec in ipairs(ACTIONS) do
		actions[#actions + 1] = string.format('<div class="action %s" id="r_%s">%s</div>',
			spec[1]:match("^chapter") and "chapter" or "", spec[1], spec[2])
	end
	self:element("actions").inner_rml = table.concat(actions)

	local marks = {}
	for i = 1, MARKERS do
		marks[i] = string.format('<div class="mark" id="m%d"></div>', i)
	end
	self:element("marks").inner_rml = table.concat(marks)

	-- The cursor: every row in reading order
	self.items = {}
	local function listen(id, fn, event)
		self:element(id):AddEventListener(event or "click", function()
			local ok, problem = pcall(fn)
			if not ok then
				print("Debug: " .. tostring(problem))
			end
		end)
	end
	local function add(kind, id, spec)
		local index = #self.items + 1
		self.items[index] = { kind = kind, id = id, spec = spec }
		self:element("r_" .. id):AddEventListener("mouseover", function()
			self.selected = index
		end)
	end
	add("look", "look")
	listen("minus_look", function() self:setLook(self.look - 1) end)
	listen("plus_look", function() self:setLook(self.look + 1) end)
	for slot = 0, 3 do
		add("slider", "slide" .. slot, slot)
		listen("s" .. slot, function()
			local value = tonumber(self:element("s" .. slot):GetAttribute("value"))
			if self.open and value then
				self:setSlider(slot, value)
			end
		end, "change")
	end
	for _, spec in ipairs(NUMBERS) do
		add("number", spec[1], spec)
		listen("minus_" .. spec[1], function() self:change(spec, -1) end)
		listen("plus_" .. spec[1], function() self:change(spec, 1) end)
	end
	for _, spec in ipairs(TOGGLES) do
		add("toggle", spec[1], spec)
		listen("r_" .. spec[1], function() self:flip(spec) end)
	end
	for _, spec in ipairs(ACTIONS) do
		add("action", spec[1], spec)
		listen("r_" .. spec[1], function() self:act(spec[1]) end)
	end
end

function Debug:element(id)
	local element = self.elements[id]
	if not element then
		element = assert(self.document:GetElementById(id), "no element " .. id)
		self.elements[id] = element
	end
	return element
end

function Debug:text(id, value)
	if self.cache[id] ~= value then
		self.cache[id] = value
		self:element(id).inner_rml = value
	end
end

function Debug:style(id, property, value)
	local key = id .. "." .. property
	if self.cache[key] ~= value then
		self.cache[key] = value
		self:element(id).style[property] = value
	end
end

function Debug:class(id, name, on)
	local key = id .. ":" .. name
	if self.cache[key] ~= on then
		self.cache[key] = on
		self:element(id):SetClass(name, on)
	end
end

local function create(director, parts, root)
	local document
	for _, child in pairs(root:getScene().children) do
		if child.name == "DebugUI" then
			document = rmlui.contexts["default"].documents[child.entity.ui:getDocumentID()]
		end
	end
	assert(document, "this level has no DebugUI entity (run tools/build_level.py)")

	local config = parts.config
	config.camera.shoulder = config.camera.shoulder or 0
	-- Remembered on the table itself, which may outlive this level
	if not config.debugDefaults then
		local defaults = {
			gameSpeed = 1, fillRate = config.warden.fillRate, hearRate = config.warden.hearRate,
		}
		for _, spec in ipairs(NUMBERS) do
			if spec[3] ~= "debug" then
				defaults[spec[1]] = config[spec[3]][spec[4]]
			end
		end
		config.debugDefaults = defaults
	end

	local self = setmetatable({
		director = director, config = config, level = parts.level, world = parts.world, wardens = parts.wardens,
		document = document, elements = {}, cache = {}, values = { gameSpeed = 1 },
		defaults = config.debugDefaults, saved = readSaved(), open = false, selected = 1,
	}, Debug)
	self:apply()
	self:wrap()
	self:build()

	-- Keys the level's input scheme doesn't have: F1 and ` (gainput codes), left and right arrows
	for name, button in pairs({ RaidDebug = 1, RaidDebugAlt = 96, RaidDbgLeft = 97, RaidDbgRight = 98 }) do
		RTX.Input.MapBool(name, 1, button)
		director.keys[name] = { down = RTX.Input.IsPressed(name), pressed = false }
	end
	return self
end

-- A broken panel must not stop the game
function Debug.attach(director, parts, root)
	local ok, result = pcall(create, director, parts, root)
	if ok then
		return result
	end
	print("Debug: panel unavailable: " .. tostring(result))
end

-- Changing settings ---------------------------------------------------------

function Debug:remember(id, value, default)
	if value == default then
		self.saved[id] = nil
	else
		self.saved[id] = value
	end
	self:save()
end

function Debug:change(spec, direction)
	local id = spec[1]
	local value = round(clamp(self:number(spec) + spec[7] * direction, spec[5], spec[6]))
	-- stepping past the default lands on it, so it can always be got back
	local default = self.defaults[id]
	if math.abs(value - default) < spec[7] * 0.5 then
		value = default
	end
	self:section(spec[3])[spec[4]] = value
	self:remember(id, value, default)
end

function Debug:flip(spec)
	local id = spec[1]
	self.values[id] = not self.values[id]
	if id == "unseen" then
		self:applyDetection()
	end
	self:applyRender()
	self:remember(id, self.values[id], spec[3])
end

function Debug:restoreDefaults()
	self.saved = {}
	self:apply()
	self:save()
	self:say("Defaults restored")
end

-- Actions -------------------------------------------------------------------

function Debug:say(message)
	self.message = message
end

function Debug:battle()
	local view = self.director.battleView
	local battle = view and view.battle
	if battle and battle.phase ~= "won" and battle.phase ~= "lost" then
		return battle
	end
end

function Debug:nearestWarden()
	local player, best, bestDistance = self.director.player
	for _, warden in ipairs(self.director.wardens) do
		local distance = (warden.x - player.x) ^ 2 + (warden.z - player.z) ^ 2
		if not warden.asleep and (not bestDistance or distance < bestDistance) then
			best, bestDistance = warden, distance
		end
	end
	return best
end

-- Stands the player next to the foe first, so the arena is found where it would be in play
function Debug:fight(kind)
	local director = self.director
	if director.state ~= "play" and director.state ~= "intro" then
		return self:say("A fight can only start while exploring")
	end
	local warden, player = nil, director.player
	if kind == "boss" then
		local spot = self.level.cutscene.player
		player.x, player.z = spot[1], spot[2]
	else
		warden = self:nearestWarden()
		if not warden then
			return self:say("Every warden is asleep")
		end
		local fx, fz = self.world.forward(warden.yaw)
		player.x, player.z = self.world.collide(warden.x - fx * 1.6, warden.z - fz * 1.6, self.config.player.radius)
		player.yaw = warden.yaw
	end
	director:placePlayer()
	self:leaveIntro()
	self:close()
	director:startBattle(warden, kind == "ambush" and "ambush" or (warden and "spotted" or "normal"))
end

function Debug:leaveIntro()
	if self.director.state == "intro" then
		-- what pressing Enter on the opening card does
		local card = self.director.card
		if card then
			card:resume()
			card:update(0)
		end
		self.director.hud:show("card", false)
		self.director.state = "play"
	end
end

function Debug:act(id)
	self.message = nil
	local director, level = self.director, self.level
	local chapter = tonumber(id:match("^chapter(%d)"))
	if id == "resume" then
		self:close()
	elseif id == "reset" then
		self:close()
		director:restart()
	elseif id == "newGame" then
		RaidProgress = { level = 1, xp = 0 }
		dofile("game/stealth/scripts/save.lua").detach()
		self:close()
		director:load(level.firstScene)
	elseif chapter then
		if not level.chapters[chapter] then
			return self:say("No such chapter")
		end
		self:close()
		dofile("game/stealth/scripts/save.lua").detach()
		director:load(level.chapters[chapter])
	elseif id == "warden" or id == "ambush" or id == "boss" then
		self:fight(id)
	elseif id == "defaults" then
		self:restoreDefaults()
	else
		local battle = self:battle()
		if not battle then
			return self:say("No fight in progress")
		end
		if id == "win" then
			for i, enemy in ipairs(battle.enemies) do
				enemy.hp, enemy.broken, enemy.stunned = 0, false, false
				battle:emit("defeat", { target = i })
			end
			battle:win()
			self:close()
		elseif id == "lose" then
			battle.player.hp = 0
			battle.phase = "lost"
			battle.queue = {}
			battle:emit("lost", { camera = "wide" })
			self:close()
		elseif id == "refill" then
			self:refill(battle)
			self:say("HP and AP refilled")
		end
	end
end

function Debug:refill(battle)
	battle.player.hp, battle.player.ap = battle.player.maxHp, battle.player.maxAp
end

-- Panel ---------------------------------------------------------------------

function Debug:show()
	self.open, self.message = true, nil
	RTX.SetMouseShown(true)
	self:style("panel", "display", "block")
	self.document:Show()
	self.document:PullToFront()
end

function Debug:close()
	if not self.open then
		return
	end
	self.open = false
	RTX.SetMouseShown(false)
	self:style("panel", "display", "none")
end

function Debug:keyboard()
	local director, items = self.director, self.items
	local function pressed(...)
		for _, name in ipairs({ ... }) do
			if director:pressed(name) then
				return true
			end
		end
	end
	if pressed("RaidEscape") then
		-- not for the pause menu as well
		director.keys.RaidEscape.pressed = false
		return self:close()
	end
	local move = (pressed("RaidBack", "RaidDown") and 1 or 0) - (pressed("RaidForward", "RaidUp") and 1 or 0)
	local side = (pressed("RaidRight", "RaidDbgRight") and 1 or 0) - (pressed("RaidLeft", "RaidDbgLeft") and 1 or 0)
	self.selected = (self.selected - 1 + move) % #items + 1
	local item = items[self.selected]
	if side ~= 0 then
		if item.kind == "look" then
			self:setLook(self.look + side)
		elseif item.kind == "slider" then
			self:setSlider(item.spec, self:slider(item.spec) + SLIDERS[item.spec][3] * side)
		elseif item.kind == "number" then
			self:change(item.spec, side)
		elseif item.kind == "toggle" then
			self:flip(item.spec)
		else
			self.selected = (self.selected - 1 + side) % #items + 1
		end
	elseif pressed("RaidConfirm", "RaidSpace") then
		if item.kind == "toggle" then
			self:flip(item.spec)
		elseif item.kind == "action" then
			self:act(item.id)
		end
	end
end

function Debug:refresh()
	local size = rmlui.contexts["default"].dimensions
	-- A share of the height, so it looks the same with any Windows scaling; never so small as to be unreadable
	self:style("panel", "font-size", math.floor(FONT * math.max(size.y / 1080, 0.7) + 0.5) .. "px")
	local look = LOOKS[self.look]
	self:text("v_look", look.name)
	self:class("v_look", "changed", self.look ~= 0)
	for slot = 0, 3 do
		local value = self:slider(slot)
		if slot > 0 then
			self:text("l" .. slot, look.values[slot][2])
		end
		self:text("v_slide" .. slot, string.format("%.2f", value))
		self:class("v_slide" .. slot, "changed", value ~= 1)
		if self.cache["s" .. slot] ~= value then
			self.cache["s" .. slot] = value
			self:element("s" .. slot):SetAttribute("value", tostring(value))
		end
	end
	for i, item in ipairs(self.items) do
		self:class("r_" .. item.id, "selected", i == self.selected)
		if item.kind == "number" then
			local value = self:number(item.spec)
			self:text("v_" .. item.id, string.format(item.spec[8] or "%.2f", value))
			self:class("v_" .. item.id, "changed", value ~= self.defaults[item.id])
		elseif item.kind == "toggle" then
			local value = self.values[item.id]
			self:text("v_" .. item.id, value and "[x]" or "[ ]")
			self:class("r_" .. item.id, "on", value)
			self:class("r_" .. item.id, "changed", value ~= item.spec[3])
		end
	end
	local director = self.director
	local status = string.format("%s - %s - position %.1f, %.1f", self.level.title, director.state,
		director.player.x, director.player.z)
	local battle = self:battle()
	if battle then
		status = string.format("%s - HP %d/%d AP %d/%d - enemy HP %d", status, battle.player.hp, battle.player.maxHp,
			battle.player.ap, battle.player.maxAp, battle.enemies[1].hp)
	end
	self:text("status", self.message or status)
end

-- Labels in the world over each warden, the place to strike them from and the boss
function Debug:markers()
	local used = 0
	local director = self.director
	local function mark(x, y, z, label, kind)
		local u, v = RTX.VFX.Project(x, y, z)
		if used < MARKERS and u and u >= 0 and u <= 1 and v >= 0 and v <= 1 then
			used = used + 1
			local id = "m" .. used
			self:text(id, label)
			self:class(id, "boss", kind == "boss")
			self:style(id, "left", string.format("%.2f%%", u * 100))
			self:style(id, "top", string.format("%.2f%%", v * 100))
			self:style(id, "display", "block")
		end
	end
	if self.values.spots and RTX.VFX and director.state == "play" then
		local player = director.player
		for i, warden in ipairs(director.wardens) do
			if not warden.asleep then
				local distance = math.sqrt((warden.x - player.x) ^ 2 + (warden.z - player.z) ^ 2)
				mark(warden.x, 2.2, warden.z, string.format("WARDEN %d - %.0f m", i, distance))
				local fx, fz = self.world.forward(warden.yaw)
				mark(warden.x - fx * 1.2, 0.1, warden.z - fz * 1.2, "strike", "spot")
			end
		end
		local goal = self.level.goal
		mark(goal[1], 1.2, goal[2], string.format("BOSS - %.0f m",
			math.sqrt((goal[1] - player.x) ^ 2 + (goal[2] - player.z) ^ 2)), "boss")
	end
	for i = used + 1, MARKERS do
		self:style("m" .. i, "display", "none")
	end
end

function Debug:frame(dt)
	local director = self.director
	if director:pressed("RaidDebug") or director:pressed("RaidDebugAlt") then
		if self.open then
			self:close()
		else
			self:show()
		end
	elseif self.open then
		self:keyboard()
	end

	local battle = self:battle()
	if battle and self.values.godMode then
		self:refill(battle)
	end
	-- a new fight's camera: take the shake out just before it is applied
	local view = director.battleView
	if view and not view.debugWrapped then
		view.debugWrapped = true
		local camera = view.updateCamera
		view.updateCamera = function(v, ...)
			if not self.values.shake then
				v.trauma, v.roll = 0, 0
			end
			return camera(v, ...)
		end
	end
	if self.values.unseen and director.state == "play" then
		self.wardens.calm(director.wardens)
	end
	self:markers()

	if self.open then
		-- the camera settings show while the game is paused
		if director.state == "play" then
			director:followCamera()
		end
		self:refresh()
		return nil
	end
	return dt * self.values.gameSpeed
end

function Debug:update(dt)
	-- an action may have just left the level
	local ok, result = pcall(self.frame, self, dt)
	if not ok then
		if not self.failed then
			self.failed = true
			print("Debug: " .. tostring(result))
		end
		return dt
	end
	if self.director.state == "leaving" then
		return nil
	end
	return result
end

return Debug
