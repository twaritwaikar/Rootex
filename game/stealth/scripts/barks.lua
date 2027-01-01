-- Says the lines of barks.lua as scraps beside whoever shouts them (ui/scraps.lua): from what the wardens
-- are doing while you explore, and from the events of a fight. It only watches, and nothing waits for it:
-- nothing in wardens.lua, view.lua or rules.lua knows.
local Lines = dofile("game/stealth/barks.lua")
local Data = dofile("game/stealth/battle/data.lua")

local Scraps = dofile("game/stealth/ui/scraps.lua")

-- Seconds a line stays up: longer the longer it is
local function upTime(line)
	return 2.0 + #line * 0.06
end

local AGAIN = 4.0 -- seconds before the same warden speaks again, unless it has just seen you
local LOW = 0.35

local Barks = {}
Barks.__index = Barks

function Barks.create(hud, sfx, alertAt)
	return setmetatable({ scraps = Scraps.create(hud), sfx = sfx, alertAt = alertAt, left = 0, turn = {}, wardens = {} },
		Barks)
end

-- where: a function giving the speaker's head and what to keep clear of (ui/scraps.lua). delay: seconds
-- until it is said
function Barks:say(chapter, enemy, moment, where, delay)
	local override = Lines.chapters[chapter] and Lines.chapters[chapter][enemy]
	local lines = (override or Lines[enemy] or {})[moment]
	if not lines then
		return false
	end
	local key = enemy .. "." .. moment
	self.turn[key] = (self.turn[key] or math.random(#lines)) % #lines + 1
	self.queued = { name = Data.enemies[enemy].name, line = lines[self.turn[key]], wait = delay or 0, where = where }
	return true
end

function Barks:clear()
	self.queued, self.left = nil, 0
	self.scraps:hide()
end

function Barks:update(dt)
	local queued = self.queued
	if queued then
		queued.wait = queued.wait - dt
		if queued.wait <= 0 then
			self.queued = nil
			self.left = upTime(queued.line)
			self.scraps:show(queued.name, queued.line, queued.where)
			self.sfx:play("dialogue_speaker", { volume = 0.6 })
		end
	elseif self.left > 0 then
		self.left = self.left - dt
		if self.left <= 0 then
			self.scraps:hide()
		end
	end
	self.scraps:update(dt)
end

-- Called every frame of exploration. enemies: the chapter's list of enemy ids, in warden order.
function Barks:explore(chapter, enemies, wardens, dt)
	for i, warden in ipairs(wardens) do
		local seen = self.wardens[i]
		if not seen then
			seen = { state = "calm", quiet = 0 }
			self.wardens[i] = seen
		end
		seen.quiet = seen.quiet - dt
		local state = "calm"
		if warden.asleep then
			state = "asleep"
		elseif warden.chasing then
			state = (warden.lost or 0) > 1.2 and "lost" or "chase"
		elseif warden.suspicion >= self.alertAt and warden.lastX then
			state = "suspicious"
		end
		local was = seen.state
		seen.state = state
		local moment
		if state == "chase" and was ~= "chase" and was ~= "lost" then
			moment = "alerted"
		elseif state == "suspicious" and was == "calm" then
			moment = "suspicious"
		elseif (state == "lost" and was == "chase") or (state == "calm" and (was == "suspicious" or was == "chase")) then
			moment = "searching"
		end
		if moment and (moment == "alerted" or seen.quiet <= 0) then
			local enemy = enemies[(i - 1) % #enemies + 1]
			local function where()
				-- the hero is followed in the middle; the goal hangs top right, the keys along the bottom
				return { warden.x, 2.1, warden.z }, { { 0.38, 0.34, 0.62, 1 }, { 0.6, 0, 1, 0.17 }, { 0, 0.92, 0.6, 1 } }
			end
			if self:say(chapter, enemy, moment, where) then
				seen.quiet = AGAIN
			end
		end
	end
end

-- In a fight: the enemy's head, and the screen rectangles (left, top, right, bottom as fractions) which a
-- scrap stays off: the controls, both cards, the strings, the commands, the hype
-- meter and the player
function Barks.inFight(view)
	local foe, hero = view.foe, view.hero
	local size = rmlui.contexts["default"].dimensions
	local s = math.max(0.45, math.min(1.6, math.min(size.x / 1600, size.y / 900) * 1.06)) -- as battle/ui.lua
	local keep = {
		{ 0, 0, 1, 0.06 },
		-- the enemy's card, bottom right
		{ 1 - 430 * s / size.x, 1 - 220 * s / size.y, 1, 1 },
		{ 0, 1 - 260 * s / size.y, 620 * s / size.x, 1 },
		{ 0.28, 0.34, 0.72, 0.66 },
	}
	if not view.show then
		-- the hype meter, top right, which grows with the screen further than the panels (hype_view.lua)
		local h = math.max(0.45, math.min(2.6, math.min(size.x / 1600, size.y / 900) * 1.06))
		keep[#keep + 1] = { 1 - 480 * h / size.x, 0, 1, 180 * h / size.y }
	end
	if view.menuOpen and not view.picked and view.battle.phase == "command" then
		keep[#keep + 1] = { 0.34, 0.2, 0.8, 0.95 }
	end
	if view.duel and not view.show then
		-- the instrument duel's step strip, the move's card on the left (battle/duel_view.lua) and its lane
		keep[#keep + 1] = { 0.3, 0, 0.7, 0.12 }
		keep[#keep + 1] = { 0, 0.18, 0.3, 0.42 }
		keep[#keep + 1] = { 0.3, 0.68, 0.75, 1 }
	end
	if view.rally and not view.show then
		-- the rally fight's counter, skills and lanes (battle/rally_view.lua)
		keep[#keep + 1] = { 0.3, 0.08, 0.7, 0.2 }
		keep[#keep + 1] = { 0.08, 0.5, 0.92, 0.92 }
	end
	if view.ether and not view.show then
		-- the ether fight's heading, skills and lanes (battle/ether_view.lua)
		keep[#keep + 1] = { 0.25, 0, 0.75, 0.16 }
		keep[#keep + 1] = { 0, 0.18, 0.24, 0.52 }
		keep[#keep + 1] = { 0.25, 0.76, 1, 1 }
	end
	if view.show then
		-- the result, down the left of the victory dance
		keep[#keep + 1] = { 0, 0, 0.4, 1 }
	end
	if RTX.VFX then
		local u, top = RTX.VFX.Project(hero.x + hero.ox, hero.y + 1.75, hero.z + hero.oz)
		local _, feet = RTX.VFX.Project(hero.x + hero.ox, hero.y, hero.z + hero.oz)
		if u and top and feet then
			local half = math.abs(feet - top) * 0.22 * size.y / size.x
			keep[#keep + 1] = { u - half, top, u + half, feet }
		end
	end
	return { foe.x + foe.ox, foe.y + view.foeHeight + 0.1, foe.z + foe.oz }, keep
end

-- Watches one fight: wraps the view's event handler
function Barks:watch(view, chapter, enemy)
	self:clear()
	self.wardens = {}
	local hurt, parries = false, 0
	local where = function()
		return Barks.inFight(view)
	end
	local handle = view.handle
	view.handle = function(v, event)
		local kind = event.type
		if kind == "intro" then
			self:say(chapter, enemy, "opening", where, 0.9)
		elseif kind == "parry" then
			parries = parries + 1
			-- the first, then every third, so it stays a shock
			if parries % 3 == 1 then
				self:say(chapter, enemy, "parried", where, 0.25)
			end
		elseif kind == "damage" and event.target ~= "player" and not hurt then
			local foe = v.battle.enemies[1]
			if foe.hp > 0 and foe.hp <= foe.maxHp * LOW then
				hurt = true
				self:say(chapter, enemy, "low", where, 0.4)
			end
		elseif kind == "defeat" then
			self:say(chapter, enemy, "defeat", where, 0.4)
		end
		return handle(v, event)
	end
end

return Barks
