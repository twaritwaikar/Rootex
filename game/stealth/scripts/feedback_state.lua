-- What feedback.md says about the game (game/feedback.cpp calls this as the note is opened)
function FeedbackState()
	local lines = {}
	local function add(name, value)
		lines[#lines + 1] = "- " .. name .. ": " .. tostring(value)
	end
	local director = RaidDirector
	if RaidMenu then
		add("where", "start menu, page " .. tostring(RaidMenu.page))
	elseif director and director.player then
		local player = director.player
		add("where", "chapter scene " .. tostring(director.name))
		add("state", director.state)
		add("player", string.format("x %.1f, z %.1f, yaw %.2f", player.x, player.z, player.yaw))
		if RaidSave and RaidSave.active then
			add("save slot", RaidSave.active)
		end
		if RaidProgress then
			add("level and xp", RaidProgress.level .. ", " .. RaidProgress.xp)
		end
		local battle = director.battleView and director.battleView.battle
		if battle then
			local foes = {}
			for _, enemy in ipairs(battle.enemies) do
				foes[#foes + 1] = tostring(enemy.name) .. " hp " .. tostring(enemy.hp)
			end
			add("fight", "phase " .. tostring(battle.phase) .. ", player hp " .. tostring(battle.player.hp)
				.. ", against " .. table.concat(foes, ", "))
		end
	else
		add("where", "opening cinematic or loading")
	end
	return table.concat(lines, "\n") .. "\n"
end
