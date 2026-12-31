-- Tests of ui/ease.lua: texlua game/stealth/ui/test_ease.lua (or lua)
local folder = arg[0]:match("^(.*[/\\])") or "./"
local Ease = dofile(folder .. "ease.lua")

local function near(a, b, slack)
	return math.abs(a - b) <= (slack or 1e-6)
end

local STEP = 0.001

-- one swing: down to the far end once, then up to home once, never past either
local function swing(f, last, start, low, turn, home)
	local before = f(0)
	assert(near(before, start), "starts where it should")
	for i = 1, math.floor(last / STEP + 0.5) do
		local u = i * STEP
		local v = f(u)
		assert(v >= low - 1e-9 and v <= math.max(start, home) + 1e-9, "never past either end, at " .. u)
		assert(math.abs(v - before) < 0.02, "no jumps, at " .. u)
		if u <= turn then
			assert(v <= before + 1e-9, "goes back without turning, at " .. u)
		elseif u > turn + STEP then
			assert(v >= before - 1e-9, "comes home without turning, at " .. u)
		end
		if u > 1 + STEP then
			assert(v == home, "stops dead")
		end
		before = v
	end
	assert(near(f(turn), low) and near(f(1), home, 1e-4), "reaches both ends")
end

local function speed(f, u)
	return (f(u) - f(u - STEP)) / STEP
end

for _, wind in ipairs({ 0.25, 0.1, 0 }) do
	local function f(u)
		return Ease.bang(u, wind)
	end
	swing(f, 1.5, wind, 0, Ease.BACK, 1)
	assert(speed(f, Ease.BACK + 0.1) < 0.2 * speed(f, 1), "slow, then fast into place")
end
assert(Ease.bang(-1) == 0.25, "waits there before it starts")

local beat = function(u)
	return Ease.beat(u)
end
swing(beat, 1, 1, Ease.LOW, Ease.BEAT_BACK, 1)
assert(speed(beat, Ease.BEAT_BACK + 0.04) < 0.2 * speed(beat, 1), "slow, then fast into the beat")
local steepest = 0
for i = 1, math.floor(Ease.BEAT_BACK / STEP) do
	steepest = math.max(steepest, -speed(beat, i * STEP))
end
assert(speed(beat, 1) > 2 * steepest, "fast ascend, slow descend")
-- a weaker beat after a strong one, and the other way round
assert(near(Ease.beat(0, 0.7, 1), 0.7) and near(Ease.beat(1, 0.7, 1), 1))
swing(function(u)
	return Ease.beat(u, 1, 0.7)
end, 1, 1, Ease.LOW, Ease.BEAT_BACK, 0.7)

print("ease: all passed")
