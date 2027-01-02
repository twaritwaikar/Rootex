-- Sound effects and music. The audio entities come from tools/audio_entities.py.
--
--   local Sfx = dofile("game/stealth/battle/sfx.lua")
--   local sfx = Sfx.create(rootEntity)      -- the level root's entity
--   sfx:play(name, { volume = 0..2 })       -- overlaps with itself and with other sounds; a sound with
--                                           -- several variants picks one at random
--   sfx:key(key, level, file)               -- a parry's sound ("parry", or "connect" at the enemy's end) tuned to
--                                           -- the song `file`, growing with the hype level; false without one
--   sfx:hurt(name, amount, maxHp)           -- a cry as big as the damage is to whoever took it
--   sfx:loop(name, on)                      -- starts or stops a looping sound ("chasing")
--   sfx:cheer(level)                        -- the hero's cry at a hype level, cutting off the one before;
--                                           -- false where its clip is not on this machine
--   sfx:songLevel()                         -- what the fight's song is multiplied by, to be heard under a cheer
--   sfx:music("explore"|"victory"|"victory_boss"|"none")   -- cross-fades; a fight plays its own song
--   sfx:update(dt, paused)                  -- every frame, real (unscaled) seconds; paused holds a cheer
--   sfx:track()                             -- the MusicComponent playing, or nil
--   sfx:footsteps(steps, moving, running) -- optional: a step as the feet of the player come down
local Sfx = {}
Sfx.__index = Sfx

local Settings = dofile("game/stealth/scripts/settings.lua")

-- Volume of each sound. Keep in step with VOICES in tools/audio_entities.py.
local VOLUME = {
	ui_move = 0.8, ui_select = 0.8, ui_back = 0.8, menu_select = 0.8, dialogue_tick = 0.45, dialogue_next = 0.7,
	dialogue_speaker = 0.8, swing = 0.8, enemy_heavy = 0.9, hit_light = 0.85, hit_heavy = 0.9, crit = 0.95,
	["break"] = 1.0, parry = 0.9, dodge = 0.9, perfect = 0.8, missed = 0.8, spell = 0.85, snuff = 0.85,
	blast_shadow = 0.9, blast_blood = 0.9, heal = 0.8, eclipse = 1.0, stone_slam = 1.0, ward_blast = 0.9,
	magic_bolt = 0.8, beam_blast = 0.9, starfall = 0.85, hurt = 0.9, hurt_apprentice = 0.85, hurt_warden = 0.85,
	hurt_caster = 0.85, hurt_ward = 0.9, hurt_balthazar = 0.85, hurt_ysolde = 0.85, hurt_tamsin = 0.85, body_fall = 0.9, ambush = 0.95, alert = 0.8,
	detected = 0.8, chasing = 0.6, caught = 0.9, footstep = 0.55, footstep_run = 0.55,
	attack_light = 0.8, attack_heavy = 0.9, spell_cast = 0.75, sleep = 0.8, victory = 0.9, defeat = 0.9, chain = 0.85, iron = 0.9,
}
-- The hero's cheers, one to each hype level (tools/install_cheers.py). The voice is a cloned one and stays on
-- this machine: no scene names these files, as a scene naming a missing one would not load
local CHEER = "game/assets/sfx/cheer_%d.wav"
local CHEER_VOLUME = { 1.0, 1.0, 1.0, 1.0, 1.0, 1.0, 1.0, 1.0 }
-- The fight's song under a cheer, and how long a stream is kept past its clip, to be heard out
local CHEER_DUCK, CHEER_TAIL = 0.65, 0.15
-- A key sound's. Keep in step with KEY_VOLUME in tools/audio_entities.py
local KEY_VOLUME = 0.85
-- A hit starts a little under KEY_VOLUME and grows to it with the hype level, with a low boom coming in
-- beneath it; the music dips under it for a moment, so that the hit cuts through
local KEY_LOW, HYPE_TOP = 0.86, 8
local DIP, DIP_SECONDS = 0.65, 0.09
-- Seconds for which a big sound pushes the music down
local DUCK = {
	["break"] = 0.6, crit = 0.4, parry = 0.25, eclipse = 1.8, ambush = 0.8, caught = 1.2,
	victory = 2.2, defeat = 2.8,
}
local TRACKS = {
	-- volume, seconds to fade in
	explore = { 0.75, 1.2 },
	-- the jingles come in at once: the victory sequence is timed to them
	victory = { 0.6, 0.05 },
	victory_boss = { 0.6, 0.05 },
}
local FADE_OUT = 0.6
-- A cry grows with the share of the victim's health which the blow took: from CHIP or less (quietest,
-- softest variant) to HEAVY or more (loudest, biggest). The root lifts the middle, or bosses, whose
-- health is large, would only ever whimper
local CHIP, HEAVY = 0.02, 0.30
local CRY_QUIET, CRY_LOUD = 0.45, 1.1

function Sfx.create(rootEntity)
	local self = setmetatable({ voices = {}, tracks = {}, cheers = {}, current = "none", duck = 0, level = 1,
		song = 1, step = 0 }, Sfx)
	self:loadCheers()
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
			self.voices[sound] = self.voices[sound] or {}
			table.insert(self.voices[sound], child.entity.shortMusic)
		elseif track and TRACKS[track] then
			self.tracks[track] = { component = child.entity.music, volume = 0, playing = false }
		end
	end
	return self
end

-- Each cheer is a stream of its own (RTX.LayeredAudio, which takes 16 bit stereo), loaded only where its file is
function Sfx:loadCheers()
	for level = 1, #CHEER_VOLUME do
		local path = CHEER:format(level)
		local file = RTX.LayeredAudio and io.open(path, "rb")
		if file then
			file:close()
			local audio = RTX.LayeredAudio.new()
			if audio:load({ path }) then
				self.cheers[level] = { audio = audio, length = RTX.ResourceLoader.CreateAudio(path):getDuration() }
			end
		end
	end
end

function Sfx:cheer(level)
	local cheer = self.cheers[level]
	if not cheer then
		return false
	end
	if self.cheering then
		self.cheering.audio:stop()
	end
	self.cheering, self.cheerLeft = cheer, cheer.length + CHEER_TAIL
	cheer.audio:stop()
	cheer.audio:schedule(0, 0, cheer.length, { 1 })
	cheer.audio:setMaster(CHEER_VOLUME[level] * Settings.gain("sfx"))
	cheer.audio:play()
	print("Sfx: cheer " .. level)
	return true
end

function Sfx:songLevel()
	return self.song
end

-- 0 (a scratch) to 1 (a heavy blow)
function Sfx.weight(amount, maxHp)
	local share = amount / math.max(maxHp, 1)
	return math.sqrt(math.max(0, math.min(1, (share - CHIP) / (HEAVY - CHIP))))
end

function Sfx:hurt(name, amount, maxHp)
	local voices = self.voices[name]
	if not voices or amount <= 0 then
		return false
	end
	local weight = Sfx.weight(amount, maxHp)
	-- The voices run from the softest variant to the biggest; a little chance keeps repeats apart
	local index = math.floor(1.5 + weight * (#voices - 1) + (math.random() - 0.5) * 0.8)
	index = math.max(1, math.min(#voices, index))
	local voice = voices[index]
	voice:setVolume(VOLUME[name] * (CRY_QUIET + (CRY_LOUD - CRY_QUIET) * weight) * Settings.gain("sfx"))
	voice:play()
	return true
end

function Sfx:play(name, opts)
	local voices = self.voices[name]
	if not voices then
		return false
	end
	-- Any voice but the last one, so that variants come in no fixed order and none twice running
	local index = #voices > 1 and math.random(#voices - 1) or 1
	if voices.last and index >= voices.last then
		index = index % #voices + 1
	end
	voices.last = index
	local voice = voices[index]
	voice:setVolume(VOLUME[name] * (opts and opts.volume or 1) * Settings.gain("sfx"))
	-- Playing a source which is already playing restarts it
	voice:play()
	self.duck = math.max(self.duck, DUCK[name] or 0)
	return true
end

-- The voices "key_<track>_<key>" come from audio_entities.py, for the takes installed by gen_rhythm_sfx.py
-- file: the track whose keys these are, where the music playing is not a track of the game's own
function Sfx:key(key, level, file)
	local heat = math.max(0, math.min(1, ((level or 1) - 1) / (HYPE_TOP - 1)))
	local track = not file and self:track()
	file = file or (track and track:getAudioPath():gsub("\\", "/"):match("([^/]+)%.%w+$"))
	local voices = file and self.voices["key_" .. file .. "_" .. key]
	if not voices then
		return false
	end
	voices.last = (voices.last or 0) % #voices + 1
	local voice = voices[voices.last]
	-- in a roll the tail of the key before is turned down, so that each one is heard apart
	local now = os.clock()
	if self.struck and self.struck ~= voice and now - self.struckAt < 0.22 then
		self.struck:setVolume(KEY_VOLUME * 0.25 * Settings.gain("sfx"))
	end
	self.struck, self.struckAt = voice, now
	voice:setVolume(KEY_VOLUME * (KEY_LOW + (1 - KEY_LOW) * heat) * Settings.gain("sfx"))
	voice:play()
	local boom = heat > 0 and self.voices["key_" .. file .. "_boom"]
	if boom then
		boom.last = (boom.last or 0) % #boom + 1
		boom[boom.last]:setVolume(KEY_VOLUME * heat * Settings.gain("sfx"))
		boom[boom.last]:play()
	end
	-- at once, not with the next frame's update
	self.dip = DIP_SECONDS
	local playing = self.tracks[self.current]
	if playing and playing.playing then
		playing.component:setVolume(playing.volume * math.min(self.level, DIP) * Settings.gain("music"))
	end
	return true
end

function Sfx:music(name)
	-- a track which is not on this machine is silence: what was playing still fades out
	self.current = name
	local track = self.tracks[name]
	if track and not track.playing then
		track.volume = 0
		track.component:setVolume(0)
		track.component:play()
		track.playing = true
	end
end

-- The component of the music playing now, for its playback position (battle/victory.lua)
function Sfx:track()
	local track = self.tracks[self.current]
	return track and track.component
end

function Sfx:update(dt, paused)
	self.duck = math.max(self.duck - dt, 0)
	-- Down quickly, back up slowly
	local wanted = self.duck > 0 and 0.45 or 1
	local rate = wanted < self.level and 8 or 1.2
	self.level = self.level + math.max(-rate * dt, math.min(rate * dt, wanted - self.level))
	if self.cheering then
		-- the pause menu holds a cheer where it is, as it does the fight's song
		self.cheering.audio:setHeld(paused or false)
		self.cheerLeft = self.cheerLeft - (paused and 0 or dt)
		if self.cheerLeft > 0 then
			self.cheering.audio:keepAlive()
		else
			self.cheering.audio:stop()
			self.cheering = nil
		end
	end
	-- the song dips and comes back as the other music does
	local under = self.cheering and self.cheerLeft > CHEER_TAIL and CHEER_DUCK or 1
	local pace = under < self.song and 8 or 1.2
	self.song = self.song + math.max(-pace * dt, math.min(pace * dt, under - self.song))
	self.dip = math.max((self.dip or 0) - dt, 0)
	-- held, then let back over as long again
	local dipped = 1 - (1 - DIP) * math.min(1, 2 * self.dip / DIP_SECONDS)
	local music = math.min(self.level, dipped)

	for name, track in pairs(self.tracks) do
		if track.playing then
			local full, fadeIn = TRACKS[name][1], TRACKS[name][2]
			if name == self.current then
				track.volume = math.min(track.volume + full * dt / fadeIn, full)
			else
				track.volume = math.max(track.volume - full * dt / FADE_OUT, 0)
			end
			track.component:setVolume(track.volume * music * Settings.gain("music"))
			if track.volume == 0 and name ~= self.current then
				track.component:stop()
				track.playing = false
			end
		end
	end
end

function Sfx:loop(name, on)
	local voices = self.voices[name]
	self.looping = self.looping or {}
	if not voices or (self.looping[name] or false) == on then
		return
	end
	self.looping[name] = on
	if on then
		voices[1]:setVolume(VOLUME[name] * Settings.gain("sfx"))
		voices[1]:play()
	else
		voices[1]:stop()
	end
end

-- steps: the model's getStepCount()
function Sfx:footsteps(steps, moving, running)
	if moving and self.steps and steps > self.steps then
		if running then
			self:play("footstep_run", { volume = 1.3 })
		else
			self:play("footstep", { volume = 0.8 })
		end
	end
	self.steps = steps
end

return Sfx
