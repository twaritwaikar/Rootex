-- Battle HUD: slanted shards, huge type and constant motion, drawn in ui/battle.rml.
--
--   local Ui = dofile("game/stealth/battle/ui.lua").create(rootEntity)
--   Ui:show(bool)                     also gives the exploration HUD the class "battle" (hint moves up)
--   Ui:setCombatants(list)            {id, name, hp, maxHp, ap, maxAp, brk, maxBrk, isPlayer}
--   Ui:menu(items, selected)          items {label, cost, enabled, desc}; Ui:menu(nil) closes
--   Ui:timing(kind, progress, windowStart, windowEnd, lane)   "attack"|"dodge"|"parry"; Ui:timing(nil)
--   Ui:handfx(kind, x, y, strength, time, flash, stung, strike)   the effects over the first-person
--                                     hand at screen fractions x, y (battle/hand.lua); Ui:handfx(nil)
--   Ui:damage(amount, x, y, kind)     x, y as screen fractions.
--                                     kind "weak"|"perfect"|"crit"|"heal"|"hurt"|"break"|nil
--   Ui:splash(text, kind)             kind "ambush"|"spotted"|"break"|"parry"|"perfect"|"onemore"|...
--   Ui:turn(name)   Ui:result("victory"|"defeat", subtitle)   Ui:update(dt)   -- dt in seconds
--   Ui:typing()   Ui:finishTyping()    dialogue and card text rolls out by itself (ui/typewriter.lua);
--                                     confirm should finish it first and advance only afterwards
--
-- Pass Ui:update the real frame time, so the UI keeps moving through hit-stop and slow motion.
-- The key caps of the timing prompt are Ui.keys.
local Ui = {}
Ui.__index = Ui

local function lerp(a, b, t)
	return a + (b - a) * t
end

local Typewriter = dofile("game/stealth/ui/typewriter.lua")
local Lane = dofile("game/stealth/battle/lane.lua")

local DESIGN_W, DESIGN_H = 1600, 900
-- All colours live in ui/palette.lua
local P = dofile("game/stealth/ui/palette.lua")

local function clamp(x, a, b)
	return math.max(a, math.min(b, x))
end

local function easeOut(t)
	t = 1 - clamp(t, 0, 1)
	return 1 - t * t * t
end

local function backOut(t)
	t = clamp(t, 0, 1) - 1
	return 1 + 2.7 * t * t * t + 1.7 * t * t
end

local function int(x)
	return math.floor(x + 0.5)
end

local function escape(s)
	return (tostring(s):gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;"))
end

local function noise(seed)
	local v = math.sin(seed * 127.1) * 43758.5453
	return (v - math.floor(v)) * 2 - 1
end

-- The UI entity which ui_entities.py adds to every level; loads the document itself without one
local function findDocument(rootEntity)
	local context = rmlui.contexts["default"]
	if rootEntity then
		local ok, document = pcall(function()
			for _, child in pairs(rootEntity.scene.children) do
				if child.name == "BattleUI" then
					return context.documents[child.entity.ui:getDocumentID()]
				end
			end
		end)
		if ok and document then
			return document
		end
	end
	local document = context.documents["battle-ui"] or context:LoadDocument("game/stealth/ui/battle.rml")
	document:Show()
	return document
end

function Ui.create(rootEntity)
	local self = setmetatable({
		document = findDocument(rootEntity),
		keys = { attack = "SPACE", dodge = "Q", parry = "E" },
		cache = {},
		elements = {},
		visible = false,
		time = 0,
		width = 0,
		height = 0,
		scale = 1,
		combatants = {},
		cards = {},
		numbers = {},
		nextNumber = 1,
		hurt = 0,
		flash = 0,
		chapter = P.chapters.raid,
	}, Ui)
	-- the voice has sound sources of its own
	local ok, sfx = pcall(function()
		return dofile("game/stealth/battle/sfx.lua").create(rootEntity)
	end)
	-- the menu comes out of the player's character
	for _, child in pairs(rootEntity:getScene().children) do
		if child.name == "Player" then
			self.heroTransform = child.entity.transform
		end
	end
	self.typewriter = Typewriter.create(function()
		if ok then
			sfx:play("dialogue_tick", { volume = 0.8 + 0.4 * math.random() })
		end
	end)
	-- each level has its own base tint and background pattern
	local ok, level = pcall(function() return rootEntity:getName() end)
	if ok and P.chapters[level] then
		self.chapter = P.chapters[level]
		self.document:SetClass(level, true)
		local hud = rmlui.contexts["default"].documents["raid-hud"]
		if hud then
			hud:SetClass(level, true)
		end
	end
	return self
end

function Ui:element(id)
	local e = self.elements[id]
	if not e then
		e = assert(self.document:GetElementById(id), "no element " .. id)
		self.elements[id] = e
	end
	return e
end

function Ui:style(id, property, value)
	local key = id .. "." .. property
	if self.cache[key] ~= value then
		self.cache[key] = value
		self:element(id).style[property] = value
	end
end

function Ui:text(id, value)
	if self.cache[id] ~= value then
		self.cache[id] = value
		self:element(id).inner_rml = escape(value)
	end
end

function Ui:display(id, visible)
	self:style(id, "display", visible and "block" or "none")
end

function Ui:width_(id, pixels)
	self:style(id, "width", int(math.max(0, pixels)) .. "px")
end

-- Places a group whose design-space box has its anchor point (ax, ay in 0..1) at screen fraction
-- (sx, sy), then applies a design-space offset, rotation and pop scale about that anchor
function Ui:place(id, sx, sy, w, h, ax, ay, dx, dy, rotate, pop)
	local s = self.scale
	pop = pop or 1
	local k = s * pop
	local x = sx * self.width + (dx or 0) * s - w * ax * k
	local y = sy * self.height + (dy or 0) * s - h * ay * k
	self:style(id, "transform", string.format("translateX(%.1fpx) translateY(%.1fpx) scale(%.4f) rotate(%.2fdeg)",
		x, y, k, rotate or 0))
end

function Ui:layout()
	local size = rmlui.contexts["default"].dimensions
	if size.x == self.width and size.y == self.height then
		return
	end
	self.width, self.height = size.x, size.y
	-- Small windows get a slightly larger UI than a strict fit, so it stays readable
	self.scale = clamp(math.min(size.x / DESIGN_W, size.y / DESIGN_H) * 1.06, 0.45, 1.6)
	for _, id in ipairs({ "vig", "hurtvig", "dim", "flash" }) do
		self:style(id, "width", size.x .. "px")
		self:style(id, "height", size.y .. "px")
	end
end

-- The first time RmlUi draws text at a new size or outline it rasterises the whole face, and a
-- fight asks for two dozen at once: most of the stall at the start of the first battle. So every
-- piece of the battle HUD is drawn once, all but transparent, while the opening card is up.
function Ui:prewarm()
	self:show(true)
	self.document.style.opacity = "0.01"
	self:setCombatants({ { id = "player", name = "You", hp = 1, maxHp = 1, ap = 1, maxAp = 1, isPlayer = true },
		{ id = 1, name = "Foe", hp = 1, maxHp = 1, brk = 1, maxBrk = 1, isPlayer = false } })
	self:menu({ { label = "Strike", cost = 1, enabled = true, desc = "Steel" } }, 1)
	self:timing("attack", 0.5, 0.4, 0.6)
	self:damage(1, 0.5, 0.5, "weak")
	self:turn("Your turn")
	self:splash("Ambush", "ambush")
	-- the hand's effects are loaded now rather than in the middle of a parry
	self:handfx("counter", 0.5, 0.5, 1, 0, 1, 0, 0)
	for i = 1, 8 do
		self:display("fxthorn" .. i, true)
		self:display("fxfang" .. i, true)
	end
	self:result("victory")
	-- result() closes the menu and banners; they are wanted on screen too
	self:menu({ { label = "Strike", cost = 1, enabled = true, desc = "Steel" } }, 1)
	self:timing("attack", 0.5, 0.4, 0.6)
	self.turnData, self.splashData = { age = 0.5 }, { age = 0.3, style = { seconds = 9, big = true }, length = 6 }
	self.warming = 3
end

function Ui:endPrewarm()
	if self.warming then
		self.warming = nil
		self:show(false)
		self.document.style.opacity = "1"
	end
end

function Ui:show(visible)
	self:endPrewarm()
	visible = visible and true or false
	local hud = rmlui.contexts["default"].documents["raid-hud"]
	if hud then
		hud:SetClass("battle", visible)
	end
	if visible == self.visible then
		return
	end
	self.visible = visible
	self:display("vig", visible)
	if visible then
		self.document:PullToFront()
		self.width = 0
		self:layout()
		self.shown = self.time
		self.wipe = 0
		-- a fight's first frames can stall for seconds; the wipe would hang there, covering everything
		self.smooth, self.clock = 0, os.clock()
		if hud then
			-- only its key hint is up during a fight; keep that above the vignette
			hud:PullToFront()
		end
	else
		self:menu(nil)
		self:timing(nil)
		self.combatants, self.cards = {}, {}
		self.playerData, self.turnData, self.splashData, self.resultData, self.wipe = nil, nil, nil, nil, nil
		self.hurt, self.flash, self.level = 0, 0, nil
		for _, id in ipairs({ "apring", "enemies", "player", "turn", "splash", "result", "dim", "flash", "hurtvig", "handfx" }) do
			self:display(id, false)
		end
		for i = 1, 12 do
			self:display("d" .. i, false)
		end
		for i = 1, 5 do
			self:display("w" .. i, false)
		end
		self.numbers = {}
	end
end

-- Combatants ---------------------------------------------------------------

function Ui:setCombatants(list)
	local enemies = 0
	for _, c in ipairs(list) do
		if c.isPlayer then
			local p = self.playerData
			if not p then
				p = { lag = c.hp / c.maxHp, hit = -9, apAt = -9, since = self.time }
				self.playerData = p
			elseif c.hp < p.hp then
				p.hit = self.time
			end
			if p.ap and (c.ap or 0) > p.ap then
				p.apAt, p.apFrom, p.burnAt = self.time, p.ap, nil
			elseif p.ap and (c.ap or 0) < p.ap then
				p.burnAt, p.burnN = self.time, p.ap - (c.ap or 0)
			end
			p.name, p.hp, p.maxHp, p.ap, p.maxAp = c.name, c.hp, c.maxHp, c.ap or 0, c.maxAp or 0
		else
			enemies = enemies + 1
			if enemies <= 3 then
				local e = self.cards[enemies]
				if not e or e.id ~= c.id then
					e = { id = c.id, lag = c.hp / c.maxHp, hit = -9, since = self.time + enemies * 0.08 }
					self.cards[enemies] = e
				elseif c.hp < e.hp then
					e.hit = self.time
				end
				e.name, e.hp, e.maxHp, e.brk, e.maxBrk = c.name, c.hp, c.maxHp, c.brk or 0, c.maxBrk or 0
			end
		end
	end
	for i = enemies + 1, 3 do
		self.cards[i] = nil
	end
end

function Ui:updateCombatants(dt)
	local t = self.time
	local p = not self.resultData and self.playerData
	self:display("player", p and true or false)
	if p then
		local f = clamp(p.hp / p.maxHp, 0, 1)
		p.lag = p.lag > f and math.max(f, p.lag - dt * (t - p.hit > 0.35 and 0.8 or 0)) or f
		local hit = math.max(0, 1 - (t - p.hit) / 0.45)
		local low = f <= 0.3
		self:text("pname", (p.name or ""):upper())
		self:text("php", tostring(int(p.hp)))
		self:text("pmax", "/ " .. int(p.maxHp) .. " HP")
		self:style("pmax", "left", 300 + 50 * #tostring(int(p.hp)) .. "px")
		self:width_("phpbar", 460 * f)
		self:width_("plag", 460 * p.lag)
		self:style("phpbar", "background-color", low and P.rose or P.text)
		self:style("php", "color", (hit > 0.3 or low) and P.rose or P.text)
		self:style("pback", "image-color", (hit > 0 or low) and P.rose or P.sand)
		for i = 1, 8 do
			local id = "ap" .. i
			self:display(id, i <= p.maxAp)
			local lit = i <= p.ap
			local pop = 0
			if lit and p.apFrom and i > p.apFrom then
				pop = math.max(0, 1 - (t - p.apAt) / 0.5)
			end
			self:style(id, "image-color", lit and (pop > 0 and P.amber or P.sand) or self.chapter.raise)
			self:style(id, "transform", string.format("scale(%.3f)",
				1 + pop * 0.8 + (lit and 0 or -0.2)))
		end
		local intro = backOut((t - p.since) / 0.45)
		self:place("player", 0, 1, 700, 280, 0, 1,
			-10 - 600 * (1 - intro) + noise(math.floor(t * 40)) * 16 * hit, 8 + noise(math.floor(t * 40) + 3) * 10 * hit, -2)
	end

	local cards = not self.resultData and self.cards[1] ~= nil
	self:display("enemies", cards)
	if cards then
		self:place("enemies", 1, 0, 560, 420, 1, 0, -12, 14, 0, 0.7)
	end
	for i = 1, 3 do
		local e = self.cards[i]
		local card = "e" .. i
		self:display(card, e ~= nil)
		if e then
			local f = clamp(e.hp / e.maxHp, 0, 1)
			e.lag = e.lag > f and math.max(f, e.lag - dt * (t - e.hit > 0.35 and 0.8 or 0)) or f
			local hit = math.max(0, 1 - (t - e.hit) / 0.4)
			local broken = e.maxBrk > 0 and e.brk >= e.maxBrk
			local intro = backOut((t - e.since) / 0.4)
			self:text(card .. "name", (e.name or ""):upper())
			self:text(card .. "tag", e.maxHp >= 400 and "!! BOSS" or ("ID_0" .. i))
			self:text(card .. "num", int(e.hp) .. "/" .. int(e.maxHp))
			self:width_(card .. "hp", 370 * f)
			self:width_(card .. "lag", 370 * e.lag)
			self:width_(card .. "brk", e.maxBrk > 0 and 260 * clamp(e.brk / e.maxBrk, 0, 1) or 0)
			self:style(card .. "back", "image-color", broken and P.amber or (hit > 0 and P.rose or P.steel))
			self:style(card, "top", (i - 1) * 134 .. "px")
			self:style(card, "opacity", e.hp <= 0 and "0.4" or "1")
			self:style(card, "transform", string.format("translateX(%.1fpx) translateY(%.1fpx) rotate(%.2fdeg)",
				600 * (1 - intro) + noise(math.floor(t * 40) + i) * 18 * hit,
				noise(math.floor(t * 40) + i + 7) * 9 * hit, 1.5))
			self:display(card .. "broken", broken)
			if broken then
				self:style(card .. "broken", "transform", string.format("rotate(-6deg) scale(%.3f)", 1.1 + 0.025 * math.sin(t * 3)))
			end
		end
	end
end

-- The hand's effects -------------------------------------------------------

local TINT = {
	strike = "#dfe6f0", umbral_fang = "#a46bff", veil = "#63d8c8", snuff = "#ff8a34", blood_thorn = "#e8283c",
	eclipse = "#ffd36a", ambush = "#b04cff", guard = "#ffb030", counter = "#ffd36a",
}

-- One sprite centred dx, dy design pixels from the palm
local function sprite(self, id, x, y, size, dx, dy, turn, opacity, tint)
	local shown = opacity > 0.02 and size > 1
	self:display(id, shown)
	if not shown then
		return
	end
	self:style(id, "opacity", string.format("%.2f", math.min(1, opacity)))
	if tint then
		self:style(id, "image-color", tint)
	end
	local k = self.scale
	local side = math.floor(size * k + 0.5)
	self:style(id, "width", side .. "px")
	self:style(id, "height", side .. "px")
	self:style(id, "transform", string.format("translateX(%.1fpx) translateY(%.1fpx) rotate(%.1fdeg)",
		x * self.width + dx * k - side / 2, y * self.height + dy * k - side / 2, turn or 0))
end

function Ui:handfx(kind, x, y, strength, time, flash, stung, strike, wristX, wristY)
	local tint = TINT[kind]
	local k = tint and (strength or 0) or 0
	self.fx = kind and { kind = kind, k = k, strike = strike } or nil
	self:display("handfx", kind ~= nil)
	x, y, time, flash, stung = x or 0, y or 0, time or 0, flash or 0, stung or 0

	local glow, size, colour = k * 0.6, 170, tint
	local ring, ringSize, ringTurn = 0, 0, 0
	if kind == "snuff" then
		-- gutters and dies, over and over
		local life = (time / 1.5) % 1
		glow = k * (life < 0.7 and 0.7 + 0.3 * noise(math.floor(time * 18)) or (1 - life) * 1.5)
		size = 130
	elseif kind == "eclipse" then
		glow, size, colour = k, 190, "#05030a"
		ring, ringSize, ringTurn = k, 215 + 10 * math.sin(time * 3), time * 40
	elseif kind == "guard" then
		glow, size = k * 0.55, 130 + 90 * k
		-- the ring draws tight as the hand closes
		ring, ringSize, ringTurn = k * 0.8, 320 - 170 * k, time * 60
	elseif kind == "counter" then
		glow, size = k * 0.8, 240
	end
	if flash > 0 then
		ring, ringSize, ringTurn = flash, 150 + 190 * (1 - flash), time * 200
		glow, size, colour = math.max(glow, flash), 260, "#fff1c8"
	end
	if stung > 0 then
		glow, size, colour = stung, 280, "#ff2038"
	end
	sprite(self, "fxglow", x, y, size, 0, 0, 0, glow, colour or "#ffffff")
	sprite(self, "fxring", x, y, ringSize, 0, 0, ringTurn % 360, ring, colour or "#ffffff")

	for i = 1, 8 do
		local mote, thorn, fang = 0, 0, 0
		local size, dx, dy, turn = 0, 0, 0, 0
		local a = i * 0.785
		if kind == "strike" and i <= 3 then
			-- a glint runs along the knuckles
			local life = (time * 0.8 + i / 3) % 1
			mote, size = k * math.sin(life * math.pi), 46 * math.sin(life * math.pi)
			dx, dy, turn = -50 + i * 26, -55 + i * 9, life * 90
		elseif kind == "umbral_fang" and i <= 5 then
			local life = (time * 0.7 + i / 5) % 1
			local radius = 130 - 90 * life
			a = i * 1.257 + time * 1.3
			fang, size = k * math.sin(life * math.pi), 34 + 26 * life
			dx, dy, turn = math.cos(a) * radius, math.sin(a) * radius, math.deg(a) + 180
		elseif kind == "veil" then
			local life = (time * 0.45 + i / 8) % 1
			mote, size = k * 0.6 * math.sin(life * math.pi), 20 + 36 * life
			dx, dy, turn = math.sin(time * 1.7 + i * 2.3) * (30 + 50 * life), 40 - 170 * life, time * 50 + i * 40
		elseif kind == "snuff" and i <= 5 then
			local life = (time * 0.6 + i / 5) % 1
			mote, size = k * (1 - life), 18 * (1 - life) + 6
			dx, dy, turn = math.sin(i * 4.1) * 45, -20 + 120 * life, time * 120
		elseif kind == "blood_thorn" then
			local grow = math.max(0, math.min(1, 1.6 * math.sin(((time * 0.6 + i * 0.13) % 1) * math.pi)))
			local radius = 46 + 40 * grow
			thorn, size = k * grow, 30 + 52 * grow
			dx, dy, turn = math.cos(a) * radius, math.sin(a) * radius, math.deg(a)
		elseif kind == "eclipse" and i <= 6 then
			local radius = 120 + 8 * math.sin(time * 4 + i)
			a = i * 1.047 - time * 0.7
			mote, size = k, 26 + 10 * math.sin(time * 5 + i * 2)
			dx, dy = math.cos(a) * radius, math.sin(a) * radius
		elseif kind == "ambush" and i <= 3 then
			local life = (time * 1.4 + i / 3) % 1
			thorn, size = k * math.sin(life * math.pi), 130
			dx, dy, turn = -90 + 180 * life, -50 + i * 36 - 60 * life, -18
		elseif (kind == "guard" and flash > 0) or kind == "counter" then
			local out = kind == "counter" and (strike and strike * 2.4 or 1 - (time * 3 % 1)) or 1 - flash
			local radius = 40 + 190 * math.min(1, out)
			a = a + 0.3
			mote, size = (kind == "counter" and k or flash) * math.max(0, 1 - out), 48
			dx, dy, turn = math.cos(a) * radius, math.sin(a) * radius, math.deg(a)
		end
		sprite(self, "fxmote" .. i, x, y, size, dx, dy, turn % 360, mote, tint or "#ffffff")
		sprite(self, "fxthorn" .. i, x, y, size, dx, dy, turn % 360, thorn, tint or "#ffffff")
		sprite(self, "fxfang" .. i, x, y, size, dx, dy, turn % 360, fang, tint or "#ffffff")
	end

	-- a ring of runes burns on the back of the hand while a skill is readied or thrown
	local cast = kind and kind ~= "guard" and kind ~= "counter" and k or 0
	sprite(self, "fxsigil", wristX or x, wristY or y, 150 * math.min(1.3, cast), 0, -14, (time * 28) % 360, cast * 0.95,
		tint or "#ffffff")

	if strike then
		local open = math.min(1, strike / 0.07)
		sprite(self, "fxcrack", x, y, 300 + 90 * open, 0, -30, 0, 1 - math.max(0, strike - 0.25) / 0.3, "#f4ecd8")
	else
		sprite(self, "fxcrack", x, y, 0, 0, 0, 0, 0)
	end
end

-- For test scripts: the lane being drawn and the hand's effect
function Ui:probe()
	return { timing = self.timingData, fx = self.fx }
end

-- Command menu -------------------------------------------------------------

function Ui:menu(items, selected)
	if not items then
		self.menuData = nil
		self:display("menu", false)
		return
	end
	selected = selected or 1
	local m = self.menuData
	if not m then
		m = { since = self.time, picked = self.time, selected = selected }
		self.menuData = m
	elseif m.selected ~= selected then
		m.selected, m.picked = selected, self.time
	end
	m.items = items
end

-- Screen fractions of the right hand end of the highlighted command, where the pointing hand aims
function Ui:menuSpot()
	local m = self.menuData
	return m and m.spot and { x = m.spot.x, y = m.spot.y }
end

-- Where the fighter is on screen: its chest, and the chest-to-head distance which sizes everything
function Ui:anchor()
	local x, y, b = 0.38 * self.width, 0.52 * self.height, 0.11 * self.height
	if self.heroTransform and RTX.VFX then
		local p = self.heroTransform:getPosition()
		local u, v = RTX.VFX.Project(p.x, p.y + 1.15, p.z)
		local _, top = RTX.VFX.Project(p.x, p.y + 1.7, p.z)
		if u and top then
			x = clamp(u, 0.18, 0.52) * self.width
			y = clamp(v, 0.3, 0.68) * self.height
			b = clamp(v - top, 0.07, 0.2) * self.height
		end
	end
	return x, y, b
end

-- A strip from one point towards another, "grown" from 0 to 1 of the way
function Ui:strip(id, x1, y1, x2, y2, length, height, grown)
	local dx, dy = x2 - x1, y2 - y1
	local d = math.sqrt(dx * dx + dy * dy) * grown
	self:style(id, "transform", string.format("translateX(%.1fpx) translateY(%.1fpx) rotate(%.2fdeg) scale(%.4f, %.4f)",
		x1, y1 - height / 2, math.deg(math.atan(dy, dx)), d / length, self.scale))
end

-- The commands burst out of the fighter and fan around the body, below the face
function Ui:updateMenu()
	local m = self.menuData
	self:display("menu", m ~= nil)
	if not m then
		return
	end
	local t = self.time
	local count = math.min(#m.items, 7)
	local s, W, H = self.scale, self.width, self.height
	local ax, ay, b = self:anchor()
	local k = s * (count > 5 and 0.8 or 0.9)
	local step = 76 * k
	local mid = (count + 1) / 2
	local top = math.min(ay + b * 0.8 - (mid - 1) * step, H - (count - 1) * step - 140 * s)
	local pick = backOut((t - m.picked) / 0.22)
	local sx, sy, ex, ey, grown
	for i = 1, 7 do
		local id, link = "m" .. i, "lk" .. i
		local item = m.items[i]
		local chosen = i == m.selected
		self:display(id, i <= count)
		self:display(link, i <= count and not chosen)
		if i <= count then
			local enabled = item.enabled ~= false
			local intro = backOut((t - m.since - (i - 1) * 0.04) / 0.3)
			local d = count > 1 and (i - mid) / (mid - 1) or 0
			local x = ax + b * (1.0 + 0.9 * (1 - d * d)) + (chosen and 30 * s * pick or 0)
			x = math.min(x, W - 500 * k)
			local y = top + (i - 1) * step
			-- out of the chest
			local px, py = lerp(ax, x, intro), lerp(ay, y, intro)
			local scale = k * (chosen and (1 + 0.14 * pick) or 0.95) * lerp(0.2, 1, intro)
			local lean = d * 7
			self:text(id .. "label", (item.label or ""):upper())
			local cost = item.cost or 0
			self:text(id .. "cost", cost > 0 and (cost .. " AP") or "FREE")
			self:style(id, "opacity", (enabled or chosen) and "1" or "0.6")
			self:style(id, "transform", string.format("translateX(%.1fpx) translateY(%.1fpx) rotate(%.2fdeg) scale(%.3f)",
				px, py - 35, lean, scale))
			local base = self.chapter.base
			local ink = enabled and base or self.chapter.raise
			self:style(id .. "bg", "image-color", chosen and (enabled and P.amber or P.dim) or ink)
			self:style(id .. "shadow", "image-color", chosen and P.rose or P.shade)
			self:style(id .. "ico", "image-color", chosen and base or (enabled and P.steel or P.dim))
			self:style(id .. "label", "color", chosen and base or (enabled and P.text or P.dim))
			self:style(id .. "cost", "color", chosen and base or (enabled and P.sand or P.dim))
			if chosen then
				-- the entry is 480 wide and turns about the middle of its left end
				local turn = math.rad(lean)
				m.spot = { x = (px + math.cos(turn) * 480 * scale) / W, y = (py + math.sin(turn) * 480 * scale) / H }
			end
			-- the sliver which ties the command to the body; the chosen one hangs on the chain instead
			local fromX, fromY = ax + b * 0.1, ay + b * 0.25 + d * b * 0.3
			if chosen then
				sx, sy, ex, ey, grown = fromX, fromY, px + 24 * k, py, intro
			else
				self:strip(link, fromX, fromY, px + 30 * k, py, 256, 64, intro)
				self:style(link, "image-color", self.chapter.base)
			end
		end
	end
	self:display("mchain", sx ~= nil)
	local glint = 0
	if sx then
		self:strip("mchain", sx, sy, ex, ey, 192, 40, grown)
		-- light runs up the iron when the choice moves, then once in a while
		local age = (t - m.picked) % 3.2
		if age < 0.5 then
			local u = age / 0.5
			glint = math.sin(u * math.pi)
			local at = 0.2 + 0.75 * u
			self:style("mglint", "transform", string.format("translateX(%.1fpx) translateY(%.1fpx) scale(%.3f)",
				lerp(sx, ex, at) - 32, lerp(sy, ey, at) - 32 - 4 * s, s * glint))
		end
	end
	self:display("mglint", glint > 0)

	local desc = m.items[m.selected] and m.items[m.selected].desc or ""
	self:display("desc", desc ~= "")
	self:text("desctext", desc)
	local dx = math.min(ax + b * 1.0, W - 520 * k)
	self:style("desc", "transform", string.format("translateX(%.1fpx) translateY(%.1fpx) rotate(1.5deg) scale(%.3f)",
		dx, top + (count - 1) * step + 48 * s + 200 * (1 - easeOut((t - m.since) / 0.35)), k))
end

-- Action points ------------------------------------------------------------

local AP_SHOW = 1.4 -- seconds the ring stays after a change with the menu closed
local BURN, FALL = 0.25, 0.55

-- The points circle the other shoulder, slot 1 lowest, held ones filling up from the bottom. What
-- the chosen command costs is lit at the bottom; spending it burns those away and the rest trickle
-- down, leaving white dots on top. Gains land on top of the stack.
function Ui:updateAp()
	local m, p = self.menuData, self.playerData
	local t = self.time
	local burnAge = p and p.burnAt and t - p.burnAt or 99
	local gainAge = p and t - p.apAt or 99
	local show = p and not self.resultData and (m ~= nil or burnAge < AP_SHOW or gainAge < AP_SHOW)
	self:display("apring", show and true or false)
	if not show then
		self.apSince = nil
		return
	end
	self.apSince = self.apSince or t
	local s = self.scale
	local ax, ay, b = self:anchor()
	local item = m and m.items[m.selected]
	local cost = item and item.cost or 0
	local grow = backOut((t - self.apSince) / 0.35)
	local burnt = burnAge < AP_SHOW and p.burnN or 0
	-- where slot i (which may be between two) is on the ring
	local function at(i)
		local a = math.rad(135 + (i - 1) * 14)
		local r = b * 1.3 * grow
		return ax + math.cos(a) * r, ay + math.sin(a) * r
	end
	local function put(id, i, half, scale)
		local x, y = at(i)
		self:style(id, "transform", string.format("translateX(%.1fpx) translateY(%.1fpx) scale(%.3f)",
			x - half, y - half, s * scale))
	end
	for i = 1, 8 do
		local id, halo, dot = "o" .. i, "h" .. i, "od" .. i
		local slot = i <= p.maxAp
		local lit = slot and i <= p.ap
		-- a held point which has not yet landed in its slot
		local from, landed = i, 1
		if lit and burnt > 0 then
			-- held points fall into the slots the burnt ones left, the lowest first
			from = i + burnt
			landed = clamp((burnAge - BURN - (i - 1) * 0.06) / FALL, 0, 1)
		end
		local where = lerp(from, i, landed * landed)
		self:display(dot, slot and (not lit or landed < 1) and true or false)
		if slot then
			put(dot, i, 23, 0.28)
		end
		local burning = not lit and burnt > 0 and i <= burnt and burnAge < BURN
		self:display(id, lit or burning)
		self:display(halo, lit or burning)
		if lit or burning then
			local spent = lit and i <= cost
			local pop = 0
			if lit and p.apFrom and i > p.apFrom then
				pop = math.max(0, 1 - gainAge / 0.5)
			end
			local size = spent and 0.95 or 0.75
			local color = (spent or pop > 0) and P.amber or P.sand
			local glow = spent and "d0" or "90"
			if burning then
				local u = burnAge / BURN
				size, color, glow = 0.95 * (1 - u * 0.7), P.amber, "ff"
			end
			put(id, where, 23, size + pop * 0.8)
			put(halo, where, 50, spent and 1.0 or burning and 1.0 + burnAge * 3 or size)
			self:style(id, "image-color", color)
			self:style(halo, "image-color", color .. glow)
		end
	end
end

-- Timing prompt ------------------------------------------------------------

local TIMING = {
	attack = { name = "STRIKE!", color = P.amber, shard = P.amber },
	dodge = { name = "DODGE", color = P.amber, shard = P.sand },
	parry = { name = "PARRY", color = P.rose, shard = P.rose },
}
-- Where the shard flies without a fight around it (prewarm)
local NO_LANE = { ax = 0.6, ay = 0.4, bx = 0.45, by = 0.5, impact = 0.72, others = {}, waiting = 1 }

-- progress and the window are fractions of the ring's time; lane says where on screen it flies:
-- {ax, ay (enemy), bx, by (gate) as screen fractions, impact (progress at the blow),
--  others = {u of later hits already on their way}, waiting = hits not yet thrown}
function Ui:timing(kind, progress, windowStart, windowEnd, lane)
	if not kind then
		self.timingData = nil
		self:display("timing", false)
		return
	end
	local d = self.timingData
	if not d or d.kind ~= kind or progress < d.progress - 0.05 then
		d = { kind = kind, since = self.time }
		self.timingData = d
	end
	d.progress, d.from, d.to, d.lane = progress, windowStart, windowEnd, lane or NO_LANE
	self:drawTiming()
end

-- Centres an element of the lane, `size` design pixels square, on a screen point
function Ui:mark(id, size, x, y, scale, angle)
	self:style(id, "transform", string.format("translateX(%.1fpx) translateY(%.1fpx) rotate(%.1fdeg) scale(%.4f)",
		x - size / 2, y - size / 2, angle or 0, scale * self.scale))
end

function Ui:drawTiming()
	local d = self.timingData
	self:display("timing", d ~= nil)
	if not d then
		return
	end
	local style = TIMING[d.kind] or TIMING.dodge
	local lane = d.lane
	local t, s = self.time, self.scale
	self:style("timing", "transform", "none")
	local ax, ay = lane.ax * self.width, lane.ay * self.height
	local bx, by = lane.bx * self.width, lane.by * self.height
	local angle = math.deg(math.atan(by - ay, bx - ax))
	local function at(u)
		local w, size = Lane.depth(u)
		return lerp(ax, bx, w), lerp(ay, by, w), size
	end

	local u = d.progress / lane.impact
	local from, to = d.from / lane.impact, d.to / lane.impact
	local inside = u >= from and u <= to
	local late = u > to
	local color = inside and P.amber or (late and P.dim or style.color)
	d.u, d.inside = u, inside

	self:strip("trail", ax, ay, bx, by, 256, 64, 1)
	self:style("trail", "image-color", (inside and P.amber or P.shade) .. "b0")
	for i = 1, 3 do
		local x, y, size = at(i * 0.25)
		self:mark("tread" .. i, 150, x, y, size * 0.55, angle)
	end
	-- the window opens here and closes just past the gate
	local wx, wy, wsize = at(from)
	self:mark("twin", 150, wx, wy, wsize, angle)
	self:style("twin", "image-color", inside and P.amber or P.sand)

	local pop = inside and 1.12 or 1
	self:mark("tgate", 150, bx, by, pop * 1.08, angle)
	self:mark("tgateshadow", 150, bx + 6 * s, by + 8 * s, pop * 1.08, angle)
	self:style("tgate", "image-color", inside and P.amber or P.text)
	self:display("tburst", inside)
	if inside then
		self:mark("tburst", 300, bx, by, 1, math.floor(t * 20) * 37 % 360)
	end

	for i = 1, 3 do
		local v = i == 1 and u or lane.others[i - 1]
		local id = "tfang" .. i
		local shown = v ~= nil
		self:display(id, shown)
		self:display(id .. "edge", shown)
		self:display(id .. "core", shown)
		if shown then
			local x, y, size = at(v)
			local past = i == 1 and late
			self:mark(id .. "edge", 150, x, y, size * 1.13, angle)
			self:mark(id, 150, x, y, size, angle)
			self:mark(id .. "core", 150, x, y, size, angle)
			self:style(id, "image-color", i == 1 and inside and P.amber or (past and P.dim or style.shard))
			local fade = past and "0.35" or (i > 1 and "0.7" or "1")
			for _, part in ipairs({ id, id .. "edge", id .. "core" }) do
				self:style(part, "opacity", fade)
			end
		end
	end
	-- the rest of a chain, waiting in a row under the gate
	for i = 1, 4 do
		local id = "tpip" .. i
		self:display(id, i <= lane.waiting)
		if i <= lane.waiting then
			self:mark(id, 60, bx + (i - (lane.waiting + 1) / 2) * 36 * s, by + 146 * s, 0.8, angle)
		end
	end

	self:text("tname", style.name)
	self:text("tkey", self.keys[d.kind] or "")
	self:style("tname", "color", color)
	self:style("tkey", "color", inside and P.amber or P.text)
	self:display("tnow", inside)
	local appear = 0.8 + 0.2 * backOut((t - d.since) / 0.2)
	local function write(id, w, h, x, y, scale, turn)
		self:style(id, "transform", string.format("translateX(%.1fpx) translateY(%.1fpx) rotate(%.1fdeg) scale(%.3f)",
			x - w / 2, y - h / 2, turn or 0, scale * s))
	end
	write("tname", 600, 100, bx, by + 100 * s, 0.6 * appear, -4)
	write("tkey", 140, 80, bx, by - 4 * s, 0.55 * appear)
	if inside then
		write("tnow", 600, 90, bx, by - 128 * s, 0.7 + 0.04 * math.sin(t * 20), -6)
	end
end

-- Floating numbers ---------------------------------------------------------

local NUMBERS = {
	hit = { color = P.text, size = 1.0 },
	weak = { color = P.amber, size = 1.2, tag = "WEAK!" },
	perfect = { color = P.amber, size = 1.3, tag = "PERFECT!" },
	crit = { color = P.amber, size = 1.45, tag = "CRITICAL!" },
	heal = { color = P.text, size = 1.0, tag = "RECOVER", sign = "+" },
	hurt = { color = P.rose, size = 1.25, tag = "DAMAGE" },
	["break"] = { color = P.amber, size = 1.5, tag = "BREAK!" },
}

function Ui:damage(amount, x, y, kind)
	if not self.visible then
		return
	end
	local i = self.nextNumber
	self.nextNumber = i % 12 + 1
	local style = NUMBERS[kind] or NUMBERS.hit
	self.numbers[i] = { age = 0, x = x, y = y, style = style, side = noise(self.time * 13 + i) }
	local id = "d" .. i
	self:text(id .. "num", (style.sign or "") .. (type(amount) == "number" and int(amount) or tostring(amount)))
	self:text(id .. "tag", style.tag or "")
	self:style(id .. "num", "color", style.color)
	self:style(id .. "tag", "color", P.text)
	self:style(id .. "bg", "image-color", kind == "hurt" and P.shade .. "e0" or self.chapter.base .. "c0")
	self:display(id, true)
	if kind == "hurt" then
		self.hurt = 1
	elseif kind == "crit" or kind == "break" then
		self.flash = math.max(self.flash, 0.45)
	end
end

function Ui:updateNumbers(dt)
	for i, n in pairs(self.numbers) do
		n.age = n.age + dt
		local id = "d" .. i
		if n.age > 1.1 then
			self.numbers[i] = nil
			self:display(id, false)
		else
			local pop = n.style.size * (1 + 1.3 * (1 - easeOut(n.age / 0.18)))
			local fade = clamp((1.1 - n.age) / 0.25, 0, 1)
			self:style(id, "opacity", string.format("%.2f", fade))
			self:place(id, n.x, n.y, 360, 150, 0.5, 0.5, n.side * 50 * easeOut(n.age), -80 * easeOut(n.age / 1.1),
				n.side * 9, pop)
		end
	end
end

-- Banners ------------------------------------------------------------------

local SPLASH = {
	ambush = { band = P.rose, seconds = 1.5, big = true },
	spotted = { band = P.rose, seconds = 1.5, big = true },
	boss = { band = P.rose, seconds = 1.8, big = true, flash = 0.5 },
	level = { band = P.amber, seconds = 1.2, big = true },
	-- move names: a short ribbon at the left edge
	skill = { band = P.steel, seconds = 0.8, ribbon = true },
	enemy = { band = P.rose, seconds = 0.9, ribbon = true },
	stun = { band = P.steel, seconds = 1.0, ribbon = true },
	denied = { band = P.rose, seconds = 0.7, ribbon = true },
	dodge = { band = P.amber, seconds = 0.55, ink = P.amber },
	["break"] = { band = P.amber, seconds = 1.3, big = true, flash = 0.8 },
	phase = { band = P.rose, seconds = 1.7, big = true, flash = 0.6 },
	onemore = { band = P.amber, seconds = 1.1, big = true },
	counter = { band = P.amber, seconds = 1.2, big = true, flash = 0.7 },
	parry = { band = P.rose, seconds = 0.65, flash = 0.5, ink = P.rose },
	perfect = { band = P.amber, seconds = 0.65, ink = P.amber },
	weak = { band = P.amber, seconds = 0.65, ink = P.amber },
}

function Ui:splash(text, kind)
	if not self.visible or not text then
		return
	end
	text = tostring(text):upper()
	local key = kind and tostring(kind):lower():gsub("[_ ]", "")
	if not SPLASH[key] then
		key = text:lower():gsub("[^a-z]", "")
	end
	local style = SPLASH[key] or { band = P.rose, seconds = 1.2, big = true }
	self.splashData = { age = 0, style = style, length = #text }
	for i = 1, 3 do
		self:text("s" .. i, text)
	end
	self:style("sband2", "image-color", style.band)
	self:style("s3", "color", style.ink or P.text)
	self:display("sburst", false)
	self:display("stex", style.big or false)
	self:display("sslash", style.big or false)
	self:display("sband1", style.big or style.ribbon or false)
	self:display("sband2", style.big or style.ribbon or false)
	self:display("sg1", not style.ribbon)
	self:display("sg2", not style.ribbon)
	if key == "level" then
		self.level = text
	end
	self.flash = math.max(self.flash, style.flash or 0)
end

function Ui:updateSplash(dt)
	local d = self.splashData
	if d then
		d.age = d.age + dt
		if d.age > d.style.seconds then
			self.splashData, d = nil, nil
		end
	end
	self:display("splash", d ~= nil)
	if not d then
		return
	end
	local style, age, t = d.style, d.age, self.time
	local enter = backOut(age / 0.22)
	local leave = clamp((age - (style.seconds - 0.2)) / 0.2, 0, 1)
	local tick = math.floor(t * 24)
	local glitch = (age < 0.25 or leave > 0) and 1 or 0.15
	local fit = math.min(1, 13 / math.max(d.length, 1))
	local size = fit * (1 + (style.ribbon and 0.5 or 1.6) * (1 - easeOut(age / 0.16))) * (1 + 0.05 * age)
	local offsets = { { -14, -4 }, { 14, 5 }, { 0, 0 } }
	for i = 1, 3 do
		local jitter = i < 3 and glitch == 1 and noise(tick + i * 11) * 26 or 0
		self:style("s" .. i, "transform", string.format("translateX(%.1fpx) translateY(%.1fpx) scale(%.3f) skewX(-10deg)",
			offsets[i][1] * glitch + jitter + 1800 * leave * leave, offsets[i][2] * glitch, size))
	end
	self:style("sband1", "transform", string.format("translateX(%.0fpx) scaleY(%.3f)", -2200 * (1 - enter) + 2200 * leave, 1 - leave * 0.6))
	self:style("sband2", "transform", string.format("translateX(%.0fpx) scaleY(%.3f)", 2200 * (1 - enter) - 2200 * leave, 1 - leave * 0.6))
	self:style("sslash", "transform", string.format("translateX(%.0fpx)", -1900 * (1 - easeOut(age / 0.35)) + 500 * age))
	self:style("sburst", "transform", string.format("rotate(%.1fdeg) scale(%.3f)", age * 12, 1 + 0.1 * (1 - easeOut(age / 0.25))))
	self:style("sg1", "transform", string.format("translateX(%.0fpx) scale(%.2f)", glitch == 1 and noise(tick + 5) * 200 or 0, glitch))
	self:style("sg2", "transform", string.format("translateX(%.0fpx) scale(%.2f)", glitch == 1 and noise(tick + 9) * 200 or 0, glitch))
	self:style("splash", "opacity", string.format("%.2f", 1 - leave))
	-- clear of the fighters in the middle: big calls along the top, move names at the left edge,
	-- DODGE, PARRY and the like at the right
	if style.big then
		self:place("splash", 0.5, 0.17, 1600, 900, 0.5, 0.5, 0, 0, -3, 0.5)
	elseif style.ribbon then
		self:place("splash", 0.14, 0.15, 1600, 900, 0.5, 0.5, 0, 0, -4, 0.28)
	else
		self:place("splash", 0.82, 0.34, 1600, 900, 0.5, 0.5, 0, 0, -7, 0.36)
	end
end

function Ui:turn(name)
	if not self.visible or not name then
		return
	end
	local lower = tostring(name):lower()
	local mine = lower == "player" or lower == "your turn" or (self.playerData and name == self.playerData.name)
	local label = mine and "YOUR TURN" or tostring(name):upper()
	self.turnData = { age = 0 }
	self:text("turnmain", label)
	self:text("turnsub", mine and ">> ACCESS GRANTED // MAKE YOUR MOVE" or ">> HOSTILE ACTION // GET READY")
	self:style("turnbg", "image-color", mine and P.steel or P.rose)
end

function Ui:updateTurn(dt)
	local d = self.turnData
	if d then
		d.age = d.age + dt
		if d.age > 1.4 then
			self.turnData, d = nil, nil
		end
	end
	self:display("turn", d ~= nil)
	if d then
		local x = -800 * (1 - backOut(d.age / 0.3)) - 900 * clamp((d.age - 1.15) / 0.25, 0, 1) ^ 2
		self:place("turn", 0, 0.27, 700, 130, 0, 0.5, x + 30 * d.age, 0, -5, 0.72)
		self:style("turnmain", "transform", string.format("translateX(%.1fpx) skewX(-9deg)",
			d.age < 0.4 and noise(math.floor(self.time * 24)) * 18 or 0))
	end
end

function Ui:result(kind, subtitle)
	if not kind then
		self.resultData = nil
		self:display("result", false)
		self:display("dim", false)
		return
	end
	if not self.visible then
		self:show(true)
	end
	local won = tostring(kind):lower():find("vic") or tostring(kind):lower():find("won")
	self:menu(nil)
	self:timing(nil)
	self.turnData, self.splashData = nil, nil
	self.resultData = { age = 0 }
	for i = 1, 3 do
		self:text("r" .. i, won and "VICTORY" or "CAUGHT")
	end
	local clean = self.level and ("TARGET ASLEEP // " .. self.level .. " REACHED") or "TARGET PUT TO SLEEP // SIGNAL CLEAN"
	self:text("rsub", subtitle or (won and clean or "CONNECTION LOST // REBOOTING"))
	-- its own backdrop: the level's pattern when won, bars when caught
	self:style("rband1", "image-color", won and P.amber or P.rose)
	self:element("rmotif"):SetClass("caught", not won)
	self:style("rmotif", "image-color", (won and P.steel or P.rose) .. "a0")
	self:style("rhaz", "image-color", won and P.sand or P.shade)
	self.flash = 0.8
end

function Ui:updateResult(dt)
	local d = self.resultData
	self:display("result", d ~= nil)
	self:display("dim", d ~= nil)
	if not d then
		return
	end
	d.age = d.age + dt
	local age, tick = d.age, math.floor(self.time * 24)
	local enter = backOut((age - 0.1) / 0.35)
	local glitch = age < 0.6
	for i = 1, 3 do
		local side = i == 1 and -1 or (i == 2 and 1 or 0)
		local shift = glitch and (14 + noise(tick + i) * 16) or 8
		self:style("r" .. i, "transform", string.format("translateX(%.1fpx) scale(%.3f) skewX(-10deg)",
			side * shift, 1 + 2 * (1 - easeOut((age - 0.1) / 0.25))))
	end
	self:style("rband1", "transform", string.format("translateX(%.0fpx)", -2200 * (1 - enter)))
	self:style("rsubbox", "transform", string.format("translateX(%.0fpx)", 1500 * (1 - easeOut((age - 0.35) / 0.3))))
	self:place("result", 0.5, 0.5, 1600, 900, 0.5, 0.5, 0, 0, -4)
end

-- Five shards sweeping across as the battle opens
function Ui:updateWipe(dt)
	if not self.wipe then
		return
	end
	if self.smooth then
		local now = os.clock()
		self.smooth = now - self.clock < 0.12 and self.smooth + 1 or 0
		self.clock = now
		if self.smooth < 6 then
			for i = 1, 5 do
				self:display("w" .. i, false)
			end
			return
		end
		self.smooth, self.flash = nil, 0.6
	end
	self.wipe = self.wipe + dt
	local w, h = self.width, self.height
	for i = 1, 5 do
		local id = "w" .. i
		local f = (self.wipe - (i - 1) * 0.04) / 0.45
		self:display(id, f < 1)
		local x = w * (1.1 - 2.9 * easeOut(f))
		self:style(id, "width", int(w * 1.6) .. "px")
		self:style(id, "height", int(h * 0.36) .. "px")
		self:style(id, "transform", string.format("translateX(%.0fpx) translateY(%.0fpx) rotate(-12deg)",
			x + (i % 2) * w * 0.15, (i - 1) * h * 0.2 - h * 0.08))
	end
	if self.wipe > 0.7 then
		self.wipe = nil
	end
end

function Ui:typing()
	return self.typewriter:typing()
end

function Ui:finishTyping()
	self.typewriter:finish()
end

-- raid.lua sets the Hidden / Exposed word's colour; this keeps it in the palette
function Ui:tintStatus()
	local hud = rmlui.contexts["default"].documents["raid-hud"]
	local status = hud and hud:GetElementById("status")
	if status then
		status.style.color = status.inner_rml == "Exposed" and P.amber or P.text
	end
	-- which side the name plate hangs on
	local speaker = hud and hud:GetElementById("speaker")
	if speaker then
		hud:GetElementById("dialogue"):SetClass("hero", speaker.inner_rml == "You")
	end
	local hint = hud and hud:GetElementById("hint")
	if hint then
		hint.style.color = self.visible and P.text or P.dim
	end
end

function Ui:update(dt)
	self:tintStatus()
	local hud = rmlui.contexts["default"].documents["raid-hud"]
	if hud then
		self.typewriter:update(hud, math.min(dt or 0, 0.05))
	end
	if not self.visible then
		return
	end
	dt = math.min(dt or 0, 0.1)
	self.time = self.time + dt
	if self.warming then
		self.warming = self.warming - 1
		if self.warming <= 0 then
			self:endPrewarm()
			return
		end
		self.wipe, self.smooth, self.flash = nil, nil, 0
	end
	self:layout()
	self:updateCombatants(dt)
	self:updateMenu()
	self:updateAp()
	self:drawTiming()
	self:updateNumbers(dt)
	self:updateTurn(dt)
	self:updateSplash(dt)
	self:updateResult(dt)
	self:updateWipe(dt)

	self.flash = math.max(0, self.flash - dt * 4)
	self:display("flash", self.flash > 0.01)
	if self.flash > 0.01 then
		self:style("flash", "opacity", string.format("%.2f", self.flash * 0.4))
	end
	local low = self.playerData and self.playerData.hp <= self.playerData.maxHp * 0.3 and not self.resultData
	self.hurt = math.max(0, self.hurt - dt * 2.2)
	local red = math.max(self.hurt, low and 0.35 or 0)
	self:display("hurtvig", red > 0.01)
	if red > 0.01 then
		self:style("hurtvig", "opacity", string.format("%.2f", red))
	end
end

return Ui
