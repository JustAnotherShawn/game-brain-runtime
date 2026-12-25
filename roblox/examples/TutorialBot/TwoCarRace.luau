--!nonstrict
-- The tutorial race (docs/tutorials/roblox.md): your own game, in plain Luau. A ModuleScript in ServerStorage.
-- Two cars race to a progress of 1.0 in one-second ticks; it rains from tick 12 to tick 19. The brain never touches
-- this code: it only receives the features and the allowed options, and the game carries out the option it picks.

local TwoCarRace = {}
TwoCarRace.__index = TwoCarRace

TwoCarRace.LENGTH = 36 -- ticks (one second each)
TwoCarRace.LABELS = { push = "Push", cruise = "Cruise", defend = "Defend", overtake = "Overtake", pit = "Pit stop" }
-- Your own reading of each option, for personalities: aggression and risk from -1 to 1.
TwoCarRace.TAGS = {
	push = { aggression = 0.8, risk = 0.9 },
	cruise = { aggression = -0.3, risk = -0.7 },
	defend = { aggression = -0.4, risk = -0.3 },
	overtake = { aggression = 1.0, risk = 0.6 },
	pit = { aggression = -0.8, risk = -0.5 },
}

local function clamp01(v: number): number
	return math.clamp(v, 0, 1)
end

function TwoCarRace.new(seed: number)
	return setmetatable({
		seed = seed,
		t = 0,
		over = false,
		bot = { progress = 0.0, speed = 0.5, tyre = 1.0, option = "cruise" },
		rival = { progress = 0.02, speed = 0.5, tyre = 1.0, option = "cruise" }, -- starts a little ahead
	}, TwoCarRace)
end

function TwoCarRace:wet(): number
	return if self.t >= 12 and self.t < 20 then 1.0 else 0.0
end

-- What one car can see, as numbers by name (the model's feature names).
function TwoCarRace:features(me, other)
	return {
		gap = me.progress - other.progress,
		speed = me.speed,
		tyre = me.tyre,
		wet = self:wet(),
		time = self.t / TwoCarRace.LENGTH,
		leading = if me.progress >= other.progress then 1.0 else 0.0,
	}
end

-- The options that are possible for this car right now.
function TwoCarRace:allowed(me, other): { string }
	local out = { "cruise", "push" }
	table.insert(out, if me.progress >= other.progress then "defend" else "overtake")
	if me.tyre < 0.6 then
		table.insert(out, "pit")
	end
	return out
end

-- The rival's simple rules: pit on worn tires, cruise in the rain, push when behind.
function TwoCarRace:rivalChoice(): string
	if self.rival.tyre < 0.3 + 0.05 * (self.seed % 4) then
		return "pit"
	end
	if self:wet() > 0 then
		return "cruise"
	end
	if self.rival.progress < self.bot.progress then
		return "push"
	end
	return "cruise"
end

function TwoCarRace:_drive(car, option: string)
	local w = self:wet()
	if option == "push" then
		car.speed += 0.12
		car.tyre -= 0.05
		if w > 0 then
			car.speed -= 0.2 -- slides in the rain
		end
	elseif option == "cruise" then
		car.speed += (0.6 - car.speed) * 0.5
		car.tyre -= 0.01
	elseif option == "defend" then
		car.speed -= 0.03
		car.tyre -= 0.02
	elseif option == "overtake" then
		car.speed += 0.08
		car.tyre -= 0.04
	elseif option == "pit" then
		car.tyre = 1.0
		car.speed = 0.3
		car.progress -= 0.06
	end
	car.speed = clamp01(car.speed)
	car.tyre = clamp01(car.tyre)
	car.progress += car.speed * 0.068 * (0.55 + 0.45 * car.tyre) * (1.0 - 0.25 * w)
	car.speed = clamp01(car.speed - 0.02)
end

-- Plays one tick: both cars carry out their options, then move.
function TwoCarRace:step(botOption: string, rivalOption: string)
	self.bot.option = botOption
	self.rival.option = rivalOption
	self:_drive(self.bot, botOption)
	self:_drive(self.rival, rivalOption)
	self.t += 1
	self.over = self.bot.progress >= 1.0 or self.rival.progress >= 1.0 or self.t >= TwoCarRace.LENGTH
end

-- "bot", "rival" or nil for a draw.
function TwoCarRace:winner(): string?
	if self.bot.progress == self.rival.progress then
		return nil
	end
	return if self.bot.progress > self.rival.progress then "bot" else "rival"
end

return TwoCarRace
