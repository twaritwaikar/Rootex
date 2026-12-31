-- Headless tests of the save slots (save.lua), in a throwaway folder under %TEMP%.
-- From the repository root: texlua game/stealth/scripts/test_save.lua
local folder = os.getenv("TEMP") .. "\\raid_save_test_" .. os.time()
local legacy = folder .. "_old_save.lua"
local getenv = os.getenv
os.getenv = function(name)
	if name == "RTX_SAVE_DIR" then
		return folder
	elseif name == "RTX_SAVE_FILE" then
		return legacy
	end
	return getenv(name)
end
local madeByTest = {}
RTX = {
	MakeDirectory = function(path)
		os.execute('mkdir "' .. path .. '" 2>nul')
		return true
	end,
	ReplaceFile = function(from, to)
		os.remove(to)
		madeByTest[to] = true
		return os.rename(from, to) and true or false
	end,
}

local count, failed = 0, 0
local function check(name, ok)
	count = count + 1
	if not ok then
		failed = failed + 1
		print("FAILED: " .. name)
	end
end

local function write(path, text)
	local file = assert(io.open(path, "wb"))
	file:write(text)
	file:close()
end

local function start()
	RaidSave, RaidSettings = nil, nil
	return dofile("game/stealth/scripts/save.lua")
end

write(legacy, "master = 70\nchapter = 2\nlevel = 4\nxp = 33\nintros = 3\n")
local Save = start()
local state, data = Save.read(1)
check("old save becomes slot 1", state == "ok" and data.chapter == 2 and data.level == 4 and data.xp == 33)
check("old volume is read", dofile("game/stealth/scripts/settings.lua").master == 70)
check("other slots are empty", Save.read(2) == "empty" and Save.read(3) == "empty")
Save.delete(1)
Save = start()
check("migrates only once", Save.read(1) == "empty" and not Save.hasAny())

Save.new(2)
Save.story(1, "\"Why?\"", { brave = true, coins = 3, who = "Ysolde" })
check("chapter start", Save.enter(2, { level = 3, xp = 10 }) == nil)
Save.checkpoint({ level = 4, xp = 5 }, {
	player = { x = 1.5, z = -2, yaw = 0.25 },
	wardens = { { x = 1, z = 2, yaw = 3, goal = 2, asleep = true }, { x = 4, z = 5, yaw = -1, goal = 1 } },
})
Save.tick = nil
Save = start()
data = Save.load(2)
check("reads back", data and data.chapter == 2 and data.level == 4 and data.xp == 5 and data.fights == 1)
check("story", data.choices[1] == "\"Why?\"" and data.vars.brave == true and data.vars.coins == 3
	and data.vars.who == "Ysolde")
local point = Save.enter(2, { level = 4, xp = 5 })
check("checkpoint", point and point.player.x == 1.5 and #point.wardens == 2 and point.wardens[1].asleep
	and not point.wardens[2].asleep and not point.boss)
check("the same chapter again starts over", Save.enter(2, { level = 4, xp = 5 }) == nil and not Save.data.checkpoint)

Save.new(3)
Save.checkpoint({ level = 1, xp = 30 }, { boss = true })
check("boss down", select(2, Save.read(3)).checkpoint.boss)
Save.data.saved = os.time() + 100
Save.write_file("slot3.sav", Save.encode(Save.data))
check("latest", Save.latest() == 3)

local whole = Save.read_file(Save.path("slot2.sav"))
for name, text in pairs({
	truncated = whole:sub(1, #whole - 10),
	empty = "",
	noise = "\0\255\1garbage\n",
	["bad chapter"] = "raid-save 1\nchapter=9\nlevel=1\nxp=0\nend\n",
	["no level"] = "raid-save 1\nchapter=1\nxp=0\nend\n",
	["bad warden"] = "raid-save 1\nchapter=1\nlevel=1\nxp=0\nboss=0\nwarden.1=a b\nend\n",
}) do
	write(Save.path("slot1.sav"), text)
	check(name .. " is damaged", Save.read(1) == "bad" and Save.load(1) == nil)
end
write(Save.path("slot1.sav"), "raid-save 2\nsomething new\n")
check("a later version", Save.read(1) == "newer")
check("damaged saves are not the latest", Save.latest() == 3)
Save.new(1)
check("overwrites a damaged one", Save.read(1) == "ok")

Save.delete(1)
Save.delete(2)
Save.delete(3)
check("delete", not Save.hasAny() and Save.latest() == nil and Save.active == nil)

for path in pairs(madeByTest) do
	os.remove(path)
end
os.remove(legacy)
os.execute('rmdir "' .. folder .. '" 2>nul')

print(failed == 0 and (count .. " checks passed") or (failed .. " of " .. count .. " checks FAILED"))
os.exit(failed == 0 and 0 or 1)
