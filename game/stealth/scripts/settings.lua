-- The player's volume settings and the boss entrances they have seen, shared by all save slots and
-- kept in settings.cfg beside them (save.lua). One table per run: dofile it anywhere to get the same one.
if RaidSettings then
	return RaidSettings
end

local Save = dofile("game/stealth/scripts/save.lua")

-- look: how fast the arrows and the right stick turn the camera; mouse: how far the mouse does. 50 the middle
local Settings = { master = 100, music = 100, sfx = 100, look = 50, mouse = 50 }
RaidSettings = Settings

-- intros: which chapters' boss entrances have been seen, one bit each
local KEYS = { "master", "music", "sfx", "look", "mouse", "intros" }

-- until there is a settings.cfg, the save.lua of earlier versions has them
local text = Save.read_file(Save.path("settings.cfg")) or Save.read_file(Save.legacy)
-- only "name = number" lines, so nothing in the file is ever run
for name, value in (text or ""):gmatch("(%a+)%s*=%s*(%d+)") do
	for _, key in ipairs(KEYS) do
		if key == name then
			Settings[key] = tonumber(value)
		end
	end
end

function Settings.save()
	local lines = {}
	for _, key in ipairs(KEYS) do
		if Settings[key] then
			lines[#lines + 1] = string.format("%s = %.0f\n", key, Settings[key])
		end
	end
	Save.write_file("settings.cfg", table.concat(lines))
end

-- What each kind of sound is multiplied by, 0 to 1
function Settings.gain(kind)
	return Settings.master / 100 * Settings[kind] / 100
end

return Settings
