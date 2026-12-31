-- Test script for tools/testing/slices.py. Plays one slice and logs what happened, with os.clock times.
local SLICE = os.getenv("RTX_SLICE")
local MIX = os.getenv("RTX_SLICE_MIX") or "all"
local out = io.open(os.getenv("RTX_SLICE_LOG"), "w")
local function note(...)
	out:write(string.format("%.3f ", os.clock()) .. table.concat({ ... }, " ") .. "\n")
	out:flush()
end

local seen, hooked = {}, {}
local last, quietUntil, t, acted, pressed, state = nil, 0, 0, 0, {}, ""
local goalFile = os.getenv("RTX_SLICE_GOAL")
local goal = goalFile and dofile(goalFile).goal

local function once(name)
	if not seen[name] then
		seen[name] = true
		note("goal", name)
	end
end

local function hook(sfx)
	if not sfx or hooked[sfx] then return end
	hooked[sfx] = true
	local play, music = sfx.play, sfx.music
	sfx.play = function(self, name, opts)
		note("sound", name)
		return play(self, name, opts)
	end
	sfx.music = function(self, name)
		if name ~= self.current then note("music", name) end
		return music(self, name)
	end
	-- a note's own sound does not go through play
	local key = sfx.key
	sfx.key = function(self, name)
		local heard = key(self, name)
		if heard then note("sound", "key_" .. name) end
		return heard
	end
	-- What the scene started before the hooks were in
	note("music", sfx.current)
end

-- The input of each key a note may ask for
local KEYS = { left = "RaidLeft", up = "RaidForward", down = "RaidBack", right = "RaidRight" }

local function press(owner, name)
	owner.injected[name] = true
	note("input", name)
end

local function click()
	RTX.InjectMouseClick()
	note("input", "LeftClick")
end

local function fight(d, dt)
	local v = d.battleView
	local b = v.battle
	if b.phase == "command" then
		acted = acted + dt
		if acted > 2.0 then
			local pick = 1
			for i, o in ipairs(b:options()) do
				if o.enabled and (o.id == "umbral_fang" or o.id == "eclipse") then pick = i end
			end
			press(d, "RaidChoice" .. pick)
			acted = 0
		end
	elseif b.phase == "player" and b.action then
		for _, n in ipairs(b.action.notes) do
			if not n.grade and not pressed[n] and b.clock >= n.time - 0.02 then
				pressed[n] = true
				if n.key == "parry" then
					click()
				else
					press(d, KEYS[n.key])
				end
			end
		end
	elseif b.phase == "enemy" and b.attack then
		for i, n in ipairs(b.attack.notes) do
			-- the first parried early, which only gets clear, the rest on the beat; with the mouse, as played
			if not n.grade and not pressed[n] and b.clock >= n.time - (i == 1 and 0.11 or 0.02) then
				pressed[n] = true
				click()
			end
		end
	end
end

local step, stepAt = 0, 0
local function raid(d, dt)
	if d.state ~= state then
		state = d.state
		note("state", state)
		stepAt = t
	end
	if SLICE ~= "boot" and d.state == "intro" and t - stepAt > 1.5 then press(d, "RaidConfirm") stepAt = t end
	if SLICE == "boot" then
		if d.state == "intro" or d.state == "play" then once("level") end
		return
	end
	if d.state == "battle" then
		once("battle")
		-- a regular fight loops a section of its track: slices.py looks for it there
		local part = d.battleView and d.battleView.sfx:section()
		if part then
			if not seen.sectionLogged then
				seen.sectionLogged = true
				note("section", part[1] .. ":" .. part[2])
			end
		end
		fight(d, dt)
	elseif d.state == "play" then
		if seen.battle then once("battle_over") end
		if t - stepAt < 2.5 then return end
		local w = d.wardens[1]
		if not w.asleep and not seen.battle then
			local fx, fz = -math.sin(w.yaw), -math.cos(w.yaw)
			d.player.x, d.player.z, d.player.yaw = w.x - fx * 1.2, w.z - fz * 1.2, w.yaw
			press(d, "RaidStrike")
			once("strike")
			stepAt = t
		elseif SLICE == "chapter" and goal then
			for _, other in ipairs(d.wardens) do other.asleep = true end
			d.player.x, d.player.z = goal[1], goal[2]
		end
	elseif d.state ~= "intro" and seen.battle_over then
		-- the chapter slice ends here: dialogue and story are left alone
		once("goal_reached")
	end
end

function update(deltaMilliseconds)
	local dt = deltaMilliseconds / 1000
	t = t + dt
	local now = os.clock()
	local director = RaidOpening or RaidMenu or RaidDirector
	if director ~= seen.director then
		seen.director, quietUntil = director, now + 3
		note("scene", director == RaidOpening and "opening" or director == RaidMenu and "menu" or "level")
		stepAt, state = t, ""
	end
	-- Frame time, leaving out the seconds after a scene loads
	if last and now > quietUntil then note("frame", string.format("%.1f", (now - last) * 1000)) end
	last = now
	if RaidSettings then
		if MIX == "sfx" then RaidSettings.music = 0 end
		if MIX == "music" then RaidSettings.sfx = 0 end
	end
	if not director then return end
	hook(director.sfx)
	if director == RaidOpening then
		once("opening")
		if t - stepAt > 12 then director:leave() end
	elseif director == RaidMenu then
		once("menu")
		if director.page == "new" then
			-- New Game asks which slot; a test run's are all empty
			director:accept(1)
		elseif t - stepAt > 6 then
			for i, row in ipairs(director.items) do
				if tostring(row.label or row.text or ""):lower():find("new") then director:accept(i) end
			end
			stepAt = t
		end
	elseif director.state then
		raid(director, dt)
	end
end
