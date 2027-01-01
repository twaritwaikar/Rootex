-- How the ether combat's own events are played on stage. Returns handlers for those, which view.lua uses
-- in an ether fight only; what it shares with the other fights (damage, victory, defeat, lost) is staged by
-- view.lua's own.
local Anim = dofile("game/stealth/scripts/anim.lua")

return function(Handlers)
	local Ether = {}

	local function between(self, share)
		local hero, foe = self.hero, self.foe
		return { x = (hero.x + hero.ox) * (1 - share) + (foe.x + foe.ox) * share, y = 1.25,
			z = (hero.z + hero.oz) * (1 - share) + (foe.z + foe.oz) * share }
	end

	-- at most one clip every `gap` seconds, so that quick notes do not restart it over and over
	local function spaced(self, key, gap)
		if self.realClock - (self[key] or -9) < gap then
			return false
		end
		self[key] = self.realClock
		return true
	end

	function Ether.intro(self, e)
		Handlers.intro(self, e)
		self:after(1.4, function()
			if not self.ending and not self.battle.foeAt then
				self:shot("over_shoulder", 3)
			end
		end)
	end

	function Ether.turn(self, e)
		self:stance(self.hero, 0.3)
		self:stance(self.foe, 0.3)
		if e.foe then
			self:shot("enemy_focus", 4)
			self.ui:splash("PARRY", "enemy")
			self.sfx:play("alert")
			self:effect("aura", self.foe, 1.4, { color = { 1.0, 0.2, 0.2 }, scale = 0.9 })
		else
			self:shot("over_shoulder", 3)
			self.ui:splash("YOUR TURN", "skill")
		end
	end

	-- every note of the enemy's is a blow of theirs
	function Ether.notes(self, e)
		if not e.foe then
			return
		end
		local foe = self.foe
		for i, note in ipairs(e.notes) do
			local lead = note.t - self.battle.clock
			self:after(math.max(0, lead - 0.2), function()
				if note.dead or self.battle:finished() then
					return
				end
				self:lean(foe, i % 2 == 0 and 0.18 or -0.22, 0.28)
				if Anim.has("attack") and spaced(self, "foeSwung", 0.7) then
					self:strikeAt(foe, "attack", 0.2, 0.08)
					self.fx:play("slash", self:aside(self:chest(self.hero, 1.2)), { color = { 1.0, 0.3, 0.35 } })
				end
			end)
		end
	end

	function Ether.note(self, e)
		local hero, foe = self.hero, self.foe
		if e.grade == "miss" then
			return
		end
		-- the hype meter's level: every note lands harder as it climbs
		-- (ETHEREAL is a clear step above the levels below it)
		local heat = e.hype and e.hype.punch or 0
		if heat > 0 and e.grade == "good" then
			self:impulse(0.14 * heat, 0.015 + 0.055 * heat)
			RaidInput:rumble(0.15 + 0.35 * heat, 0.25, 0.06)
		end
		if e.foe then
			self.fx:play("parry_spark", self:aside(between(self, 0.45)))
			if heat >= 0.5 then
				self.fx:play("note_hit", between(self, 0.45), { perfect = e.perfect, heat = heat })
			end
			foe.shudder = math.max(foe.shudder, 0.4 + 0.5 * heat)
			self:impulse(0, 0.03)
			if Anim.has("parry") and spaced(self, "parried_", 0.35) then
				Anim.once(hero.model, "parry", 0.05, 2.2)
			end
			return
		end
		self.fx:play("note_hit", self:chest(foe, 1.2), { perfect = e.perfect, heat = heat })
		foe.shudder = math.max(foe.shudder, 0.35 + 0.5 * heat)
		self:lean(hero, -0.14, 0.2)
		if spaced(self, "struck_", 0.5) and Anim.has("attack") then
			self:strikeAt(hero, "attack", 0.12, 0.05)
		end
	end

	-- a full skill: the blow is thrown, and lands as the rules say (damage)
	function Ether.fire(self, e)
		local hero, foe = self.hero, self.foe
		local lead = self.battle.T.land
		local id = e.skill.id
		self.ui:splash(e.skill.name, "skill")
		self:shot("enemy_focus", 8)
		if id == "flood" then
			self:effect("eclipse", foe, 1.6, { impactAt = lead })
			self:effect("aura", hero, 0.2, { color = { 1.0, 0.15, 0.2 }, scale = 1.4 })
		elseif id == "rage" then
			self:effect("aura", hero, 0.2, { color = { 1.0, 0.45, 0.1 } })
		end
		self:lunge(hero, lead, id ~= "strike" and "heavy" or "attack")
		self:after(lead, function()
			self.fx:play("slash", self:chest(foe, 1.1), { color = { 1.0, 0.85, 0.55 } })
			if id ~= "strike" then
				self:effect("crit_burst", foe, 1.2)
				self:impulse(0.5, 0.08)
			end
		end)
		self:after(lead + 0.35, function()
			if not hero.down then
				self:goHome(hero, 0.45)
			end
		end)
	end

	-- a parry let through costs little and they come fast: the blow is felt, without the call and the great
	-- number of a heavy one
	function Ether.damage(self, e)
		if e.target ~= "player" or e.fervor then
			return Handlers.damage(self, e)
		end
		local hero = self.hero
		RaidInput:rumble(0.4, 0.2, 0.12)
		self:effect("impact", hero, 1.15)
		self:lean(hero, 0.25, 0.25)
		hero.shudder = math.max(hero.shudder, 0.6)
		-- at ETHEREAL one let through is dear, and is shown to be
		if e.top then
			self:number(hero, e.amount, "hurt")
			self:recoil(hero, 0.35, true)
		end
	end

	function Ether.fervor(self)
		self.ui:splash("FERVOR", "enemy")
		self:effect("snuff_smoke", self.hero, 1.3)
		self.hero.shudder = 1
	end

	return Ether
end
