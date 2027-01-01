-- Clip types of the fight sequences (game/stealth/sequences/*.seq.json): the opening of a fight and its
-- endings. ctx.view is the battle view which plays them; "role" is "hero" or "foe". Clips which move a fighter
-- share the view's channels with its own tweens, so whichever started last owns the channel.
local H = {}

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

H.shot = { start = function(ctx, clip) ctx.view:shot(clip.params.name, clip.params.speed) end }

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

H.splash = { start = function(ctx, clip) ctx.view.ui:splash(clip.params.text, clip.params.kind) end }

H.result = { start = function(ctx, clip) ctx.view.ui:result(clip.params.kind) end }

H.shake = { start = function(ctx, clip) ctx.view:impulse(clip.params.amount, clip.params.stop) end }

H.slowmo = {
	start = function(ctx, clip) ctx.view.slow, ctx.view.slowLeft = clip.params.scale, clip.params.seconds end,
}

return H
