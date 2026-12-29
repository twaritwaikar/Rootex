-- The opening card and the capture at the study door.
-- A node has a speaker and a line, then either "next" or two "choices".
return {
	opening = {
		"Past midnight, on the wizards' island.",
		"Your coven has one law: strike from shadow, never stand in the light.",
		"Tonight you raid the study of Balthazar, keeper of the Diamond.",
		"Slip past his wardens and reach the ward stone by the north door.",
	},
	dialogue = {
		start = {
			speaker = "Balthazar",
			line = "Quietly done. Did you think a ward stone never wakes?",
			next = "defiance",
		},
		defiance = {
			speaker = "You",
			line = "I can't move. Let go of me, wizard!",
			next = "question",
		},
		question = {
			speaker = "Balthazar",
			line = "The Diamond holds your whole coven. So tell me, why does it only hold you by force?",
			choices = {
				{ text = "\"Because I am stronger than your tricks.\"", next = "proud" },
				{ text = "\"What do you mean, only me?\"", next = "doubt" },
			},
		},
		proud = {
			speaker = "Balthazar",
			line = "Stronger, yes. No vampire could be. Look behind you: they cast no shadow. You do.",
			next = "truth",
		},
		doubt = {
			speaker = "Balthazar",
			line = "Look at your feet, child. Vampires cast no shadow. There is yours.",
			next = "truth",
		},
		truth = {
			speaker = "Balthazar",
			line = "The Diamond never touched your mind. You were born one of us. You are a wizard.",
		},
	},
}
