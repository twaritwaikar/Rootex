-- The player's three save slots. One table per run: dofile it anywhere to get the same one.
--
-- The files are slot1.sav to slot3.sav in %LOCALAPPDATA%\TheRaid, beside settings.cfg (settings.lua).
-- Each is written to a .tmp file which then replaces it, so a crash leaves the old one whole. They are
-- plain "name=value" lines between "raid-save <version>" and "end"; nothing in them is ever run.
--
-- RTX_SAVE_DIR names another folder. Without it, test runs (RTX_TEST_SCRIPT) neither read nor write,
-- and RTX_NO_SAVE=1 reads but never writes.
--
-- A slot holds: chapter, level, xp (all the upgrading there is), fights won, seconds played, when it
-- was saved, whether the game was finished, the replies picked and Ink's variables, and, once a fight
-- in the chapter is won, a checkpoint: where the player and every warden are, or that the boss is down.
if RaidSave then
	return RaidSave
end

local Data = dofile("game/stealth/battle/data.lua")

local Save = { SLOTS = 3, VERSION = 1, noticeTime = 0, quiet = 0 }
RaidSave = Save

local dir, legacy, writable = os.getenv("RTX_SAVE_DIR"), os.getenv("RTX_SAVE_FILE"), true
if not dir and legacy then
	dir = legacy .. ".slots"
elseif not dir and not os.getenv("RTX_TEST_SCRIPT") then
	local base = os.getenv("LOCALAPPDATA")
	if base then
		dir, legacy = base .. "\\TheRaid", "game/stealth/save.lua"
		writable = not os.getenv("RTX_NO_SAVE")
	end
end
Save.legacy = legacy

local madeFolder = false

-- name: a file of the save folder. nil: this run keeps none
function Save.path(name)
	return dir and (dir .. "\\" .. name)
end

function Save.read_file(path)
	local file = path and io.open(path, "rb")
	if not file then
		return nil
	end
	local text = file:read("*a")
	file:close()
	return text or ""
end

-- Writes all of a file or leaves it as it was. false: not written
function Save.write_file(name, text)
	if not (dir and writable) then
		return false
	end
	if not madeFolder then
		madeFolder = RTX.MakeDirectory(dir)
	end
	local path = Save.path(name)
	local file = io.open(path .. ".tmp", "wb")
	if not file then
		print("ERROR: can't write " .. path)
		return false
	end
	local written = file:write(text) ~= nil
	written = file:close() and written
	if not written or not RTX.ReplaceFile(path .. ".tmp", path) then
		os.remove(path .. ".tmp")
		print("ERROR: can't write " .. path)
		return false
	end
	return true
end

-- Whether a save would reach the disk
function Save.keeps()
	return dir ~= nil and writable
end

local function clean(value)
	return (tostring(value):gsub("[\r\n]+", " "))
end

local function fresh(chapter)
	return {
		chapter = chapter or 1, level = 1, xp = 0, fights = 0, playtime = 0, saved = os.time(), completed = false,
		vars = {}, choices = {},
	}
end

function Save.encode(data)
	local lines = { "raid-save " .. Save.VERSION }
	local function add(key, value)
		lines[#lines + 1] = key .. "=" .. value
	end
	for _, key in ipairs({ "chapter", "level", "xp", "fights", "playtime", "saved" }) do
		add(key, string.format("%.0f", math.floor(data[key])))
	end
	add("completed", data.completed and 1 or 0)
	local point = data.checkpoint
	if point then
		add("boss", point.boss and 1 or 0)
		if point.player then
			add("player", string.format("%.3f %.3f %.4f", point.player.x, point.player.z, point.player.yaw))
		end
		for i, w in ipairs(point.wardens or {}) do
			add("warden." .. i, string.format("%.3f %.3f %.4f %d %d", w.x, w.z, w.yaw, w.goal, w.asleep and 1 or 0))
		end
	end
	for chapter = 1, #Data.chapters do
		if data.choices[chapter] then
			add("choice." .. chapter, clean(data.choices[chapter]))
		end
	end
	local names = {}
	for name in pairs(data.vars) do
		names[#names + 1] = name
	end
	table.sort(names)
	for _, name in ipairs(names) do
		local value = data.vars[name]
		add("var." .. name, type(value):sub(1, 1) .. ":" .. clean(value))
	end
	lines[#lines + 1] = "end"
	return table.concat(lines, "\n") .. "\n"
end

local function number(text, low, high)
	local value = tonumber(text)
	-- a NaN fails both comparisons
	if value and value >= (low or -1e15) and value <= (high or 1e15) then
		return value
	end
end

local function numbers(text, count)
	local result = {}
	for word in tostring(text):gmatch("%S+") do
		result[#result + 1] = number(word)
		if not result[#result] then
			return nil
		end
	end
	return #result == count and result or nil
end

-- "ok", data; "newer": written by a later version of the game; "bad": damaged
function Save.decode(text)
	local lines = {}
	for line in text:gmatch("[^\r\n]+") do
		lines[#lines + 1] = line
	end
	local version = tonumber((lines[1] or ""):match("^raid%-save (%d+)$"))
	if not version then
		return "bad"
	end
	if version > Save.VERSION then
		return "newer"
	end
	-- an older version is converted here, once there is one
	if lines[#lines] ~= "end" then
		return "bad"
	end
	local values = {}
	for i = 2, #lines - 1 do
		local key, value = lines[i]:match("^([%w_%.]+)=(.*)$")
		if not key then
			return "bad"
		end
		values[key] = value
	end
	local data = fresh()
	data.chapter = number(values.chapter, 1, #Data.chapters)
	data.level = number(values.level, 1, Data.tuning.maxLevel)
	data.xp = number(values.xp, 0)
	if not (data.chapter and data.chapter % 1 == 0 and data.level and data.level % 1 == 0 and data.xp) then
		return "bad"
	end
	data.fights = number(values.fights, 0) or 0
	data.playtime = number(values.playtime, 0) or 0
	data.saved = number(values.saved, 0, 4e9) or 0
	data.completed = values.completed == "1"
	if values.boss then
		local point = { boss = values.boss == "1", wardens = {} }
		local p = numbers(values.player, 3)
		point.player = p and { x = p[1], z = p[2], yaw = p[3] }
		local i = 1
		while values["warden." .. i] do
			local w = numbers(values["warden." .. i], 5)
			if not w then
				return "bad"
			end
			point.wardens[i] = { x = w[1], z = w[2], yaw = w[3], goal = w[4], asleep = w[5] == 1 }
			i = i + 1
		end
		data.checkpoint = point
	end
	for key, value in pairs(values) do
		local chapter = tonumber(key:match("^choice%.(%d+)$"))
		if chapter then
			data.choices[chapter] = value
		end
		local name, kind, held = key:match("^var%.([%w_]+)$"), value:match("^([nbs]):(.*)$")
		if name and kind then
			if kind == "n" then
				data.vars[name] = tonumber(held)
			elseif kind == "b" then
				data.vars[name] = held == "true"
			else
				data.vars[name] = held
			end
		end
	end
	return "ok", data
end

local function slotName(slot)
	return "slot" .. slot .. ".sav"
end

-- "empty", "ok" (and the data), "bad" or "newer"
function Save.read(slot)
	local text = Save.read_file(Save.path(slotName(slot)))
	if not text then
		return "empty"
	end
	local state, data = Save.decode(text)
	if state ~= "ok" then
		print("Save slot " .. slot .. " can't be read (" .. state .. ")")
	end
	return state, data
end

-- The slot saved last, or nil when none can be read
function Save.latest()
	local best, when
	for slot = 1, Save.SLOTS do
		local state, data = Save.read(slot)
		if state == "ok" and (not when or data.saved > when) then
			best, when = slot, data.saved
		end
	end
	return best
end

function Save.hasAny()
	for slot = 1, Save.SLOTS do
		if Save.read(slot) ~= "empty" then
			return true
		end
	end
	return false
end

-- Writes the slot being played
function Save.write(quietly)
	if not Save.active then
		return
	end
	Save.data.saved = os.time()
	local written = Save.write_file(slotName(Save.active), Save.encode(Save.data))
	Save.quiet = 0
	if Save.keeps() and not quietly then
		Save.noticeTime, Save.failed = 1.8, not written
	end
end

-- A new game in a slot, over whatever was there
function Save.new(slot)
	Save.active, Save.data, Save.resuming = slot, fresh(), false
	Save.write()
end

-- Plays on from a slot. The data, or nil when it can't be read
function Save.load(slot)
	local state, data = Save.read(slot)
	if state ~= "ok" then
		return nil
	end
	Save.active, Save.data, Save.resuming = slot, data, true
	return data
end

-- Play goes on without being saved: a chapter picked from the list, the debug panel's jumps
function Save.detach()
	Save.active, Save.data, Save.resuming = nil, nil, false
end

function Save.delete(slot)
	if Save.active == slot then
		Save.detach()
	end
	if dir and writable then
		os.remove(Save.path(slotName(slot)))
		os.remove(Save.path(slotName(slot) .. ".tmp"))
	end
end

-- Called as a chapter's level starts. Returns the checkpoint to put it back to, if it was just loaded
-- and has one; otherwise the chapter starts from the top, and that is saved.
function Save.enter(chapter, progress)
	local data = Save.data
	if not Save.active then
		return nil
	end
	local resuming = Save.resuming
	Save.resuming = false
	if resuming and data.chapter == chapter and data.checkpoint then
		return data.checkpoint
	end
	data.chapter, data.level, data.xp, data.checkpoint = chapter, progress.level, progress.xp, nil
	Save.write()
	return nil
end

-- After a won fight
function Save.checkpoint(progress, point)
	if not Save.active then
		return
	end
	local data = Save.data
	data.level, data.xp, data.fights, data.checkpoint = progress.level, progress.xp, data.fights + 1, point
	Save.write()
end

-- A conversation is over: the replies picked (nil or "" for none) and Ink's variables. Written with
-- whatever comes next, the following chapter or finish().
function Save.story(chapter, replies, vars)
	if not Save.active then
		return
	end
	Save.data.choices[chapter] = replies ~= "" and replies or nil
	for name, value in pairs(vars or {}) do
		Save.data.vars[name] = value
	end
end

function Save.vars()
	return Save.data and Save.data.vars
end

function Save.finish()
	if Save.active then
		Save.data.completed = true
		Save.write()
	end
end

-- Each frame of a level: counts the time played, keeps it on disk and shows the indicator
function Save.tick(dt)
	if Save.active then
		Save.data.playtime = Save.data.playtime + dt
		Save.quiet = Save.quiet + dt
		if Save.quiet > 60 then
			Save.write(true)
		end
	end
	if Save.noticeTime > 0 then
		local context = rmlui.contexts["default"]
		local document = context.documents["saving"] or context:LoadDocument("game/stealth/ui/saving.rml")
		Save.noticeTime = Save.noticeTime - dt
		if Save.noticeTime <= 0 then
			document:Hide()
			return
		end
		document:Show()
		local element = document:GetElementById("notice")
		element.inner_rml = Save.failed and "SAVE FAILED" or "SAVING"
		element.style.opacity = string.format("%.2f", math.min(1, Save.noticeTime * 3))
	end
end

-- The one save.lua of earlier versions (chapter, level and xp) becomes slot 1, once
if legacy and dir and writable and not Save.read_file(Save.path("migrated")) then
	local text = Save.read_file(legacy)
	if text then
		local old = {}
		for name, value in text:gmatch("(%a+)%s*=%s*(%d+)") do
			old[name] = tonumber(value)
		end
		local moved = true
		if old.chapter and Data.chapters[old.chapter] and Save.read(1) == "empty" then
			local data = fresh(old.chapter)
			data.level = math.max(1, math.min(old.level or 1, Data.tuning.maxLevel))
			data.xp = old.xp or 0
			moved = Save.write_file(slotName(1), Save.encode(data))
		end
		if moved then
			Save.write_file("migrated", legacy .. "\n")
		end
	end
end

return Save
