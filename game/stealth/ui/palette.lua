-- Every colour of the UI. battle/ui.lua reads this file, and build.py writes it into battle.rml and
-- hud.rml: after a change run  python game/stealth/ui/build.py
return {
	-- the base, the most seen colour, sits close to the night scenes behind it
	base = "#171a2e", -- panels
	raise = "#282c47", -- bar tracks and rows on a panel
	shade = "#0b0c16", -- shadows and screen dimming
	text = "#e6dfd0", -- neutral off-white
	dim = "#9a9bb3",
	-- Three accent hues. Bright ones only for what wants the player's eye now
	amber = "#ffb02e", -- attention: timing window, dodge, selected command, Break, exposed
	rose = "#ff4d6d", -- danger: damage, parry, alert, enemies striking
	slate = "#7d86b8", -- passive: your side, borders, backdrops
	sand = "#c9a97a", -- amber at rest: AP, stripes, costs, meters
	-- The one font of the whole UI: change it here, then run build.py. family is the name stored inside
	-- the file (this SemiBold file calls its family "Teko Light"); scale multiplies every text size,
	-- as Teko draws small and narrow
	font = { family = "Teko Light", file = "game/stealth/ui/fonts/Teko-SemiBold.ttf", scale = 1.32 },
	-- each level shifts the base a little and has its own background pattern
	chapters = {
		raid = { base = "#171a2e", raise = "#282c47", motif = "motif_ward" },
		study = { base = "#1f182f", raise = "#342a48", motif = "motif_pages" },
		ch3_weak_island = { base = "#13212d", raise = "#223743", motif = "motif_waves" },
		ch4_diamond = { base = "#27172a", raise = "#3d2741", motif = "motif_facets" },
	},
}
