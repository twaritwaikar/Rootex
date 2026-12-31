-- A conversation written in Ink (story/<chapter>.ink), run by Narrator (rootex/vendor/Narrator).
-- No engine calls, so scripts/test_ink.lua can run it headless.
--
--   local talk, problem = Ink.open(path)  -- nil, nil: no such file. nil, message: it can't be used
--   local node, problem = talk:next()     -- {speaker, line, beat, choices = {text...}, more}; nil: over
--   local node, problem = talk:choose(i)
local Ink = {}
Ink.__index = Ink

-- What Inky accepts and Narrator does not. Narrator would show these as text, drop them silently or fail
-- halfway through a conversation.
local UNSUPPORTED = {
	{ "^%s*<%-", "threads (<-)" },
	{ "^%s*INCLUDE%f[%W]", "INCLUDE" },
	{ "^%s*EXTERNAL%f[%W]", "EXTERNAL" },
	{ "TURNS_SINCE%s*%(", "TURNS_SINCE()" },
	{ "TURNS%s*%(", "TURNS()" },
	{ "^%s*VAR%s+[%w_]+%s*=%s*%->", "diverts kept in variables" },
	{ "^%s*~.-=%s*\".*{", "text with {...} stored in a variable" },
	{ "^%s*~%s*[%w_]+%s*%(.*%)%s*$", "calling a function on its own (~ name())" },
	{ "{[^}]*%smod%s[^}]*}", "mod" },
	{ "^%s*[%*%+][%*%+%s]*%b{}%s*%b{}", "two conditions on one choice (use { a && b })" },
}
-- A knot added after the file: the parser stops silently where it can't read on, and this goes missing
local SENTINEL = "ink_end_of_file"

local function narrator()
	return require("narrator.narrator")
end

local function parse(lines, count)
	local source = table.concat(lines, "\n", 1, count) .. "\n\n=== " .. SENTINEL .. " ===\nend\n-> END\n"
	local book = narrator().parse_content(source)
	return book.tree[SENTINEL] and book
end

-- The source without comments, line by line
local function code(lines)
	local result, inside, opened = {}, false, nil
	for i, line in ipairs(lines) do
		if inside then
			local after = line:match("%*/(.*)$")
			line, inside = after or "", not after
		end
		line = line:gsub("/%*.-%*/", "")
		if line:find("/*", 1, true) then
			line, inside, opened = line:match("^(.-)/%*"), true, i
		end
		result[i] = line:gsub("//.*$", "")
	end
	return result, inside and opened
end

-- The first divert which leads nowhere. Loose about where a name is, strict about its existence.
local function missingTarget(book)
	local names = { END = true, DONE = true }
	local targets = {}
	local function walk(value)
		if type(value) ~= "table" then
			return
		end
		if type(value.label) == "string" then
			names[value.label] = true
		end
		if type(value.divert) == "table" then
			targets[#targets + 1] = value.divert.path
		end
		for _, child in pairs(value) do
			walk(child)
		end
	end
	for knot, stitches in pairs(book.tree) do
		names[knot] = true
		for stitch, items in pairs(stitches) do
			names[stitch] = true
			walk(items)
		end
	end
	for _, target in ipairs(targets) do
		for part in target:gmatch("[^%.]+") do
			if not names[part] then
				return target
			end
		end
	end
end

local function compile(source)
	local lines = {}
	for line in (source:gsub("^\239\187\191", ""):gsub("\r\n?", "\n") .. "\n"):gmatch("([^\n]*)\n") do
		lines[#lines + 1] = line
	end
	local plain, unclosed = code(lines)
	if unclosed then
		return nil, "line " .. unclosed .. ": this /* comment is never closed"
	end
	for number, line in ipairs(plain) do
		for _, rule in ipairs(UNSUPPORTED) do
			if line:find(rule[1]) then
				return nil, "line " .. number .. ": " .. rule[2] .. " can't be used in this game"
			end
		end
	end
	local book = parse(lines, #lines)
	if not book then
		-- the last line up to which the file still reads
		local good = #lines - 1
		while good > 0 and not parse(lines, good) do
			good = good - 1
		end
		return nil, "can't read from line " .. (good + 1) .. " on: " .. (lines[good + 1] or "")
	end
	local target = missingTarget(book)
	if target then
		return nil, "'-> " .. target .. "' leads nowhere"
	end
	return book
end

-- Runs one step of the story, turning a Lua error into a message
local function guard(step, ...)
	local ok, result = pcall(step, ...)
	if ok then
		return result
	end
	return nil, tostring(result)
end

function Ink:read()
	if #self.queue == 0 and self.story:can_continue() then
		self.queue = self.story:continue()
	end
	local paragraph = table.remove(self.queue, 1)
	local choices
	if #self.queue == 0 and self.story:can_choose() then
		choices = {}
		for i, choice in ipairs(self.story:get_choices()) do
			choices[i] = choice.text
		end
	end
	if not paragraph and not choices then
		return nil
	end
	-- choices with no new line are asked under the last one
	local node = { speaker = self.speaker, line = self.line, choices = choices, more = #self.queue > 0 }
	if paragraph then
		-- "Name: words". Without a name the same person goes on.
		local name, words = paragraph.text:match("^(%u[^:%.,!%?\"]-):%s+(.*)$")
		if name and #name <= 24 then
			self.speaker = name
		else
			words = paragraph.text
		end
		self.line = words
		node.speaker, node.line = self.speaker, words
		for _, tag in ipairs(paragraph.tags or {}) do
			node.beat = tag:match("^beat:%s*([%w_]+)") or node.beat
		end
	end
	return node
end

function Ink:next()
	return guard(self.read, self)
end

function Ink:choose(index)
	return guard(function()
		self.story:choose(index)
		return self:read()
	end)
end

-- The story's variables of plain values, for a save
function Ink:variables()
	local values = {}
	for name, value in pairs(self.story.variables) do
		if type(value) == "number" or type(value) == "boolean" or type(value) == "string" then
			values[name] = value
		end
	end
	return values
end

-- vars (from a save): values for variables the story declares, as earlier chapters left them
function Ink.open(path, vars)
	local file = io.open(path, "r")
	if not file then
		return nil
	end
	local source = file:read("*a")
	file:close()
	return guard(function()
		local book, problem = compile(source)
		if not book then
			error(problem, 0)
		end
		local story = narrator().init_story(book)
		for name, value in pairs(vars or {}) do
			if story.variables[name] ~= nil then
				story.variables[name] = value
			end
		end
		story:begin()
		return setmetatable({ story = story, queue = {}, speaker = "", line = "" }, Ink)
	end)
end

return Ink
