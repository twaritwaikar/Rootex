-- Clip types of the fight sequences (game/stealth/sequences/*.seq.json). ctx.view is the battle view
-- which plays them; "role" is "hero" or "foe". Clips which move a fighter share the view's channels
-- with its own tweens, so whichever started last owns the channel.
local H = {}

local function lerp(a, b, t)
	return a + (b - a) * t
end

local function fighter(ctx, clip)
	return ctx.view[clip.params.role]
end

local function take(view, f, channel, data)
	view.tweens[f.name .. channel] = nil
	view.owners[f.name .. channel] = data
end

local function owns(view, f, channel, data)
	return view.owners[f.name .. channel] == data
end

-- The hero's dodge step, sideways and a little back
local function dodgeSide(v, side, out)
	local rx, rz = -v.fz_ * v.side, v.fx_ * v.side
	return rx * out * side, rz * out * side
end

H.shot = { start = function(ctx, clip) ctx.view:shot(clip.params.name, clip.params.speed) end }

H.orbit = { start = function(ctx, clip) ctx.view:orbit(clip.params.speed) end }

H.anim = {
	start = function(ctx, clip)
		local v, p = ctx.view, clip.params
		-- a character without the clip hops to it instead, in the last moments before the blow
		if p.strikeIn and p.strikeIn > 0.4 and not v.Anim.has(p.clip) then
			local late = {}
			for k, value in pairs(p) do
				late[k] = value
			end
			late.strikeIn = 0.4
			v:after(p.strikeIn - 0.4, function()
				H.anim.start(ctx, { params = late, data = clip.data })
			end)
			return
		end
		local f, Anim = fighter(ctx, clip), v.Anim
		local name, fade, speed = p.clip, p.fade, p.speed
		if p.unlessDown and f.down then
			return
		end
		if not Anim.has(name) then
			if p.onlyIfExists then
				return
			end
			local other = p.fallback
			if other then
				name, fade, speed = other.clip, other.fade, other.speed
				if other.hop then
					v:hop(f, other.hop.height, other.hop.seconds)
				end
			end
		end
		-- a blow or a throw which lands `strikeIn` seconds from now
		if p.strikeIn and Anim.has(name) and not p.loop then
			v:strikeAt(f, name, p.strikeIn, fade, p.contact)
			return
		end
		if p.loop then
			Anim.loop(f.model, name, fade, speed)
		else
			Anim.once(f.model, name, fade, speed)
		end
	end,
}

H.stance = {
	start = function(ctx, clip)
		local v, p = ctx.view, clip.params
		local list = p.role == "both" and { v.hero, v.foe } or { fighter(ctx, clip) }
		for _, f in ipairs(list) do
			if not f.down then
				v:stance(f, p.fade)
			end
		end
	end,
}

H.slide = {
	start = function(ctx, clip)
		local v, p, data = ctx.view, clip.params, clip.data
		local f = fighter(ctx, clip)
		if p.unlessDown and f.down then
			return
		end
		local ox, oz = 0, 0
		if p.to == "reach" then
			ox, oz = v:reachOffset(f)
			ox, oz = ox * (p.frac or 1), oz * (p.frac or 1)
		elseif p.to == "forward" then
			local sign = f.isPlayer and 1 or -1
			ox, oz = v.fx_ * p.distance * sign, v.fz_ * p.distance * sign
		elseif p.to == "dodge" then
			ox, oz = dodgeSide(v, p.side, p.out)
			ox, oz = ox - v.fx_ * p.back, oz - v.fz_ * p.back
		elseif p.to == "recoil" then
			-- away from the opponent, remembering where from for "origin"
			local sign = f.isPlayer and -1 or 1
			ctx.origin = { f.ox, f.oz }
			ox, oz = f.ox + v.fx_ * p.distance * sign, f.oz + v.fz_ * p.distance * sign
		elseif p.to == "origin" and ctx.origin then
			ox, oz = ctx.origin[1], ctx.origin[2]
		end
		take(v, f, "slide", data)
		data.fx, data.fz, data.tx, data.tz = f.ox, f.oz, ox, oz
	end,
	update = function(ctx, clip, t)
		local f, data = fighter(ctx, clip), clip.data
		if owns(ctx.view, f, "slide", data) then
			f.ox, f.oz = lerp(data.fx, data.tx, t), lerp(data.fz, data.tz, t)
		end
	end,
}

H.hop = {
	start = function(ctx, clip) take(ctx.view, fighter(ctx, clip), "hop", clip.data) end,
	update = function(ctx, clip, t, raw)
		local f = fighter(ctx, clip)
		if owns(ctx.view, f, "hop", clip.data) then
			f.y = clip.params.height * math.sin(math.pi * raw)
		end
	end,
}

-- mode "spring" (default) leans and springs back, "reach" leans further with the clip's ease and stays
H.lean = {
	start = function(ctx, clip) take(ctx.view, fighter(ctx, clip), "lean", clip.data) end,
	update = function(ctx, clip, t, raw)
		local f, p = fighter(ctx, clip), clip.params
		if owns(ctx.view, f, "lean", clip.data) then
			f.punch = p.angle * (p.mode == "reach" and t or math.sin(math.pi * math.min(1, raw)))
		end
	end,
}

H.shudder = { start = function(ctx, clip) fighter(ctx, clip).shudder = clip.params.amount end }

H.knockdown = {
	start = function(ctx, clip)
		local v, f = ctx.view, fighter(ctx, clip)
		f.down = true
		if v.Anim.has("fall") then
			v.Anim.once(f.model, "fall", 0.12, 1.8)
		else
			take(v, f, "fall", clip.data)
		end
	end,
	update = function(ctx, clip, t)
		local f = fighter(ctx, clip)
		if owns(ctx.view, f, "fall", clip.data) then
			f.pitch, f.y = (math.pi / 2) * t * 0.95, 0.12 * t
		end
	end,
}

H.getup = {
	start = function(ctx, clip)
		local v, f = ctx.view, fighter(ctx, clip)
		if f.down then
			take(v, f, "fall", clip.data)
			v:stance(f, 0.7)
		end
	end,
	update = function(ctx, clip, t)
		local f = fighter(ctx, clip)
		if owns(ctx.view, f, "fall", clip.data) then
			f.pitch, f.y = f.pitch * (1 - t), f.y * (1 - t)
		end
	end,
}

H.sfx = { start = function(ctx, clip) ctx.view.sfx:play(clip.params.name) end }
H.music = { start = function(ctx, clip) ctx.view.sfx:music(clip.params.name) end }

H.fx = {
	start = function(ctx, clip)
		local v, p = ctx.view, clip.params
		local f = fighter(ctx, clip)
		local opts
		if p.color or p.scale or p.impactAt or p.dir or p.follow then
			opts = { color = p.color, scale = p.scale, impactAt = p.impactAt }
			if p.dir == "forward" then
				opts.dir = { x = v.fx_, y = 0, z = v.fz_ }
			elseif p.dir == "dodge" then
				local x, z = dodgeSide(v, p.side, p.out)
				opts.dir = { x = x, y = 0, z = z }
			end
			if p.follow then
				local height = p.follow
				opts.follow = function() return v:chest(f, height) end
			end
		end
		if p.aside then
			v.fx:play(p.name, v:aside(v:chest(f, p.height)), opts)
		else
			v:effect(p.name, f, p.height, opts)
		end
	end,
}

-- A thrown spell, from the hero's chest to the foe's
H.spell = {
	start = function(ctx, clip)
		local v, p = ctx.view, clip.params
		local from, to = v:chest(v.hero), v:chest(v.foe)
		v.fx:play(p.name, to, { from = from, impactAt = p.impactAt, dir = { x = to.x - from.x, y = 0, z = to.z - from.z } })
	end,
}

-- Where the blades meet
H.clash = {
	start = function(ctx, clip)
		local v = ctx.view
		local hero, foe = v.hero, v.foe
		v.fx:play(clip.params.name, v:aside({ x = lerp(hero.x + hero.ox, foe.x + foe.ox, 0.4), y = clip.params.height,
			z = lerp(hero.z + hero.oz, foe.z + foe.oz, 0.4) }))
	end,
}

H.splash = { start = function(ctx, clip) ctx.view.ui:splash(clip.params.text, clip.params.kind) end }
H.turn_banner = { start = function(ctx, clip) ctx.view.ui:turn(clip.params.text) end }
H.result = { start = function(ctx, clip) ctx.view.ui:result(clip.params.kind) end }
H.number = {
	start = function(ctx, clip) ctx.view:number(fighter(ctx, clip), clip.params.amount, clip.params.kind) end,
}
H.shake = { start = function(ctx, clip) ctx.view:impulse(clip.params.amount, clip.params.stop) end }
H.roll = { start = function(ctx, clip) ctx.view.roll = clip.params.value end }
H.slowmo = {
	start = function(ctx, clip) ctx.view.slow, ctx.view.slowLeft = clip.params.scale, clip.params.seconds end,
}

return H
