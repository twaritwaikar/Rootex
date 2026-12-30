-- Headless tests of the Ink conversations. From the repository root: texlua game/stealth/scripts/test_ink.lua
package.path = "rootex/vendor/Narrator/?.lua;" .. package.path
local Ink = dofile("game/stealth/scripts/ink.lua")

local count, failed = 0, 0
local function check(name, ok, detail)
	count = count + 1
	if not ok then
		failed = failed + 1
		print("FAIL " .. name .. (detail and (": " .. tostring(detail)) or ""))
	end
end

local temp = os.tmpname()
local function open(source)
	local file = assert(io.open(temp, "wb"))
	file:write(source)
	file:close()
	return Ink.open(temp)
end

-- Every branch of a shipped story reads to its end, with at most the two choices the screen has
local function walk(path, picks)
	local talk, problem = Ink.open(path)
	check(path .. " opens", talk, problem)
	if not talk then
		return
	end
	for _, pick in ipairs(picks) do
		local node = talk:next()
		while node and not node.choices do
			node = talk:next()
		end
		talk:choose(pick)
	end
	local node, error = talk:next()
	for _ = 1, 500 do
		if not node then
			break
		end
		check(path .. " has a line and a speaker", node.line ~= "" and node.speaker ~= "", node.line)
		if node.choices then
			check(path .. " offers 1 or 2 choices", #node.choices >= 1 and #node.choices <= 2, #node.choices)
			if #picks < 6 then
				for i = 1, #node.choices do
					local further = { table.unpack(picks) }
					further[#further + 1] = i
					walk(path, further)
				end
			end
			return
		end
		node, error = talk:next()
	end
	check(path .. " ends", not node and not error, error or "still going after 500 lines")
end
walk("game/stealth/story/raid.ink", {})

-- choose() returns the first node of the chosen branch
local talk = open("\239\187\191VAR brave = false\r\n~ brave = true\r\nA: one # beat: start\r\nstill A # loud # beat: two\r\n"
	.. "* {brave} [Go]\r\n    B: gone\r\n* {not brave} [Stay]\r\n- B: after\r\n-> END\r\n")
local node = talk:next()
check("speaker and beat", node.speaker == "A" and node.line == "one" and node.beat == "start" and node.more)
node = talk:next()
check("speaker carries on", node.speaker == "A" and node.line == "still A" and node.beat == "two")
check("condition hides a choice", node.choices and #node.choices == 1 and node.choices[1] == "Go")
node = talk:choose(1)
check("chosen branch", node.speaker == "B" and node.line == "gone")
check("gather", talk:next().line == "after")
check("end", talk:next() == nil)

local none, why = Ink.open("game/stealth/story/none.ink")
check("no file is not an error", none == nil and why == nil)
for name, case in pairs({
	syntax = { "A: one\nA: bad { oops\nA: after\n", "line 2" },
	["open comment"] = { "A: one\n/* never closed\nA: after\n", "line 2" },
	divert = { "A: one\n-> nowhere\n", "nowhere" },
	thread = { "<- t\n=== t\nA: in\n", "threads" },
	include = { "INCLUDE other.ink\nA: hi\n", "INCLUDE" },
	["two conditions"] = { "* {a} {b} [no]\n", "two conditions" },
}) do
	local bad, problem = open(case[1])
	check("rejects " .. name, not bad and problem and problem:find(case[2], 1, true), problem)
end
check("comments may mention them", open("// <- t and TURNS()\n/* INCLUDE x\n*/\nA: hi\n"))
check("tunnels", open("-> t ->\nA: back\n-> END\n=== t\nA: in\n->->\n"))
os.remove(temp)

print(failed == 0 and (count .. " checks passed") or (failed .. " of " .. count .. " checks FAILED"))
os.exit(failed == 0 and 0 or 1)
