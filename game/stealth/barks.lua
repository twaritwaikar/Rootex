-- What enemies shout. Edit freely: any number of lines per moment, used in turn.
--
--   suspicious  something caught their eye          opening  the fight begins
--   alerted     they have seen you                  low      they are badly hurt
--   searching   they lost you                       parried  you turned their blow aside
--                                                   defeat   they fall
--
-- Enemy ids are those of battle/data.lua. chapters[n] replaces the lines of an enemy in chapter n:
-- on the islands of 3 and 4 the wardens are sleepers who believe they are vampires.
return {
	apprentice = {
		suspicious = { "Who's there? Show your hands.", "That shadow moved.", "I heard you breathe." },
		alerted = { "Vampire! Vampire in the yard!", "There! Wake the house!" },
		searching = { "It was here. I swear it was here.", "Don't turn your back to the dark." },
		opening = { "Come on, then. I have buried friends to your kind.", "You will not get past me. You will not." },
		low = { "I can't... I won't run.", "Somebody! Somebody, please!" },
		parried = { "You read that?", "No! That was my best." },
		defeat = { "Tell them... I stood.", "So cold. Why is it so cold..." },
	},
	warden = {
		suspicious = { "Stand and be seen.", "Something is wrong with the dark.", "Step out. I will not ask twice." },
		alerted = { "I have you, leech.", "Into the light, or die out of it!" },
		searching = { "You cannot hide until dawn.", "Every lamp. Check every lamp." },
		opening = { "Thirty years I have kept this door.", "No mercy was asked. None is offered." },
		low = { "I have bled worse on better nights.", "While I stand, it stays shut." },
		parried = { "Who taught you that?", "Quick. Too quick." },
		defeat = { "The watch... is broken.", "Forgive me. I let it in." },
	},
	caster = {
		suspicious = { "The wards are whispering.", "Something unclean is close." },
		alerted = { "I see you. The lamp sees you.", "Burn it! Burn it now!" },
		searching = { "Hide, then. Light is patient.", "The ward will find your shape." },
		opening = { "Three words, and you are ash.", "Kneel in the light, creature." },
		low = { "My hands... keep the words straight.", "Not yet. The circle holds." },
		parried = { "You broke the measure!", "Spells do not miss. They do not." },
		defeat = { "The last word... I lost it.", "The lamps are going out." },
	},

	waking_ward = {
		opening = { "STONE REMEMBERS. THIEF, BE STILL." },
		low = { "THE WARD DOES NOT YIELD." },
		parried = { "IMPOSSIBLE." },
		defeat = { "SHE... IS AWAKE." },
	},
	ysolde = {
		opening = { "On your feet, fledgling. Show me who is moving your hands." },
		low = { "Good. Now you frighten me.", "I have survived worse pupils." },
		parried = { "Nobody taught you that. Somebody poured it into you." },
		defeat = { "Enough. If you meant to kill me, you would have." },
	},
	tamsin = {
		opening = { "The Diamond says no one. So no one." },
		low = { "Why does my blood run warm?", "Stop looking at me as if you know me!" },
		parried = { "I know that guard. How do I know that guard?" },
		defeat = { "The grounds were burning... I remember the smoke." },
	},
	balthazar = {
		opening = { "I gave you a name. I can take back everything else." },
		low = { "You would wake them to horror! For what?", "They forgot me once. Never again!" },
		parried = { "My own creature raises its hand to me." },
		defeat = { "Do not let them... forget me." },
	},

	chapters = {
		[3] = {
			warden = {
				suspicious = { "No one passes. Who tries to pass?", "The Diamond heard something." },
				alerted = { "Intruder! For the coven!", "You do not belong here. Die here." },
				searching = { "Hunt in silence, as we were taught.", "It hides. It was one of us." },
				opening = { "The Diamond says you are the enemy.", "I knew your face once. It does not matter." },
				low = { "What is this... pain in daylight dreams?", "I must not wake. I must not." },
				parried = { "That is our own drill!", "Who trained you? We did?" },
				defeat = { "Where... where is my staff?", "I was dreaming. Gods, what did I do?" },
			},
			caster = {
				suspicious = { "A foreign heartbeat.", "Vampires do not dream. So who is this?" },
				alerted = { "Traitor in the yard!", "The Diamond names you. Burn!" },
				searching = { "Come back, sibling. Come back and be killed.", "Still. Listen for the blood." },
				opening = { "We are many, and we are certain.", "Your doubt is a sickness. I will cut it out." },
				low = { "These words are a wizard's words. Why do I know them?" },
				parried = { "No! The stone did not warn me." },
				defeat = { "My name... that was never my name." },
			},
		},
		[4] = {
			apprentice = {
				suspicious = { "The master said someone would come.", "I am not afraid. I am not allowed to be." },
				alerted = { "Master! The traitor is here!" },
				searching = { "Please don't make me find you." },
				opening = { "He says you will take my family from me." },
				low = { "I don't want to wake up!" },
				parried = { "Master, help me!" },
				defeat = { "Mother...? Is it morning?" },
			},
			warden = {
				suspicious = { "Nothing reaches the Diamond.", "Breathe again. I dare you." },
				alerted = { "Here! Defend the dream!" },
				searching = { "Search until your feet bleed. He is watching." },
				opening = { "Better asleep than what you would make us." },
				low = { "I remember fire. No. NO." },
				parried = { "You fight like someone who remembers." },
				defeat = { "Let me... sleep a little longer." },
			},
		},
	},
}
