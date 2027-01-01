-- Battle HUD: slanted shards, huge type and constant motion, drawn in ui/battle.rml.
--
--   local Ui = dofile("game/stealth/battle/ui.lua").create(rootEntity)
--   Ui:show(bool)                     also gives the exploration HUD the class "battle" (hint moves up)
--   Ui:setCombatants(list)            {id, name, hp, maxHp, ap, maxAp, brk, maxBrk, isPlayer}
--   Ui:menu(items, selected)          items {label, cost, enabled, desc}; Ui:menu(nil) closes
--   Ui:damage(amount, x, y, kind)     x, y as screen fractions.
--                                     kind "weak"|"perfect"|"crit"|"heal"|"hurt"|"break"|nil
--   Ui:splash(text, kind)             kind "ambush"|"spotted"|"break"|"parry"|"perfect"|"onemore"|...
--   Ui:turn(name)   Ui:result("victory"|"defeat", subtitle)   Ui:update(dt)   -- dt in seconds
--   Ui:typing()   Ui:finishTyping()    dialogue and card text rolls out by itself (ui/typewriter.lua);
--                                     confirm should finish it first and advance only afterwards
--
-- Pass Ui:update the real frame time, so the UI keeps moving through hit-stop and slow motion.
local Ui = {}
Ui.__index = Ui

local function lerp(a, b, t)
	return a + (b - a) * t
end

local Typewriter = dofile("game/stealth/ui/typewriter.lua")
local Portraits = dofile("game/stealth/ui/portraits.lua")
local Ease = dofile("game/stealth/ui/ease.lua")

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

-- Seconds each thing which pops takes to slam home (ui/ease.lua). Nothing waits on any of them: keys
-- are taken from the first frame.
local POPS = { panel = 0.45, menu = 0.45, pick = 0.22, ring = 0.35, pip = 0.35, number = 0.3,
	banner = 0.45, ribbon = 0.4, call = 0.35, turn = 0.45, result = 0.5, party = 0.5 }
-- how far along what slides in from off the screen shows up, before it draws back
local OUTSIDE = 0.1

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
	self.portraits = Portraits.create()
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
	value = self.tint and self.tint(id, property, value) or value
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
	-- loads the hype meter's frame, which first shows in the middle of a fight
	self:display("iron", true)
	-- half the points held, so that the ring draws both its shapes, and a Broken enemy for its badge
	self:setCombatants({ { id = "player", name = "You", hp = 1, maxHp = 1, ap = 1, maxAp = 2, isPlayer = true },
		{ id = 1, name = "Foe", hp = 1, maxHp = 1, brk = 1, maxBrk = 1, isPlayer = false } })
	self:menu({ { label = "Strike", cost = 1, enabled = true, desc = "Steel" } }, 1)
	self:damage(1, 0.5, 0.5, "weak")
	self:turn("Your turn")
	self:splash("Ambush", "ambush")
	self.turnData, self.splashData = { age = 0.5 }, { age = 0.3, style = { seconds = 9, big = true }, length = 6 }
	-- the cards first: the result screen, which comes last, hides them
	self.warming = 6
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
		self.combatants, self.cards = {}, {}
		self.playerData, self.turnData, self.splashData, self.resultData, self.wipe = nil, nil, nil, nil, nil
		self.party = nil
		self.hurt, self.flash, self.level = 0, 0, nil
		for _, id in ipairs({ "apring", "enemies", "player", "turn", "splash", "result", "victory", "dim", "flash", "hurtvig", "iron" }) do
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

-- action points: held, and just gained or about to be spent (ui/build.py has the same blue); white dots are not held
local AP_BLUE, AP_NEW = "#4fb0ff", "#dff4ff"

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
				e.plain = c.plain -- much health, but no boss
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
		-- a fight without action points has no word for them either
		self:display("aplabel", p.maxAp > 0)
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
			local lit = i <= p.ap
			local pop = 0
			if lit and p.apFrom and i > p.apFrom then
				pop = 1 - Ease.bang((t - p.apAt) / POPS.pip)
			end
			local new = lit and p.apFrom and i > p.apFrom and t - p.apAt < POPS.pip
			-- a point not held is a white dot, as in the meter beside the fighter
			self:display(id, i <= p.maxAp and lit)
			self:display("apd" .. i, i <= p.maxAp and not lit)
			self:style("apd" .. i, "transform", "scale(0.28)")
			self:style(id, "image-color", new and AP_NEW or AP_BLUE)
			self:style(id, "transform", string.format("scale(%.3f)", 1 + pop * 0.8))
		end
		local intro = Ease.bang((t - p.since) / POPS.panel, OUTSIDE)
		self:place("player", 0, 1, 700, 280, 0, 1, -10 - 600 * (1 - intro), 8, -2, self.playerScale)
		-- only the frame behind shakes with a blow
		self:style("pback", "transform", string.format("translateX(%.1fpx) translateY(%.1fpx)",
			noise(math.floor(t * 40)) * 16 * hit, noise(math.floor(t * 40) + 3) * 10 * hit))
	end

	local cards = not self.resultData and self.cards[1] ~= nil
	self:display("enemies", cards)
	if cards then
		-- bottom right, across from the player's panel and at its share of its size, the health bars level
		local share = self.playerScale or 0.7
		self:place("enemies", 1, 1, 560, 420, 1, 1, -12 * share, self.playerScale and -37 or -45, 0, share)
	end
	local count = 0
	while self.cards[count + 1] do
		count = count + 1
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
			local intro = Ease.bang((t - e.since) / POPS.panel, OUTSIDE)
			self:text(card .. "name", (e.name or ""):upper())
			self:text(card .. "tag", e.maxHp >= 400 and not e.plain and "!! BOSS" or ("ID_0" .. i))
			self:text(card .. "num", int(e.hp) .. "/" .. int(e.maxHp))
			self:width_(card .. "hp", 370 * f)
			self:width_(card .. "lag", 370 * e.lag)
			self:width_(card .. "brk", e.maxBrk > 0 and 260 * clamp(e.brk / e.maxBrk, 0, 1) or 0)
			self:style(card .. "back", "image-color", broken and P.amber or (hit > 0 and P.rose or P.steel))
			-- stacked up from the bottom of their box, the first on top
			self:style(card, "top", 420 - 128 - (count - i) * 134 .. "px")
			self:style(card, "opacity", e.hp <= 0 and "0.4" or "1")
			self:style(card, "transform", string.format("translateX(%.1fpx) translateY(%.1fpx) rotate(%.2fdeg)",
				600 * (1 - intro), 0, 1.5))
			self:style(card .. "back", "transform", string.format("translateX(%.1fpx) translateY(%.1fpx)",
				noise(math.floor(t * 40) + i) * 18 * hit,
				noise(math.floor(t * 40) + i + 7) * 9 * hit))
			self:display(card .. "broken", broken)
			if broken then
				self:style(card .. "broken", "transform", "rotate(-6deg) scale(1.1)")
			end
		end
	end
end

-- Command menu -------------------------------------------------------------

-- Rhythm combat: the swing of the beat (rhythm_view.lua), about 1 on a beat and a little below 0 between;
-- the chosen command's diamond and banner bob with it
-- the module itself: the game holds it behind a guard (scripts/modules.lua), which passes on calls only
function Ui:real()
	return self
end

-- levels: how loud the music is, 0 to 1, now and at moments before (for the AP meter, lowest first)
function Ui:beat(pulse, levels)
	self.pulse, self.levels = pulse, levels
end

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

-- The instrument duel's layout. share: the player's panel is drawn at this share of its size, to leave the
-- note lane room (nil: as usual). The action points then stay up beside the fighter with the commands
-- closed
function Ui:compact(share)
	self.playerScale = share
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

-- The commands are fired out of the fighter's chest and fan around the body, below the face. Each is tied
-- to the chest all the way: its banner carries the other end of its chain
function Ui:updateMenu()
	local m = self.menuData
	self:display("menu", m ~= nil)
	if not m then
		return
	end
	local t = self.time
	local count = math.min(#m.items, 7)
	local s, W, H = self.scale, self.width, self.height
	-- held still while the camera only breathes, or the words would bob with it
	local ax, ay, b = self:anchor()
	local function held(name, value, slack)
		m[name] = clamp(m[name] or value, value - slack, value + slack)
		return m[name]
	end
	ax, ay, b = held("ax", ax, 0.02 * H), held("ay", ay, 0.02 * H), held("b", b, 0.008 * H)
	local k = s * (count > 5 and 0.8 or 0.9)
	-- rows apart enough for the chosen banner, which is drawn larger, to keep clear of its neighbours
	local step = 98 * k
	local mid = (count + 1) / 2
	-- The chosen banner grows to hold its description, and the rows under it make room
	local dt = m.last and clamp(t - m.last, 0, 0.05) or 0
	m.last = t
	m.open = m.open or {}
	local extra, total = {}, 0
	for i = 1, count do
		local desc = m.items[i].desc or ""
		local open = m.open[i] or 0
		open = open + ((i == m.selected and desc ~= "" and 1 or 0) - open) * math.min(1, dt * 18)
		m.open[i] = open
		local full = 0
		if desc ~= "" and open > 0.01 then
			self:text("m" .. i .. "desc", desc)
			local lines = self:element("m" .. i .. "desc").offset_height
			full = math.max(lines, 32) - 6
		end
		extra[i] = full * open
		total = total + extra[i] * k * 1.14
	end
	local top = math.min(ay + b * 0.8 - (mid - 1) * step - total / 2, H - (count - 1) * step - total - 90 * s)
	local above = 0
	local pick = Ease.bang((t - m.picked) / POPS.pick)
	local sx, sy, ex, ey
	for i = 1, 7 do
		local id, link = "m" .. i, "lk" .. i
		local item = m.items[i]
		local chosen = i == m.selected
		self:display(id, i <= count)
		self:display(link, i <= count and not chosen)
		if i <= count then
			local enabled = item.enabled ~= false
			local intro = Ease.bang((t - m.since - (i - 1) * 0.04) / POPS.menu)
			local d = count > 1 and (i - mid) / (mid - 1) or 0
			local x = ax + b * (1.0 + 0.9 * (1 - d * d)) + (chosen and 30 * s * pick or 0)
			x = math.min(x, W - 500 * k)
			local y = top + (i - 1) * step + above
			above = above + extra[i] * k * 1.14
			-- out of the chest
			local px, py = lerp(ax, x, intro), lerp(ay, y, intro)
			local scale = k * (chosen and (1 + 0.14 * pick) or 0.95) * lerp(0.2, 1, intro)
			local lean = d * 7
			self:text(id .. "label", (item.label or ""):upper())
			local cost = item.cost or 0
			self:text(id .. "cost", cost > 0 and (cost .. " AP") or "FREE")
			self:style(id, "opacity", (enabled or chosen) and "1" or "0.6")
			self:style(id, "transform", string.format("translateX(%.1fpx) translateY(%.1fpx) rotate(%.2fdeg) scale(%.3f)",
				px, py - 35 + extra[i] * (scale - 1) / 2, lean, scale))
			-- the banner grows downwards: the name stays where it was
			local tall = int(70 + extra[i]) .. "px"
			self:style(id, "height", tall)
			self:style(id .. "bg", "height", tall)
			self:style(id .. "tex", "height", tall)
			self:style(id .. "shadow", "height", tall)
			-- on the beat the chosen banner bobs out along the line from the chest; the others, and all words,
			-- stay put
			local bob = chosen and (self.pulse or 0) * (self.lift or 1) or 0
			local out = math.min(18, 14 * bob)
			local way = math.atan(py - ay, px - ax)
			-- in the banner's own space, which leans
			local turned = way - math.rad(lean)
			local function moved(share)
				return string.format("translateX(%.1fpx) translateY(%.1fpx)", math.cos(turned) * out * share,
					math.sin(turned) * out * share)
			end
			self:style(id .. "bg", "transform", moved(1))
			self:style(id .. "tex", "transform", moved(1))
			self:style(id .. "shadow", "transform", moved(1))
			-- less for the diamond, which has the words beside it
			self:style(id .. "ico", "transform",
				string.format("%s scale(%.3f)", moved(0.4), 1 + 0.35 * bob))
			local ox, oy = math.cos(way) * out * scale, math.sin(way) * out * scale
			self:display(id .. "desc", extra[i] > 0.5)
			self:style(id .. "desc", "opacity", string.format("%.2f", m.open[i]))
			local base = self.chapter.base
			local ink = enabled and base or self.chapter.raise
			self:style(id .. "bg", "image-color", chosen and (enabled and P.amber or P.dim) or ink)
			self:style(id .. "shadow", "image-color", chosen and P.rose or P.shade)
			self:style(id .. "ico", "image-color", chosen and base or (enabled and P.steel or P.dim))
			self:style(id .. "label", "color", chosen and base or (enabled and P.text or P.dim))
			self:style(id .. "cost", "color", chosen and base or (enabled and P.sand or P.dim))
			-- the sliver which ties the command to the body; the chosen one hangs on the chain instead
			local fromX, fromY = ax + b * 0.1, ay + b * 0.25 + d * b * 0.3
			if chosen then
				-- the chain is pulled out with its banner on the beat
				sx, sy, ex, ey = fromX, fromY, px + 22 * scale + ox, py + oy
			else
				self:strip(link, fromX, fromY, px + 31 * scale, py, 256, 64, 1)
				self:style(link, "image-color", self.chapter.base)
			end
		end
	end
	self:display("mchain", sx ~= nil)
	local glint = 0
	if sx then
		self:strip("mchain", sx, sy, ex, ey, 192, 40, 1)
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
end

-- Action points ------------------------------------------------------------

local AP_SHOW = 1.4 -- seconds the ring stays after a change with the menu closed
local BURN, FALL = 0.25, 0.55

-- The points circle the other shoulder, slot 1 lowest, held ones filling up from the bottom. Held ones
-- ride gently up and down with how loud the music is, each a moment after the one below. What
-- the chosen command costs is lit at the bottom; spending it burns those away and the rest trickle
-- down, leaving white dots on top. Gains land on top of the stack.
function Ui:updateAp()
	local m, p = self.menuData, self.playerData
	local t = self.time
	local burnAge = p and p.burnAt and t - p.burnAt or 99
	local gainAge = p and t - p.apAt or 99
	local show = p and not self.resultData and (m ~= nil or self.playerScale or burnAge < AP_SHOW or gainAge < AP_SHOW)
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
	local grow = Ease.bang((t - self.apSince) / POPS.ring)
	local burnt = burnAge < AP_SHOW and p.burnN or 0
	-- where slot i (which may be between two) is on the ring
	local function at(i)
		local a = math.rad(135 + (i - 1) * 14)
		local r = b * 1.3 * grow
		return ax + math.cos(a) * r, ay + math.sin(a) * r
	end
	local function put(id, i, half, scale, rise)
		local x, y = at(i)
		self:style(id, "transform", string.format("translateX(%.1fpx) translateY(%.1fpx) scale(%.3f)",
			x - half, y - half - (rise or 0), s * scale))
	end
	-- the loudness is followed slowly, so that the diamonds ride it and do not jitter
	local follow = 1 - math.exp(-7 * clamp(t - (self.apAtTime or t), 0, 0.1))
	self.apAtTime = t
	self.apLoud = self.apLoud or {}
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
		local loud = self.levels and self.levels[i] or 0
		self.apLoud[i] = lerp(self.apLoud[i] or 0, loud, follow)
		if lit or burning then
			local spent = lit and i <= cost
			local size = spent and 0.95 or 0.75
			local color = spent and AP_NEW or AP_BLUE
			local glow = spent and "d0" or "90"
			local rise = self.apLoud[i] * 22 * s
			if burning then
				-- a spent point shrinks away
				size, rise = 0.95 * (1 - burnAge / BURN * 0.7), 0
			end
			put(id, where, 23, size, rise)
			put(halo, where, 50, spent and 1.0 or size, rise)
			self:style(id, "image-color", color)
			self:style(halo, "image-color", color .. glow)
		end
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
	ethereal = { color = P.amber, size = 2.1, tag = "ETHEREAL!" },
}

function Ui:damage(amount, x, y, kind)
	if not self.visible then
		return
	end
	local i = self.nextNumber
	self.nextNumber = i % 12 + 1
	-- a kind may be a style of the caller's own: { color, size, tag }
	local style = type(kind) == "table" and kind or NUMBERS[kind] or NUMBERS.hit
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
	elseif kind == "ethereal" then
		self.flash = math.max(self.flash, 0.8)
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
			local pop = n.style.size * (1 + 1.3 * (1 - Ease.bang(n.age / POPS.number)))
			local fade = clamp((1.1 - n.age) / 0.25, 0, 1)
			self:style(id, "opacity", string.format("%.2f", fade))
			self:place(id, n.x, n.y, 360, 150, 0.5, 0.5, n.side * 50 * easeOut(n.age), -80 * easeOut(n.age / 1.1),
				n.side * 9, pop)
		end
	end
end

-- Banners ------------------------------------------------------------------

-- #s1..#s3 are set this much smaller in ui/build.py than they look: at their full size the glyphs
-- took a long stall to rasterise, and the group is drawn at half its design size or less anyway
local SPLASH_TEXT = 2
-- The calls which burst out of the enemy, small, where it stands (self.callAt, set by battle/view.lua:
-- screen fractions, and size by the distance). The others keep their places at the edges
local BURSTS = { ambush = true, spotted = true, ["break"] = true, onemore = true, counter = true,
	phase = true, perfect = true, weak = true, stun = true }
local BURST, SHARDS = 0.2, 8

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
	local burst = BURSTS[key] or (not SPLASH[key] and style.big) or false
	self.splashData = { age = 0, style = style, length = #text, burst = burst }
	for i = 1, 3 do
		self:text("s" .. i, text)
	end
	self:style("sband2", "image-color", style.band)
	self:style("s3", "color", style.ink or P.text)
	self:display("sburst", false)
	local banded = not burst and (style.big or style.ribbon) or false
	self:display("stex", not burst and style.big or false)
	self:display("sslash", not burst and style.big or false)
	self:display("sband1", banded)
	self:display("sband2", banded)
	self:display("sg1", not burst and not style.ribbon)
	self:display("sg2", not burst and not style.ribbon)
	self:display("sburst", burst)
	for i = 1, SHARDS do
		self:display("sc" .. i, burst)
		if burst then
			self:style("sc" .. i, "image-color", i % 2 == 0 and style.band or P.text)
		end
	end
	if key == "level" then
		self.level = text
	end
	-- a burst is the enemy's: the picture does not flash with it
	self.flash = math.max(self.flash, not burst and style.flash or 0)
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
	-- short calls slam sooner, to be home before they go
	local takes = style.ribbon and POPS.ribbon or (style.seconds < 1 and POPS.call or POPS.banner)
	local enter = Ease.bang(age / takes, OUTSIDE) -- the bands, which come from off the screen
	local stamp = Ease.bang(age / takes) -- the words, which come from large
	local leave = clamp((age - (style.seconds - 0.2)) / 0.2, 0, 1)
	local tick = math.floor(t * 24)
	local glitch = (age < 0.25 or leave > 0) and 1 or 0.15
	local fit = math.min(1, 13 / math.max(d.length, 1))
	-- a burst's words grow with the burst itself
	local size = fit * (d.burst and 1 or 1 + (style.ribbon and 0.5 or 1.6) * (1 - stamp))
	local offsets = { { -14, -4 }, { 14, 5 }, { 0, 0 } }
	for i = 1, 3 do
		self:style("s" .. i, "transform", string.format("translateX(%.1fpx) translateY(%.1fpx) scale(%.3f) skewX(-10deg)",
			offsets[i][1] * glitch + 1800 * leave * leave, offsets[i][2] * glitch, size * SPLASH_TEXT))
	end
	self:style("sband1", "transform", string.format("translateX(%.0fpx) scaleY(%.3f)", -2200 * (1 - enter) + 2200 * leave, 1 - leave * 0.6))
	self:style("sband2", "transform", string.format("translateX(%.0fpx) scaleY(%.3f)", 2200 * (1 - enter) - 2200 * leave, 1 - leave * 0.6))
	self:style("sslash", "transform", string.format("translateX(%.0fpx)", -1900 * (1 - easeOut(age / 0.35)) + 500 * age))
	self:style("sburst", "transform", string.format("rotate(%.1fdeg) scale(%.3f)", age * 12, 1 + 0.1 * (1 - easeOut(age / 0.25))))
	self:style("sg1", "transform", string.format("translateX(%.0fpx) scale(%.2f)", glitch == 1 and noise(tick + 5) * 200 or 0, glitch))
	self:style("sg2", "transform", string.format("translateX(%.0fpx) scale(%.2f)", glitch == 1 and noise(tick + 9) * 200 or 0, glitch))
	self:style("splash", "opacity", string.format("%.2f", 1 - leave))
	-- shards thrown out of the body, the words after them
	if d.burst then
		for i = 1, SHARDS do
			local angle = i / SHARDS * 2 * math.pi + noise(i * 7)
			local far = 180 + (420 + 260 * noise(i * 3)) * easeOut(age / 0.35) + 120 * leave
			self:style("sc" .. i, "transform", string.format(
				"translateX(%.0fpx) translateY(%.0fpx) rotate(%.1fdeg) scale(%.3f)", math.cos(angle) * far,
				math.sin(angle) * far * 0.55, math.deg(angle), (1 - leave) * (0.7 + 0.5 * noise(i * 5))))
		end
		local at = self.callAt or { x = 0.74, y = 0.3, k = 1 }
		local out = stamp
		self:place("splash", at.x, at.y + 0.05 * (1 - out), 1600, 900, 0.5, 0.5, 0, 0, -6,
			BURST * at.k * (0.35 + 0.65 * out))
	-- move names at the left edge, DODGE and the like at the right
	elseif style.big then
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
		local x = -800 * (1 - Ease.bang(d.age / POPS.turn, OUTSIDE)) - 900 * clamp((d.age - 1.15) / 0.25, 0, 1) ^ 2
		self:place("turn", 0, 0.27, 700, 130, 0, 0.5, x + 30, 0, -5, 0.72)
		self:style("turnmain", "transform", "skewX(-9deg)")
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

-- Takes the fight's HUD away for the victory scene, with a flash in place of the opening wipe
function Ui:clear()
	self:show(false)
	self:show(true)
	self.wipe, self.smooth, self.flash = nil, nil, 1
	for i = 1, 5 do
		self:display("w" .. i, false)
	end
end

-- The won fight's words, down the left of the picture so that she and the fallen stay clear (victory.lua)
function Ui:celebrate(title, line, xp)
	self:text("vtitle", title)
	self:text("vline", line)
	self:text("vxp", xp)
	self.party = { age = 0 }
end

function Ui:updateCelebrate(dt)
	local d = self.party
	self:display("victory", d ~= nil)
	if not d then
		return
	end
	d.age = d.age + dt
	local enter = Ease.bang(d.age / POPS.party)
	self:style("vtitle", "transform", string.format("scale(%.3f) skewX(-10deg)", 1 + 1.2 * (1 - enter)))
	local line = Ease.bang((d.age - 0.15) / POPS.party, OUTSIDE)
	local xp = Ease.bang((d.age - 0.3) / POPS.party, OUTSIDE)
	self:style("vlinebox", "transform", string.format("translateX(%.0fpx)", -700 * (1 - line)))
	self:style("vxp", "transform", string.format("translateX(%.0fpx)", -700 * (1 - xp)))
	self:place("victory", 0.02, 0.06, 620, 320, 0, 0, -40 * (1 - enter), 0, -5)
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
	local enter = Ease.bang((age - 0.1) / POPS.result, OUTSIDE)
	local stamp = Ease.bang((age - 0.1) / POPS.result)
	local glitch = age < 0.6
	for i = 1, 3 do
		local side = i == 1 and -1 or (i == 2 and 1 or 0)
		local shift = glitch and 14 or 8
		self:style("r" .. i, "transform", string.format("translateX(%.1fpx) scale(%.3f) skewX(-10deg)",
			side * shift, 1 + 2 * (1 - stamp)))
	end
	self:style("rband1", "transform", string.format("translateX(%.0fpx)", -2200 * (1 - enter)))
	local sub = Ease.bang((age - 0.35) / POPS.result, OUTSIDE)
	self:style("rsubbox", "transform", string.format("translateX(%.0fpx)", 1500 * (1 - sub)))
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
		local color = self.visible and P.text or P.dim
		hint.style.color = self.tint and self.tint("hint", "color", color) or color
	end
end

function Ui:update(dt)
	self:tintStatus()
	local hud = rmlui.contexts["default"].documents["raid-hud"]
	if hud then
		self.typewriter:update(hud, math.min(dt or 0, 0.05))
		self.portraits:update(hud, math.min(dt or 0, 0.05))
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
		self.wipe, self.smooth, self.flash, self.hurt = nil, nil, 0, 1
		if self.warming == 2 then
			self:result("victory")
		end
	end
	self:layout()
	self:updateCombatants(dt)
	self:updateMenu()
	self:updateAp()
	self:updateNumbers(dt)
	self:updateTurn(dt)
	self:updateSplash(dt)
	self:updateResult(dt)
	self:updateCelebrate(dt)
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
