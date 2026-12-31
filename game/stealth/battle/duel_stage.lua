-- How the instrument duel's own events are played on stage. Returns handlers for those, which view.lua uses
-- in a duel only; what it shares with the other fight (turn, command, action, damage, heal, victory) is
-- staged by view.lua's own.
local Anim = dofile("game/stealth/scripts/anim.lua")

return function(Handlers, Data)
	local Duel = {}
	-- the attack of data.lua a move is staged as; one with none stands where it is, as a spell does
	local function staged(move)
		local attack = move.anim and Data.attacks[move.anim]
		-- no name: the duel's own heading says it, so no banner is slammed over that
		return { attack = move.anim, magic = not attack or attack.magic or false,
			camera = "enemy_focus" }
	end

	local function chosen(self)
		local battle = self.battle
		return battle.pick and battle:skill(battle.pick)
	end

	local function chestPoints(self)
		return self:chest(self.foe), self:chest(self.hero)
	end

	local function throw(self, name, from, to, seconds)
		self.fx:play(name, to, { from = from, impactAt = seconds,
			dir = { x = to.x - from.x, y = 0, z = to.z - from.z } })
	end

	-- no "your turn" banner: the step strip says CHOOSE, and the banner would lie over the move's card
	function Duel.turn(self, e)
		self:shot(e.camera, 5)
		self:stance(self.hero, 0.35)
		self:stance(self.foe, 0.35)
	end

	function Duel.command(self, e)
		Handlers.command(self, e)
		self.picked = false
	end

	-- the skill's name was slammed on as it was picked
	function Duel.action(self, e)
		local told = {}
		for k, v in pairs(e) do
			told[k] = v
		end
		told.name = nil
		Handlers.action(self, told)
	end

	-- the enemy's phrase: it comes on (or raises its hands) and stays through the echo
	function Duel.move(self, e)
		local info = staged(e.move)
		info.duration, info.hits = e.len * 2 - 0.4, 2
		Handlers.attack(self, info)
	end

	-- Every note of the listen step is shown by the enemy, and every note of the echo is a feint of a blow
	-- which the player's answer meets
	function Duel.step(self, e)
		local foe, hero = self.foe, self.hero
		local battle = self.battle
		-- the commands stay up for as long as the choice may be changed
		if e.kind ~= "choose" then
			self.menuOpen = false
			self.ui:menu(nil)
		end
		if e.kind ~= "choose" then
			self:shot("side", 3)
		end
		if e.kind == "attack" then
			self:stance(hero, 0.25)
			return
		end
		if e.kind ~= "listen" and e.kind ~= "echo" then
			return
		end
		local magic = self.enemyAction and self.enemyAction.magic
		local echo = e.kind == "echo"
		local count = 0
		for _, note in ipairs(battle.notes) do
			if note.part == e.kind then
				count = count + 1
				local n = count
				local lead = note.time - battle.clock
				self:after(math.max(0, lead - 0.16), function()
					self:lean(foe, echo and -0.3 or (n % 2 == 0 and 0.16 or -0.16), 0.26)
					if magic then
						self.fx:play("aura", self:chest(foe, 1.4), { color = { 0.6, 0.2, 1.0 }, scale = 0.35 })
					elseif echo and n % 3 == 1 and Anim.has("attack") then
						self:strikeAt(foe, "attack", 0.16, 0.08)
					end
				end)
				if echo and magic and lead > 0.3 then
					self:after(lead - 0.3, function()
						local from, to = chestPoints(self)
						throw(self, n % 2 == 0 and "snuff_smoke" or "spell_fang", from, to, 0.3)
					end)
				end
			end
		end
	end

	-- Every beat of a phrase shows something, with or without a note on it: the enemy works at its spell
	-- while it is heard and echoed, the player gathers theirs while attacking
	function Duel.beat(self, e)
		local hero, foe = self.hero, self.foe
		local odd = e.n % 2 == 1
		if e.kind == "listen" then
			self:lean(foe, odd and 0.2 or -0.12, 0.3)
			self.fx:play("aura", self:chest(foe, odd and 1.5 or 0.6), { color = { 0.7, 0.2, 0.9 }, scale = 0.3 })
		elseif e.kind == "echo" then
			self:lean(foe, -0.22, 0.28)
			self:lean(hero, odd and 0.1 or -0.14, 0.28)
			self:hop(hero, 0.07, 0.22)
			if odd then
				local from, to = chestPoints(self)
				if self.enemyAction and self.enemyAction.magic then
					throw(self, "snuff_smoke", from, to, 0.3)
				else
					self.fx:play("slash", self:aside(to), { color = { 1.0, 0.4, 0.3 } })
				end
			end
		else
			local skill = chosen(self)
			local color = skill and skill.heal and { 0.4, 1.0, 0.7 } or { 1.0, 0.6, 0.15 }
			self.fx:play("aura", self:chest(hero, 0.5), { color = color, scale = 0.25 + 0.04 * e.n })
			self:lean(hero, odd and -0.18 or 0.12, 0.28)
			self:hop(hero, 0.05 + 0.01 * e.n, 0.22)
			self:lean(foe, 0.08, 0.28)
		end
	end

	-- the closing click: the phrase's spell is finished and lands
	local function land(self, e)
		local hero, foe = self.hero, self.foe
		local echo = e.part == "echo"
		if e.grade ~= "good" then
			local on = echo and hero or foe
			self.fx:play("snuff_smoke", self:chest(on, 1.0), { from = self:chest(on, 1.6), impactAt = 0.2,
				dir = { x = 0, y = -1, z = 0 } })
			if echo then
				self:lean(hero, 0.35, 0.4)
				hero.shudder = 1
			end
			return
		end
		-- an echoed spell is turned back on the enemy; one's own strikes home (or closes one's wounds)
		local skill = chosen(self)
		local target = (not echo and skill and skill.heal) and hero or foe
		if target == hero then
			self:effect("veil", hero, 0.9)
		else
			self.fx:play("parry_spark", self:chest(foe, 1.2))
			self.fx:play("note_hit", self:chest(foe, 1.2), { perfect = true, heat = 1 })
			self.fx:play("slash", self:chest(foe, 1.0), { color = echo and { 1.0, 0.9, 0.6 } or { 1.0, 0.3, 0.3 } })
			foe.shudder = 1
			self:lean(foe, echo and 0.3 or 0.5, 0.45)
		end
		self:impulse(echo and 0.2 or 0.4, echo and 0.08 or 0.12)
		if PostFx and PostFx.impact then
			PostFx.impact(echo and 0.3 or 0.6)
		end
	end

	-- One note met or let pass: the clash of an echo, or a flick of the player's skill
	function Duel.note(self, e)
		if e.key == "click" then
			return land(self, e)
		end
		local hero, foe = self.hero, self.foe
		local good = e.grade == "good"
		-- the picture stops for an instant and jolts, as on a parry of the other fight
		if good then
			self:impulse(0, (e.perfect and 0.07 or 0.035) + 0.02 * (e.hype.level - 1) / 7)
		end
		local free = self.realClock - (self.noted or -1) > 0.32
		local between = { x = (hero.x + hero.ox + foe.x + foe.ox) / 2, y = 1.2, z = (hero.z + hero.oz + foe.z + foe.oz) / 2 }
		if e.part == "echo" then
			if good then
				self.fx:play("parry_spark", self:aside(between))
				foe.shudder = math.max(foe.shudder, 0.4)
				if free and Anim.has("parry") then
					self.noted = self.realClock
					Anim.once(hero.model, "parry", 0.05, 2.2)
				end
			else
				self:lean(hero, 0.2, 0.22)
				hero.shudder = math.max(hero.shudder, 0.5)
			end
			return
		end
		if not good then
			return
		end
		local skill = chosen(self)
		if skill and skill.heal then
			self.fx:play("aura", self:chest(hero, 0.4), { color = { 0.4, 1.0, 0.7 }, scale = 0.5 })
			return
		end
		foe.shudder = math.max(foe.shudder, 0.5)
		self:lean(foe, 0.14, 0.2)
		self.fx:play("note_hit", self:chest(foe, 1.2), { perfect = true, heat = 0.4 })
		if free and skill then
			self.noted = self.realClock
			if skill.id == "strike" then
				if Anim.has("attack") then
					self:strikeAt(hero, "attack", 0.12, 0.05)
				end
				self.fx:play("slash", self:aside(self:chest(foe, 1.2)), { color = { 0.6, 0.8, 1.0 } })
			else
				if Anim.has("cast") then
					self:strikeAt(hero, "cast", 0.12, 0.08, 0.6)
				end
				local to, from = chestPoints(self)
				throw(self, skill.id == "snuff" and "snuff_smoke" or "spell_fang", from, to, 0.25)
			end
		end
	end

	function Duel.strike(self, e)
		local info = staged(e.move)
		local lead = math.max(0.3, e.at - self.battle.clock)
		info.duration, info.hits, info.heavy = lead + 0.4, 1, true
		Handlers.attack(self, info)
		Handlers.tell(self, { hit = 1, impactAt = e.at })
	end

	function Duel.turn_result(self, e)
		if e.echo == 1 then
			self.ui:splash("PERFECT ECHO", "dodge")
		end
	end

	function Duel.slice() end

	return Duel
end
