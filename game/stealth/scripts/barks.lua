-- Says the lines of barks.lua: from what the wardens are doing while you explore, as scraps beside whoever
-- shouts them (ui/scraps.lua), and from the events of a fight, on a strip at the bottom of the screen
-- (ui/subtitle.lua). It only watches, and nothing waits for it:
-- nothing in wardens.lua, view.lua or rally_rules.lua knows.
local Lines = dofile("game/stealth/barks.lua")
local Data = dofile("game/stealth/battle/data.lua")

local Scraps = dofile("game/stealth/ui/scraps.lua")
local Subtitle = dofile("game/stealth/ui/subtitle.lua")

-- Seconds a line stays up: longer the longer it is
local function upTime(line)
	return 2.0 + #line * 0.06
end

local AGAIN = 4.0 -- seconds before the same warden speaks again, unless it has just seen you
local LOW = 0.35

local Barks = {}
Barks.__index = Barks

function Barks.create(hud, sfx, alertAt)
	return setmetatable({ scraps = Scraps.create(hud), strip = Subtitle.create(hud), sfx = sfx, alertAt = alertAt,
		left = 0, turn = {}, wardens = {} }, Barks)
end

-- where: a function giving the speaker's head and what to keep clear of (ui/scraps.lua); nil in a fight,
-- where the line goes on the strip. delay: seconds until it is said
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
	self.strip:hide()
end

function Barks:update(dt)
	local queued = self.queued
	if queued then
		queued.wait = queued.wait - dt
		if queued.wait <= 0 then
			self.queued = nil
			self.left = upTime(queued.line)
			if queued.where then
				self.strip:hide()
				self.scraps:show(queued.name, queued.line, queued.where)
			else
				self.scraps:hide()
				self.strip:show(queued.name, queued.line)
			end
			self.sfx:play("dialogue_speaker", { volume = 0.6 })
		end
	elseif self.left > 0 then
		self.left = self.left - dt
		if self.left <= 0 then
			self.scraps:hide()
			self.strip:hide()
		end
	end
	self.scraps:update(dt)
	self.strip:update(dt)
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

-- Watches one fight: wraps the view's event handler
function Barks:watch(view, chapter, enemy)
	self:clear()
	self.wardens = {}
	local hurt, parries = false, 0
	local handle = view.handle
	view.handle = function(v, event)
		local kind = event.type
		if kind == "intro" then
			self:say(chapter, enemy, "opening", nil, 0.9)
		elseif kind == "parried" then
			parries = parries + 1
			-- the first, then every tenth, so it stays a shock
			if parries % 10 == 1 then
				self:say(chapter, enemy, "parried", nil, 0.25)
			end
		elseif kind == "damage" and event.target ~= "player" and not hurt then
			local foe = v.battle.enemies[1]
			if foe.hp > 0 and foe.hp <= foe.maxHp * LOW then
				hurt = true
				self:say(chapter, enemy, "low", nil, 0.4)
			end
		elseif kind == "defeat" then
			self:say(chapter, enemy, "defeat", nil, 0.4)
		end
		return handle(v, event)
	end
end

return Barks
