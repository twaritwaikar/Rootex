-- The opening cinematic: verses over moving paper collages, then into the game. Sits on the root of
-- scenes/opening.scene.json; the timing, the motion and the words are in sequences/opening.seq.json.
--
-- Clip types (times and markers can be changed in the sequencer editor):
--   opening_scene  { id }                  shows one tableau of ui/opening.rml, hides the others
--   opening_tween  { id, from, to }        moves a piece: x, y (offset), r (degrees added),
--                                          s (scale) and o (opacity, both multipliers). id "cam"
--                                          pans (x, y) and zooms (s) with parallax
--   opening_verse  { line, text }          the words on strip 1 or 2
--   opening_shake  { amount }              pixels, dies away over the clip
--   opening_fade   { from, to }            the black over everything
--   opening_sfx    { name }, opening_music { name }   see battle/sfx.lua
--   opening_end    {}                      leaves for the game
--
-- Esc or Enter, held or pressed twice, skips. Test runs (RTX_TEST_SCRIPT) skip it outright unless
-- RTX_CINEMATIC=1; RTX_CINEMATIC=0 turns it off; RTX_SEQUENCE naming another sequence skips it too.

-- Where the cinematic leads: the start menu. Test runs and sequence previews go straight to the level,
-- unless RTX_MENU=1 asks for the menu.
local direct = os.getenv("RTX_MENU") ~= "1" and (os.getenv("RTX_TEST_SCRIPT") or os.getenv("RTX_SEQUENCE"))
local NEXT_SCENE = direct and "game/stealth/scenes/raid.scene.json" or "game/stealth/scenes/menu.scene.json"
local SEQUENCE = "game/stealth/sequences/opening.seq.json"
local HOLD_SECONDS, AGAIN_SECONDS = 0.8, 2.0
local W, H = 1600, 900

local Sfx = dofile("game/stealth/battle/sfx.lua")
local Input = dofile("game/stealth/scripts/input.lua")

local Opening = class("Opening")

local function wanted()
	local setting = os.getenv("RTX_CINEMATIC")
	local preview = os.getenv("RTX_SEQUENCE")
	if setting == "0" or (preview and not preview:find("opening%.seq%.json$")) then
		return false
	end
	return setting == "1" or preview ~= nil or not os.getenv("RTX_TEST_SCRIPT")
end

function Opening:initialize(entity)
	self.exports = {}
end

-- The one way out
function Opening:leave()
	if self.left then
		return
	end
	self.left = true
	if self.sfx then
		for _, track in pairs(self.sfx.tracks) do
			track.component:stop()
		end
	end
	RTX.LoadScene(NEXT_SCENE, {})
end

function Opening:element(id)
	local element = self.elements[id]
	if element == nil then
		element = self.document:GetElementById(id) or false
		self.elements[id] = element
	end
	return element
end

function Opening:style(id, property, value)
	local key = id .. "." .. property
	local element = self:element(id)
	if element and self.cache[key] ~= value then
		self.cache[key] = value
		element.style[property] = value
	end
end

-- A piece's pose: where ui/opening.rml puts it, plus what the tweens have added
function Opening:piece(id)
	local piece = self.pieces[id]
	if not piece then
		piece = { x = 0, y = 0, r = 0, s = 1, o = 1 }
		local element = id ~= "cam" and self:element(id)
		if element then
			local n = {}
			for value in tostring(element:GetAttribute("pose")):gmatch("%S+") do
				n[#n + 1] = tonumber(value)
			end
			piece.base = {
				x = n[1], y = n[2], w = n[3], h = n[4], r = n[5], o = n[6], depth = n[7],
				sway = n[8], period = n[9], turn = n[10], phase = (n[1] * 0.013 + n[2] * 0.029) % 6.28,
			}
		end
		self.pieces[id] = piece
		if element then
			table.insert(self.order, id)
		end
	end
	return piece
end

function Opening:register()
	local this = self
	local function tween(clip, t)
		local piece, data = this:piece(clip.params.id), clip.data
		for key, to in pairs(clip.params.to) do
			piece[key] = data[key] + (to - data[key]) * t
		end
	end
	local handlers = {
		opening_scene = { start = function(_, clip) this:showScene(clip.params.id) end },
		opening_tween = {
			start = function(_, clip)
				local piece, from = this:piece(clip.params.id), clip.params.from or {}
				for key in pairs(clip.params.to) do
					clip.data[key] = from[key] or piece[key]
				end
			end,
			update = function(_, clip, t) tween(clip, t) end,
			finish = function(_, clip) tween(clip, 1) end,
		},
		opening_verse = {
			start = function(_, clip)
				local element = this:element("line" .. clip.params.line .. "text")
				if element then
					element.inner_rml = clip.params.text
				end
			end,
		},
		opening_shake = {
			update = function(_, clip, _, raw) this.shake = clip.params.amount * (1 - raw) end,
			finish = function() this.shake = 0 end,
		},
		opening_fade = {
			update = function(_, clip, t)
				this.fade = clip.params.from + (clip.params.to - clip.params.from) * t
			end,
		},
		opening_sfx = { start = function(_, clip) this.sfx:play(clip.params.name) end },
		opening_music = { start = function(_, clip) this.sfx:music(clip.params.name) end },
		opening_end = { start = function() this.finished = true end },
	}
	for name, handler in pairs(handlers) do
		RTX.Sequencer.Register(name, handler)
	end
end

function Opening:showScene(id)
	if self.scene then
		self:style(self.scene, "display", "none")
	end
	self.scene = id
	self:style(id, "display", "block")
end

function Opening:setup(entity)
	for _, child in pairs(entity:getScene().children) do
		if child.name == "OpeningUI" then
			self.document = rmlui.contexts["default"].documents[child.entity.ui:getDocumentID()]
		end
	end
	self.elements, self.cache, self.pieces, self.order = {}, {}, {}, {}
	self.sfx = Sfx.create(entity)
	self.time, self.shake, self.fade, self.armed, self.held = 0, 0, 1, 0, 0
	self.keys = {}
	for _, name in ipairs({ "CineEscape", "CineConfirm" }) do
		-- Keys already held don't count as presses
		self.keys[name] = RTX.Input.IsPressed(name)
	end
	-- Test scripts skip with injected.CineEscape / CineConfirm = true
	RaidOpening = self
	self.injected = {}
	Input:update()

	-- Every piece is found now, so that the hidden ones are placed before they are shown
	for _, id in ipairs({ "s1", "s2", "s3", "s4", "s5", "s6", "s7", "s8", "title" }) do
		local scene = self:element(id)
		if scene then
			local child = scene.first_child
			while child do
				self:piece(child.id)
				child = child.next_sibling
			end
		end
	end
	for _, id in ipairs({ "titlecard", "line1", "line2", "wipe" }) do
		self:piece(id)
	end

	self:register()
	self.sequence = RTX.Sequencer.Play(SEQUENCE, {})
	if self.sequence:isDone() then
		print("ERROR: no opening sequence in " .. SEQUENCE)
		self:leave()
		return
	end
	self.sequence:update(0)
end

-- Held, or pressed twice
function Opening:skipInput(dt)
	local down, pressed = false, false
	for name, was in pairs(self.keys) do
		local now = RTX.Input.IsPressed(name)
		pressed = pressed or (now and not was) or self.injected[name] or false
		down = down or (now and was)
		self.keys[name] = now
	end
	self.injected = {}
	-- the pad's A or Start, the same way
	Input:update()
	pressed = pressed or Input:pressed("RaidConfirm") or Input:pressed("PadPause")
	down = down or Input:down("RaidConfirm") or Input:down("PadPause")
	self.armed = math.max(0, self.armed - dt)
	if pressed then
		if self.armed > 0 then
			return true
		end
		self.armed = AGAIN_SECONDS
	end
	self.held = down and self.held + dt or 0
	self:style("holdfill", "width", math.floor(math.min(self.held / HOLD_SECONDS, 1) * 190) .. "px")
	self:style("holdtrack", "display", (self.armed > 0 or self.held > 0) and "block" or "none")
	local text = self.armed > 0 and "Press again to skip"
		or Input:say("Hold Esc or Enter to skip", "Hold {a} to skip", 22)
	if self.cache.hint ~= text then
		self.cache.hint = text
		self:element("hinttext").inner_rml = text
	end
	return self.held >= HOLD_SECONDS
end

-- Fits the 1600 x 900 stage into the window, with black round it
function Opening:fit()
	local body = self:element("black")
	local width, height = body.offset_width, body.offset_height
	if width <= 0 or height <= 0 then
		return 1
	end
	local k = math.min(width / W, height / H)
	self:style("stage", "transform",
		string.format("translateX(%.1fpx) translateY(%.1fpx) scale(%.4f)", (width - W) / 2, (height - H) / 2, k))
	local side, top = math.ceil((width - W * k) / 2), math.ceil((height - H * k) / 2)
	local function bar(id, x, y, w, h)
		self:style(id, "left", x .. "px")
		self:style(id, "top", y .. "px")
		self:style(id, "width", math.max(w, 0) .. "px")
		self:style(id, "height", math.max(h, 0) .. "px")
	end
	bar("bar_left", 0, 0, side, height)
	bar("bar_right", width - side, 0, side, height)
	bar("bar_top", 0, 0, width, top)
	bar("bar_bottom", 0, height - top, width, top)

	-- The grain jumps a dozen times a second, like film
	local frame = math.floor(self.time * 12)
	self:style("grain", "width", math.floor(width + 60) .. "px")
	self:style("grain", "height", math.floor(height + 60) .. "px")
	self:style("grain", "left", -((frame * 37) % 59) .. "px")
	self:style("grain", "top", -((frame * 23) % 53) .. "px")
end

function Opening:draw()
	local camera = self:piece("cam")
	local jitterX = self.shake * math.sin(self.time * 83)
	local jitterY = self.shake * math.sin(self.time * 71 + 2)
	for _, id in ipairs(self.order) do
		local piece = self.pieces[id]
		local base = piece.base
		local wave = self.time * 6.2832 / math.max(base.period, 0.1) + base.phase
		local x = base.x + piece.x + base.sway * math.sin(wave)
		local y = base.y + piece.y + base.sway * 0.5 * math.cos(wave * 0.8)
		local zoom = 1 + (camera.s - 1) * base.depth
		-- The verses and the wipe stay put while the picture behind them shakes and zooms
		if id ~= "wipe" then
			x = W / 2 + (x - camera.x * base.depth - W / 2) * zoom + jitterX * base.depth
			y = H / 2 + (y - camera.y * base.depth - H / 2) * zoom + jitterY * base.depth
		end
		self:style(id, "transform", string.format("translateX(%.1fpx) translateY(%.1fpx) rotate(%.2fdeg) scale(%.4f)",
			x - base.w / 2, y - base.h / 2, base.r + piece.r + base.turn * math.sin(wave * 0.9 + 1), piece.s * zoom))
		local opacity = math.max(0, math.min(1, base.o * piece.o))
		self:style(id, "opacity", string.format("%.2f", opacity))
		-- A text's shadow ignores opacity, so the title is taken out altogether
		if id == "titlecard" then
			self:style(id, "display", opacity > 0.01 and "block" or "none")
		end
	end
	self:style("fade", "opacity", string.format("%.2f", self.fade))
end

function Opening:update(entity, delta)
	if self.left then
		return
	end
	if not self.sequence then
		if not wanted() then
			self:leave()
			return
		end
		self:setup(entity)
		return
	end
	local dt = math.min(delta / 1000, 0.05)
	self.time = self.time + dt
	if self:skipInput(dt) then
		self:leave()
		return
	end
	self.sequence:update(dt)
	self.sfx:update(dt)
	self:fit()
	self:draw()
	if self.finished then
		self:leave()
	end
end

function Opening:destroy(entity)
	RaidOpening = nil
end

return Opening
