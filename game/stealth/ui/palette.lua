-- Every colour of the UI. battle/ui.lua reads this file, and build.py writes it into battle.rml and
-- hud.rml: after a change run  python game/stealth/ui/build.py
return {
	-- the base, the most seen colour, is a warm black; the panels' textures give it depth
	base = "#0c0b0d", -- panels
	raise = "#262226", -- bar tracks and rows on a panel
	shade = "#030304", -- shadows and screen dimming
	text = "#ece6da", -- neutral off-white
	dim = "#9d958d",
	-- Accents. Bright ones only for what wants the player's eye now
	amber = "#ffb02e", -- attention: timing window, dodge, selected command, Break, exposed
	rose = "#ff4d6d", -- danger: damage, parry, alert, enemies striking
	steel = "#645a5c", -- neutral (not an accent): borders and banner backs
	sand = "#c9a97a", -- amber at rest: AP, stripes, costs, meters
	-- Rhythm notes by the drum they are on (the kick's are amber)
	snare = "#8fce6a",
	cymbal = "#5cc3e6",
	-- The one font of the whole UI: change it here, then run build.py. family is the name stored inside
	-- the file (this SemiBold file calls its family "Teko Light"); scale multiplies every text size,
	-- as Teko draws small and narrow
	font = { family = "Teko Light", file = "game/stealth/ui/fonts/Teko-SemiBold.ttf", scale = 1.32 },
	-- each level shifts the base a little and has its own background pattern
	chapters = {
		raid = { base = "#0c0b0d", raise = "#262226", motif = "motif_ward" },
		study = { base = "#100a0d", raise = "#2c2026", motif = "motif_pages" },
		ch3_weak_island = { base = "#090d0c", raise = "#1d2725", motif = "motif_waves" },
		ch4_diamond = { base = "#120909", raise = "#2f1d1e", motif = "motif_facets" },
	},
}
