-- Clip types of the story sequences: opening cards, dialogue and endings. ctx.hud is the level's HUD
-- and ctx.director the level's director, which moves through a dialogue with seq:jump.
local H = {}

H.card = {
	start = function(ctx, clip)
		local p, hud = clip.params, ctx.hud
		hud:text("title", p.title or "")
		for i = 1, 4 do
			hud:text("card" .. i, p.lines and p.lines[i] or "")
		end
		if p.objective then
			hud:text("objective", p.objective)
		end
		hud:show("card", true)
	end,
}

H.card_hide = { start = function(ctx) ctx.hud:show("card", false) end }

H.say = {
	start = function(ctx, clip) ctx.director:showLine(clip.params) end,
}

-- A moment of an Ink conversation: a line's "# beat:" tag names this clip's marker. The director shows the
-- line; the clip (held) is where the staging that goes with it belongs.
H.beat = { start = function() end }

H.ending = {
	start = function(ctx, clip)
		local p, hud = clip.params, ctx.hud
		if p.title then
			hud:text("ending_title", p.title)
		end
		if p.text then
			hud:text("ending_text", p.text)
		end
		hud:show("dialogue", false)
		hud:show("ending", true)
	end,
}

return H
