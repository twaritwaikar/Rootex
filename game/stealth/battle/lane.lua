-- The timing lane's perspective: a shard flies from the enemy (u = 0, far) to its gate in front of
-- us (u = 1, the moment of impact), and on past it while the window is still open. Pure Lua.
--
--   u = (clock - ring start) / (impactAt - ring start)
--   Lane.depth(u) -> how far along the screen path (0 at the enemy, 1 in the gate), and size (1 in the gate)
local Lane = {}

-- How many times further off the shard starts than the gate is
Lane.FAR = 3

function Lane.depth(u)
	local far = Lane.FAR
	if u <= 1 then
		u = math.max(u, 0)
		local size = 1 / (far + (1 - far) * u)
		return (size - 1 / far) / (1 - 1 / far), size
	end
	-- past the gate it carries on at the speed it arrived with
	local size = 1 + (u - 1) * (far - 1)
	return 1 + (size - 1) / (1 - 1 / far), size
end

return Lane
