-- Finds and starts sequences. A beat whose file doesn't exist (or can't be read) is left to the old
-- Lua code of whoever asked, so the game plays with any number of them authored.
RaidBeats = RaidBeats or {}

function RaidBeats.path(name)
	return "game/stealth/sequences/" .. name .. ".seq.json"
end

RaidBeats.exists = RaidBeats.exists or function(path)
	local file = io.open(path, "r")
	if file then
		file:close()
		return true
	end
	return false
end

function RaidBeats.register(handlers)
	if RTX.Sequencer then
		for name, handler in pairs(handlers) do
			RTX.Sequencer.Register(name, handler)
		end
	end
	-- also kept by name, for tests
	RaidBeats.handlers = RaidBeats.handlers or {}
	for name, handler in pairs(handlers) do
		RaidBeats.handlers[name] = handler
	end
end

-- The started sequence, its first clips already run; nil if there is none
function RaidBeats.play(name, params)
	local path = RaidBeats.path(name)
	if not (RTX.Sequencer and RaidBeats.exists(path)) then
		return nil
	end
	local sequence = RTX.Sequencer.Play(path, params)
	if sequence:isDone() then
		return nil
	end
	sequence:update(0)
	return sequence
end

return RaidBeats
