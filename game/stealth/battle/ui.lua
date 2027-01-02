-- Battle HUD: slanted shards, huge type and constant motion, drawn in ui/battle.rml.
--
--   local Ui = dofile("game/stealth/battle/ui.lua").create(rootEntity)
--   Ui:show(bool)                     also gives the exploration HUD the class "battle" (hint moves up)
--   Ui:setCombatants(list)            {id, name, hp, maxHp, isPlayer, boss}
--   Ui:damage(amount, x, y, kind, mine)  x, y as screen fractions; mine: it is the player's health.
--                                     kind "heal", a style { color, size, tag }, or nil
--   Ui:splash(text, kind)             kind "ambush"|"spotted"|"boss"|"level"
--   Ui:result("victory"|"defeat", subtitle)   Ui:update(dt)   -- dt in seconds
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
-- The upright bars (design pixels of 1600 x 900, as the rally's lanes are laid out, standing on the bottom).
-- Health is to scale: so many pixels and blocks for so much health, whoever's it is
local PER_HP, BLOCK_HP = 0.42, 30
local TALLEST, BLOCKS = 630, 50 -- (ui/build.py has as many cuts)
-- where each stands: the middle of its foot, and its width. Yours is on the outer side, the ether inside it by
-- your cursors; the enemy's on the right
local MINE_BAR = { x = 92, foot = 700, wide = 34 }
local ETHER_BAR = { x = 137, foot = 700, wide = 22, tall = 106 }
local FOE_BAR = { x = 1515, foot = 814, wide = 30 }
local ETHER, ETHER_LIT = "#9a6cf0", "#e6d9ff"
-- seconds the meter answers a cast, and its word stays over it
local CAST, CAST_WORD = 0.35, 0.8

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
local POPS = { panel = 0.45, number = 0.3, banner = 0.45, result = 0.5, party = 0.5 }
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
	self:setCombatants({ { id = "player", name = "You", hp = 1, maxHp = 1, isPlayer = true },
		{ id = 1, name = "Foe", hp = 1, maxHp = 1, isPlayer = false } })
	self:damage(1, 0.5, 0.5, "heal")
	-- and a cast's word, over the ether meter
	self:setEther(1, 10, 1)
	self:cast("perfect")
	self:splash("Ambush", "ambush")
	self.splashData = { age = 0.3, style = { seconds = 9, big = true }, length = 6 }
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
		self.combatants, self.cards = {}, {}
		self.playerData, self.splashData, self.resultData, self.wipe = nil, nil, nil, nil
		self.party, self.etherData, self.casting = nil, nil, nil
		self.hurt, self.flash, self.level = 0, 0, nil
		for _, id in ipairs({ "hb0", "hb1", "hb2", "hb3", "eth", "splash", "result", "victory", "dim", "flash", "hurtvig", "iron" }) do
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
				p = { lag = c.hp / c.maxHp, hit = -9, since = self.time }
				self.playerData = p
			elseif c.hp < p.hp then
				p.hit = self.time
			end
			p.name, p.hp, p.maxHp = c.name, c.hp, c.maxHp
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
				e.name, e.hp, e.maxHp, e.boss = c.name, c.hp, c.maxHp, c.boss
			end
		end
	end
	for i = enemies + 1, 3 do
		self.cards[i] = nil
	end
end

-- A rectangle of a bar, from `from` to `to` pixels above its foot
function Ui:part(id, wide, from, to, colour)
	self:style(id, "width", wide .. "px")
	self:style(id, "height", int(math.max(0, to - from)) .. "px")
	self:style(id, "transform", string.format("translateX(%.1fpx) translateY(%.1fpx)", -wide / 2, -int(to)))
	self:style(id, "background-color", colour)
end

-- The lines which cut a bar `tall` high into blocks of `block`
function Ui:cuts(id, wide, tall, block, most)
	for n = 1, most - 1 do
		local cut, up = id .. "cut" .. n, n * block
		self:display(cut, up < tall - 2)
		if up < tall - 2 then
			self:style(cut, "width", wide .. "px")
			self:style(cut, "transform", string.format("translateX(%.1fpx) translateY(%.1fpx)", -wide / 2, -int(up) - 1))
		end
	end
end

-- Puts a bar's group on the screen: its foot's middle at the design point, off by dx design pixels
function Ui:stand(id, bar, dx)
	local w, h = self.width, self.height
	local s = clamp(math.min(w / DESIGN_W, h / DESIGN_H), 0.45, 2.4)
	self:style(id, "transform", string.format("translateX(%.1fpx) translateY(%.1fpx) scale(%.4f)",
		(w - DESIGN_W * s) / 2 + (bar.x + dx) * s, h - DESIGN_H * s + bar.foot * s, s))
end

-- One health bar: unit 0 is the player's, 1 to 3 the enemies'. nil hides it. Its height is its owner's greatest
-- health, to scale
function Ui:bar(unit, c, dt)
	local id = "hb" .. unit
	self:display(id, c ~= nil)
	if not c then
		return
	end
	local t = self.time
	local f = clamp(c.hp / c.maxHp, 0, 1)
	c.lag = c.lag > f and math.max(f, c.lag - dt * (t - c.hit > 0.35 and 0.8 or 0)) or f
	local mine = unit == 0
	local bar = mine and MINE_BAR or FOE_BAR
	local colour = (mine and f > 0.3) and P.text or P.rose
	local tall = math.min(TALLEST, c.maxHp * PER_HP)
	local block = tall / math.min(BLOCKS, c.maxHp / BLOCK_HP)
	self:part(id .. "track", bar.wide, 0, tall, P.steel .. "60")
	self:part(id .. "lag", bar.wide, 0, tall * c.lag, P.dim)
	self:part(id .. "fill", bar.wide, 0, tall * f, colour)
	self:cuts(id, bar.wide, tall, block, BLOCKS)
	self:text(id .. "word", (c.name or ""):upper())
	-- the slab is trimmed to the name (which has no width until it has been laid out), and kept on the screen
	local word = self:element(id .. "word").offset_width
	local wide = int(word > 0 and word + 44 or 120)
	local shift = mine and math.max(0, wide / 2 + 12 - bar.x) or math.min(0, DESIGN_W - 24 - wide / 2 - bar.x)
	for _, part in ipairs({ "plate", "name" }) do
		self:style(id .. part, "width", wide .. "px")
		self:style(id .. part, "left", int(shift - wide / 2) .. "px")
	end
	self:style(id, "opacity", c.hp <= 0 and "0.4" or "1")
	-- cut in from its side; a blow knocks it in two hard steps
	local since = t - c.hit
	local away = 1 - easeOut((t - c.since) / POPS.panel)
	local knock = since < 0.05 and 14 or since < 0.1 and -7 or 0
	-- (enemies after the first stand to its left)
	local dx = mine and (-300 * away + knock) or (300 * away - knock - 90 * math.max(0, unit - 1))
	self:stand(id, bar, dx)
end

-- The ether meter: what it holds, of how much, and what the chosen skill costs
function Ui:setEther(ether, most, cost)
	self.etherData = self.etherData or { since = self.time }
	local e = self.etherData
	e.ether, e.most, e.cost = ether, most, cost
end

-- The meter answers a cast: "perfect", "good", "miss", or "short" of the ether for it
function Ui:cast(grade)
	self.casting = { grade = grade, at = self.time }
end

function Ui:ether(e)
	self:display("eth", e ~= nil)
	if not e then
		return
	end
	local bar = ETHER_BAR
	local block = bar.tall / e.most
	local age = self.casting and self.time - self.casting.at
	local grade = age and age < CAST and self.casting.grade
	local short = grade == "short" or grade == "miss"
	local flash = (grade == "perfect" and P.text) or (grade == "good" and ETHER_LIT)
	self:part("ethtrack", bar.wide, 0, bar.tall, short and (P.rose .. "90") or (P.steel .. "60"))
	self:part("ethfill", bar.wide, 0, block * e.ether, flash or ETHER)
	self:cuts("eth", bar.wide, bar.tall, block, 10)
	-- the chosen skill's cost: white once there is the ether for it
	local at = block * e.cost
	self:part("ethmark", bar.wide + 14, at - 2, at + 2,
		(e.ether >= e.cost and P.text) or (grade == "short" and P.rose) or P.dim)
	-- refused, it shakes
	local shake = short and ({ 9, -9, 6, -6, 3, -3 })[math.floor(age / CAST * 6) + 1] or 0
	local away = 1 - easeOut((self.time - e.since) / POPS.panel)
	-- how the cast was kept to the beat, over the meter: slammed in, then held. A refusal has no word
	local word = age and age < CAST_WORD and self.casting.grade
	local said = word and word ~= "short"
	self:display("ethword", said and true or false)
	if said then
		local left = 1 - clamp(age / 0.08, 0, 1)
		self:text("ethword", word:upper())
		self:style("ethword", "color", (word == "perfect" and ETHER_LIT) or (word == "good" and ETHER) or P.dim)
		self:style("ethword", "transform", string.format("translateY(%.1fpx) scale(%.3f)", -bar.tall - 46,
			1 + 0.5 * left * left))
		self:style("ethword", "opacity", string.format("%.2f", clamp((CAST_WORD - age) / 0.15, 0, 1)))
	end
	self:stand("eth", bar, shake - 300 * away)
end

function Ui:updateCombatants(dt)
	local shown = not self.resultData
	self:bar(0, shown and self.playerData or nil, dt)
	for i = 1, 3 do
		self:bar(i, shown and self.cards[i] or nil, dt)
	end
	self:ether(shown and self.etherData or nil)
end

-- The fight's layout -----------------------------------------------------

-- The swing of the beat (pulse.lua), about 1 on a beat and a little below 0 between;
-- the chosen command's diamond and banner bob with it
-- the module itself: the game holds it behind a guard (scripts/modules.lua), which passes on calls only
function Ui:real()
	return self
end

-- pulse: the swing of the beat, about 1 on a beat and a little below 0 between
function Ui:beat(pulse)
	self.pulse = pulse
end

-- Floating numbers ---------------------------------------------------------

local NUMBERS = {
	hit = { color = P.text },
	heal = { color = P.snare, sign = "+" },
}
-- how hard a blow was, by what it took: from that much, the number's size, seconds it stays, how far it slams
-- in from, and whether a slab stands behind it
local TIERS = {
	{ from = 0, size = 0.28, life = 0.55, slam = 0.25, lean = 0 },
	{ from = 9, size = 0.46, life = 0.75, slam = 0.5, lean = 0 },
	{ from = 18, size = 0.72, life = 1.0, slam = 0.9, lean = -6, slab = true },
	{ from = 35, size = 1.15, life = 1.3, slam = 1.6, lean = -10, slab = true, echo = true },
}
local SLAM = 0.08 -- seconds a number takes to arrive

function Ui:damage(amount, x, y, kind, mine)
	if not self.visible then
		return
	end
	local i = self.nextNumber
	self.nextNumber = i % 12 + 1
	-- a kind may be a style of the caller's own, of which only the colour counts: a number has no words, and
	-- its size goes by the amount
	local style = type(kind) == "table" and kind or NUMBERS[kind] or NUMBERS.hit
	local tier = 1
	for n = 2, #TIERS do
		if (tonumber(amount) or 0) >= TIERS[n].from then
			tier = n
		end
	end
	-- health got back is no blow
	if style.sign then
		tier = math.min(tier, 2)
	end
	local look = TIERS[tier]
	self.numbers[i] = { age = 0, x = x, y = y, look = look, side = noise(self.time * 13 + i) }
	local id = "d" .. i
	local words = (style.sign or "") .. (type(amount) == "number" and int(amount) or tostring(amount))
	self:text(id .. "num", words)
	self:text(id .. "back", words)
	self:style(id .. "num", "color", style.color)
	self:style(id .. "back", "color", style.color == P.rose and P.amber or P.rose)
	self:display(id .. "back", look.echo or false)
	self:display(id .. "bg", look.slab or false)
	self:style(id .. "bg", "border-bottom-color", style.color)
	self:display(id, true)
	-- a hard blow of the enemy's: the picture reddens, and its number stands off towards the middle, clear of
	-- the skills behind the fighter
	if look.slab and mine then
		self.numbers[i].aside = 130 * look.size
		self.hurt = math.max(self.hurt, look.echo and 0.75 or 0.4)
	end
	if look.echo then
		self.flash = math.max(self.flash, 0.5)
	end
end

function Ui:updateNumbers(dt)
	for i, n in pairs(self.numbers) do
		n.age = n.age + dt
		local id, look = "d" .. i, n.look
		if n.age > look.life then
			self.numbers[i] = nil
			self:display(id, false)
		else
			-- straight in and dead stop; the hard ones are knocked about once they have landed
			local left = 1 - clamp(n.age / SLAM, 0, 1)
			local size = look.size * (1 + look.slam * left * left * left)
			local since = n.age - SLAM
			local knock = look.slab and since > 0 and (since < 0.05 and 20 or since < 0.1 and -10) or 0
			-- only the light ones drift
			local rise = look.slab and 0 or -50 * easeOut(n.age / look.life)
			self:style(id, "opacity", string.format("%.2f", clamp((look.life - n.age) / 0.12, 0, 1)))
			self:style(id .. "back", "transform", string.format("translateX(%.0fpx) translateY(14px)",
				since < 0.1 and 36 or 20))
			self:place(id, n.x, n.y, 360, 200, 0.5, 0.5, n.side * 40 + (n.aside or 0) + knock, rise, look.lean, size)
		end
	end
end

-- Banners ------------------------------------------------------------------

-- #s1..#s3 are set this much smaller in ui/build.py than they look: at their full size the glyphs
-- took a long stall to rasterise, and the group is drawn at half its design size or less anyway
local SPLASH_TEXT = 2
-- The calls which burst out of the enemy, small, where it stands (self.callAt, set by battle/view.lua:
-- screen fractions, and size by the distance). The others keep their places at the edges
local BURSTS = { ambush = true, spotted = true }
local BURST, SHARDS = 0.2, 8

local SPLASH = {
	ambush = { band = P.rose, seconds = 1.5, big = true },
	spotted = { band = P.rose, seconds = 1.5, big = true },
	boss = { band = P.rose, seconds = 1.8, big = true, flash = 0.5 },
	level = { band = P.amber, seconds = 1.2, big = true },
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
	self:style("s3", "color", P.text)
	self:display("sburst", false)
	local banded = not burst and style.big or false
	self:display("stex", not burst and style.big or false)
	self:display("sslash", not burst and style.big or false)
	self:display("sband1", banded)
	self:display("sband2", banded)
	self:display("sg1", not burst)
	self:display("sg2", not burst)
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
	local takes = POPS.banner
	local enter = Ease.bang(age / takes, OUTSIDE) -- the bands, which come from off the screen
	local stamp = Ease.bang(age / takes) -- the words, which come from large
	local leave = clamp((age - (style.seconds - 0.2)) / 0.2, 0, 1)
	local tick = math.floor(t * 24)
	local glitch = (age < 0.25 or leave > 0) and 1 or 0.15
	local fit = math.min(1, 13 / math.max(d.length, 1))
	-- a burst's words grow with the burst itself
	local size = fit * (d.burst and 1 or 1 + 1.6 * (1 - stamp))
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
	-- DODGE and the like at the right
	elseif style.big then
		self:place("splash", 0.5, 0.17, 1600, 900, 0.5, 0.5, 0, 0, -3, 0.5)
	else
		self:place("splash", 0.82, 0.34, 1600, 900, 0.5, 0.5, 0, 0, -7, 0.36)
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
	self.splashData = nil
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
	self:updateNumbers(dt)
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
