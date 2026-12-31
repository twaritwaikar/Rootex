-- The looks of the collage pass, picked in the debug panel (debug.lua). The index is the shader's number
-- (shaders/collage_variants.hlsli; 0 is the look in grade_pixel_shader.hlsl). Each has a name and its
-- three values: { saved name, label }. Saved names are letters only.
local Looks = {
	[0] = { key = "torn", name = "Torn collage", values = {
		{ "Ink", "Ink line" }, { "Dots", "Halftone" }, { "Paper", "Paper" } } },
	{ key = "woodcut", name = "Woodcut", values = {
		{ "Spacing", "Spacing" }, { "Cut", "Cut depth" }, { "Colour", "Colour" } } },
	{ key = "news", name = "Newsprint", values = {
		{ "Dot", "Dot size" }, { "Ink", "Ink weight" }, { "Colour", "Colour" } } },
	{ key = "scraps", name = "Torn scraps", values = {
		{ "Size", "Scrap size" }, { "Tear", "Torn edge" }, { "Slip", "Slip" } } },
	{ key = "cutout", name = "Cut-outs", values = {
		{ "Line", "Outline" }, { "Rim", "Pale rim" }, { "Cast", "Shadow" } } },
	{ key = "xerox", name = "Photocopy", values = {
		{ "Contrast", "Contrast" }, { "Grit", "Toner grit" }, { "Streaks", "Streaks" } } },
	{ key = "rust", name = "Rust print", values = {
		{ "Slip", "Misprint" }, { "Pits", "Pitting" }, { "Tint", "Rust" } } },
}
Looks.count = #Looks
return Looks
