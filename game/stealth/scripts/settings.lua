-- The player's volume settings and how far they have got, kept in save.lua (not in git). One table
-- per run: dofile it anywhere to get the same one.
--
-- Test runs (RTX_TEST_SCRIPT) neither read nor write the player's file; RTX_SAVE_FILE names another.
if RaidSettings then
	return RaidSettings
end

-- look: how fast the right stick turns the camera, 50 the middle
local Settings = { master = 100, music = 100, sfx = 100, look = 50 }
RaidSettings = Settings

local FILE = os.getenv("RTX_SAVE_FILE")
if not FILE and not os.getenv("RTX_TEST_SCRIPT") then
	FILE = "game/stealth/save.lua"
end
-- chapter nil: nothing to continue
-- intros: which chapters' boss entrances have been seen, one bit each
local KEYS = { "master", "music", "sfx", "look", "chapter", "level", "xp", "intros" }

local file = FILE and io.open(FILE, "r")
if file then
	-- only "name = number" lines, so nothing in the file is ever run
	for name, value in file:read("*a"):gmatch("(%a+)%s*=%s*(%d+)") do
		for _, key in ipairs(KEYS) do
			if key == name then
				Settings[key] = tonumber(value)
			end
		end
	end
	file:close()
end

function Settings.save()
	local out = FILE and io.open(FILE, "w")
	if not out then
		return
	end
	for _, key in ipairs(KEYS) do
		if Settings[key] then
			out:write(string.format("%s = %d\n", key, Settings[key]))
		end
	end
	out:close()
end

-- What each kind of sound is multiplied by, 0 to 1
function Settings.gain(kind)
	return Settings.master / 100 * Settings[kind] / 100
end

-- Called as a chapter begins
function Settings.reached(chapter, progress)
	Settings.chapter, Settings.level, Settings.xp = chapter, progress.level, math.floor(progress.xp)
	Settings.save()
end

return Settings
