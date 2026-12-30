-- The timing lane's shard must be in its gate exactly at the moment of impact, for every ring.
-- Run from the repo root: texlua tools/testing/lane_test.lua
local Lane = dofile("game/stealth/battle/lane.lua")
local Data = dofile("game/stealth/battle/data.lua")
local failed = 0
local function check(name, early, late, lead)
	-- as battle/view.lua and ui.lua have it: progress over [start, impact + late]
	local start, impact = 0, lead
	local total = impact + late - start
	local from, at = (impact - early - start) / total, (impact - start) / total
	local function weight(clock)
		return (Lane.depth(((clock - start) / total) / at))
	end
	local w0, w1, w2 = weight(impact - early), weight(impact), weight(impact + late)
	local ok = math.abs(w1 - 1) < 1e-9 and w0 < 1 and w2 > 1 and math.abs(from / at - (lead - early) / lead) < 1e-9
	if not ok then failed = failed + 1 end
	print(string.format("%-18s lead %.2f window -%.3f/+%.3f  shard at open %.3f, impact %.6f, close %.3f  %s",
		name, lead, early, late, w0, w1, w2, ok and "ok" or "FAIL"))
end
local T = Data.tuning or Data.T
for id, a in pairs(Data.attacks) do
	check(id .. " dodge", T.dodge.early, T.dodge.late, a.tell)
	check(id .. " parry", T.parry.early, T.parry.late, a.tell)
end
check("own blow", T.attack.early, T.attack.late, 0.75)
print(failed == 0 and "PASS" or "FAIL " .. failed)
