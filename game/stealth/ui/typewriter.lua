-- Rolls dialogue and story card text out as if it is being said. It watches the HUD's elements, so
-- whoever writes them changes nothing: battle/ui.lua runs it and offers Ui:typing() / Ui:finishTyping().
--
-- The whole text is laid out at once with the unsaid part invisible, so words never jump lines.
local Typewriter = {}
Typewriter.__index = Typewriter

local SPEED = 42 -- characters a second
local PAUSE = { ["."] = 0.22, ["?"] = 0.22, ["!"] = 0.22, [","] = 0.1, [";"] = 0.1, [":"] = 0.1 }
local TICK_GAP = 0.075
-- Rolled one after another, in this order
local GROUPS = { { "line" }, { "barkline" }, { "card1", "card2", "card3", "card4" } }
-- Not shown until the line is out
local AFTER = { "choice1", "choice2", "continue", "advance" }
local UNSAID = '<span style="color: #00000000;">'

local function decode(s)
	return (s:gsub("&lt;", "<"):gsub("&gt;", ">"):gsub("&quot;", '"'):gsub("&amp;", "&"))
end

local function escape(s)
	return (s:gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;"))
end

local function split(s)
	local chars = {}
	for c in s:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
		chars[#chars + 1] = c
	end
	return chars
end

-- tick() is called for the soft sound of the voice
function Typewriter.create(tick)
	return setmetatable({ tick = tick, mark = tostring(os.clock()) .. ":" .. math.random(1, 1000000), lines = {}, queue = {}, wait = 0, quiet = 0, budget = 0 }, Typewriter)
end

function Typewriter:draw(line)
	local chars, n = line.chars, line.shown
	local text
	if n >= #chars then
		text = escape(line.text)
	else
		-- the word being said stays whole for the line breaking
		local from, to = n, n + 1
		while from > 0 and chars[from] ~= " " do
			from = from - 1
		end
		while to <= #chars and chars[to] ~= " " do
			to = to + 1
		end
		local function piece(a, b)
			return escape(table.concat(chars, "", a, b))
		end
		text = piece(1, from)
		if n > from then
			text = text .. '<span style="white-space: nowrap;">' .. piece(from + 1, n) .. UNSAID .. piece(n + 1, to - 1)
				.. "</span></span>" .. UNSAID .. piece(to, #chars) .. "</span>"
		else
			text = text .. UNSAID .. piece(from + 1, #chars) .. "</span>"
		end
	end
	line.element.inner_rml = text
end

-- Picks up text which somebody else has just written
function Typewriter:watch(document)
	for _, group in ipairs(GROUPS) do
		local changed = {}
		for _, id in ipairs(group) do
			local element = document:GetElementById(id)
			local line = self.lines[id]
			local raw = element and element.inner_rml
			-- Ours always carries a span until the line is out, so plain text means somebody has written.
			-- (What is read back is not exactly what was set, so it cannot simply be compared.)
			if element and not raw:find("<span", 1, true)
				and (not line or decode(raw) ~= line.text or line.shown < #line.chars) then
				local text = decode(raw)
				line = { element = element, text = text, chars = split(text), shown = 0 }
				self.lines[id] = line
				self:draw(line)
				changed[#changed + 1] = line
			end
		end
		if #changed > 0 then
			-- a new line replaces whatever of the old one was still to come
			for i = #self.queue, 1, -1 do
				for _, line in ipairs(changed) do
					if self.queue[i].element:GetAttribute("id") == line.element:GetAttribute("id") then
						table.remove(self.queue, i)
						break
					end
				end
			end
			for _, line in ipairs(changed) do
				if #line.chars > 0 then
					self.queue[#self.queue + 1] = line
				end
			end
			self.wait, self.budget = 0.12, 0
		end
	end
end

-- Only text which is on screen counts
function Typewriter:current()
	for i, line in ipairs(self.queue) do
		local box = line.element.parent_node
		if box and box.style.display ~= "none" then
			return line, i
		end
	end
end

function Typewriter:typing()
	return self:current() ~= nil
end

function Typewriter:finish()
	for i = #self.queue, 1, -1 do
		local line = self.queue[i]
		line.shown = #line.chars
		self:draw(line)
		self.queue[i] = nil
	end
	self:reveal()
end

function Typewriter:reveal()
	local done = not self:typing()
	if done ~= self.done and self.document then
		self.done = done
		for _, id in ipairs(AFTER) do
			local element = self.document:GetElementById(id)
			if element then
				element.style.visibility = done and "visible" or "hidden"
			end
		end
	end
end

function Typewriter:update(document, dt)
	-- every look up of a document gives a new Lua object, so a fresh one is told by a mark left on it
	if document:GetAttribute("data-tw") ~= self.mark then
		self.lines, self.queue, self.done = {}, {}, nil
		document:SetAttribute("data-tw", self.mark)
	end
	self.document = document
	self:watch(document)
	self.quiet = self.quiet - dt
	local line, at = self:current()
	if line then
		if self.wait > 0 then
			self.wait = self.wait - dt
		else
			self.budget = self.budget + dt * SPEED
			local before = line.shown
			while self.budget >= 1 and line.shown < #line.chars do
				self.budget = self.budget - 1
				line.shown = line.shown + 1
				local c = line.chars[line.shown]
				if PAUSE[c] and line.chars[line.shown + 1] == " " then
					self.wait, self.budget = PAUSE[c], 0
				end
			end
			if line.shown ~= before then
				self:draw(line)
				if self.quiet <= 0 and line.chars[line.shown] ~= " " then
					self.quiet = TICK_GAP
					self.tick()
				end
			end
			if line.shown >= #line.chars then
				table.remove(self.queue, at)
			end
		end
	end
	self:reveal()
end

return Typewriter
