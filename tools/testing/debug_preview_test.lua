-- Opens the debug panel in a rally fight and puts its cursor on each setting which has an example beside it
-- (scripts/debug_preview.lua), one every two seconds. Run with run.ps1 -TestScript in raid.scene.json.
local t, state, stepAt, started, opened, openAt = 0, "", 0, false, false, 0
local ROWS = { "rallyHit", "rallyAura", "rallyPlays", "rallyLevel", "rallyOffset", "etherGrid", "walkSpeed",
	"distance" }

function update(deltaMilliseconds)
	t = t + deltaMilliseconds / 1000
	local d = RaidDirector
	if not d or not d.state then
		return
	end
	if d.state ~= state then
		state, stepAt = d.state, t
	end
	if d.state == "intro" and t - stepAt > 1.5 then
		d.injected.RaidConfirm, stepAt = true, t
	elseif d.state == "play" and not started and t - stepAt > 2 then
		started, d.rally = true, true
		local w = d.wardens[1]
		local fx, fz = -math.sin(w.yaw), -math.cos(w.yaw)
		d.player.x, d.player.z, d.player.yaw = w.x - fx * 1.6, w.z - fz * 1.6, w.yaw
		d:placePlayer()
		d:startBattle(w, "spotted")
	elseif d.state == "battle" and t - stepAt > 8 then
		if not opened then
			opened, openAt = true, t
			d.injected.RaidDebug = true
		elseif d.debug.open then
			local id = ROWS[math.min(#ROWS, math.floor((t - openAt) / 2) + 1)]
			for i, item in ipairs(d.debug.items) do
				if item.id == id then
					d.debug.selected = i
				end
			end
			if t - openAt > #ROWS * 2 + 1 then
				d.injected.RaidDebug = true
				print("[preview] closed")
			end
		end
	end
end
