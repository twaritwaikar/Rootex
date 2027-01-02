-- Loads the presentation modules (ui, sfx, fx). A missing or broken one is replaced or muted so
-- that the game still runs; each error is printed once.
local Modules = {}

local METHODS = {
	ui = { "show", "setCombatants", "damage", "splash", "result", "update",
		"typing", "finishTyping", "prewarm", "beat",
		"clear", "celebrate", "real", "compact", "setEther", "cast" },
	sfx = { "play", "fade", "music", "update", "footsteps", "loop", "hurt", "track", "key" },
	fx = { "play", "update", "stop", "clear", "screen", "prewarm" },
}

function Modules.load(kind, root)
	local module
	local path = "game/stealth/battle/" .. kind .. ".lua"
	local file = io.open(path, "r")
	if file then
		file:close()
		local ok, result = pcall(function() return dofile(path).create(root) end)
		if ok then
			module = result
		else
			print("ERROR: " .. path .. ": " .. tostring(result))
		end
	end
	local safe, failed = {}, {}
	for _, name in ipairs(METHODS[kind]) do
		safe[name] = function(_, ...)
			local method = module and module[name]
			if method then
				local ok, result = pcall(method, module, ...)
				if ok then
					return result
				elseif not failed[name] then
					failed[name] = true
					print("ERROR: " .. path .. " " .. name .. ": " .. tostring(result))
				end
			end
		end
	end
	return safe
end

return Modules
