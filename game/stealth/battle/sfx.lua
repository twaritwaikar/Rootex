-- Sound effects and music. The audio entities come from tools/audio_entities.py.
--
--   local Sfx = dofile("game/stealth/battle/sfx.lua")
--   local sfx = Sfx.create(rootEntity)      -- the level root's entity
--   sfx:play(name, { volume = 0..2 })       -- overlaps with itself and with other sounds
--   sfx:music("explore"|"battle"|"boss"|"victory"|"none")   -- cross-fades
--   sfx:update(dt)                          -- every frame, real (unscaled) seconds
--   sfx:footsteps(dt, moving, running)      -- optional: paces "footstep" while exploring
local Sfx = {}
Sfx.__index = Sfx

local Settings = dofile("game/stealth/scripts/settings.lua")

-- Volume of each sound. Keep in step with VOICES in tools/audio_entities.py.
local VOLUME = {
	ui_move = 0.8, ui_select = 0.8, ui_back = 0.8, dialogue_tick = 0.45, dialogue_next = 0.7, dialogue_speaker = 0.8, swing = 0.8, hit_light = 0.85, hit_heavy = 0.9,
	crit = 0.95, ["break"] = 1.0, parry = 0.9, dodge = 0.9, perfect = 0.8, hurt = 0.9, spell = 0.85,
	snuff = 0.85, heal = 0.8, eclipse = 1.0, ambush = 0.95, alert = 0.8, caught = 0.9, footstep = 0.55,
	sleep = 0.8, victory = 0.9, defeat = 0.9, chain = 0.85, iron = 0.9,
}
-- Seconds for which a big sound pushes the music down
local DUCK = {
	["break"] = 0.6, crit = 0.4, parry = 0.25, eclipse = 1.8, ambush = 0.8, caught = 1.2,
	victory = 2.2, defeat = 2.8,
}
local TRACKS = {
	-- volume, seconds to fade in
	explore = { 0.75, 1.2 },
	battle = { 0.45, 0.05 },
	boss = { 0.45, 0.05 },
	victory = { 0.45, 0.3 },
}
local FADE_OUT = 0.6
local STEP_SECONDS = { walk = 0.5, run = 0.31 }

function Sfx.create(rootEntity)
	local self = setmetatable({ voices = {}, tracks = {}, current = "none", duck = 0, level = 1, step = 0 }, Sfx)
	local group
	for _, child in pairs(rootEntity:getScene().children) do
		if child.name == "Audio" then
			group = child
		end
	end
	if not group then
		print("Sfx: this level has no Audio entities, staying silent")
		return self
	end
	for _, child in pairs(group.children) do
		local sound = child.name:match("^Sfx_(.-)_%d+$")
		local track = child.name:match("^Music_(.+)$")
		if sound then
			self.voices[sound] = self.voices[sound] or { next = 1 }
			table.insert(self.voices[sound], child.entity.shortMusic)
		elseif track and TRACKS[track] then
			self.tracks[track] = { component = child.entity.music, volume = 0, playing = false }
		end
	end
	return self
end

function Sfx:play(name, opts)
	local voices = self.voices[name]
	if not voices then
		return false
	end
	-- Round robin, which also walks through the variants of a sound
	local voice = voices[voices.next]
	voices.next = voices.next % #voices + 1
	voice:setVolume(VOLUME[name] * (opts and opts.volume or 1) * Settings.gain("sfx"))
	-- Playing a source which is already playing restarts it
	voice:play()
	self.duck = math.max(self.duck, DUCK[name] or 0)
	return true
end

function Sfx:music(name)
	if name ~= "none" and not self.tracks[name] then
		return
	end
	self.current = name
	local track = self.tracks[name]
	if track and not track.playing then
		track.volume = 0
		track.component:setVolume(0)
		track.component:play()
		track.playing = true
	end
end

function Sfx:update(dt)
	self.duck = math.max(self.duck - dt, 0)
	-- Down quickly, back up slowly
	local wanted = self.duck > 0 and 0.45 or 1
	local rate = wanted < self.level and 8 or 1.2
	self.level = self.level + math.max(-rate * dt, math.min(rate * dt, wanted - self.level))

	for name, track in pairs(self.tracks) do
		if track.playing then
			local full, fadeIn = TRACKS[name][1], TRACKS[name][2]
			if name == self.current then
				track.volume = math.min(track.volume + full * dt / fadeIn, full)
			else
				track.volume = math.max(track.volume - full * dt / FADE_OUT, 0)
			end
			track.component:setVolume(track.volume * self.level * Settings.gain("music"))
			if track.volume == 0 and name ~= self.current then
				track.component:stop()
				track.playing = false
			end
		end
	end
end

function Sfx:footsteps(dt, moving, running)
	if not moving then
		-- The first step comes shortly after setting off
		self.step = 0.12
		return
	end
	self.step = self.step - dt
	if self.step <= 0 then
		self.step = STEP_SECONDS[running and "run" or "walk"]
		self:play("footstep", { volume = running and 1.3 or 0.8 })
	end
end

return Sfx
