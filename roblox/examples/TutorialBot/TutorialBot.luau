--!nonstrict
-- The tutorial bot (docs/tutorials/roblox.md): a Game Brain races the tutorial race and writes a receipt for every
-- decision, plus a match log line per race for training in Just Another Classifier. A ModuleScript in ServerStorage,
-- used by the TutorialBotServer Script (one race in real time) and from the command bar (many races at once).
--
-- From the command bar, in Edit mode (not during Play):
--     require(game.ServerStorage.TutorialBot).playMany({ races = 300, vary = true })
-- prints the RECEIPT and RESULT lines and writes the match log into ServerStorage.JacGameBrainOutput.PracticeLog.

local ServerStorage = game:GetService("ServerStorage")

local JacGameBrain = require(ServerStorage:WaitForChild("JacGameBrain"))
local TwoCarRace = require(script.Parent:WaitForChild("TwoCarRace"))

local TutorialBot = {}
TutorialBot.PRESETS = { "aggressor", "strategist", "survivor", "gambler", "rival", "general" }

-- The model: your own "Model for Roblox" ModuleScript (ServerStorage.GameBrainModel) when there is one, else the
-- sample model in ServerStorage.JacGameBrainData.RacingModel: a ModuleScript that returns the JSON text in a long
-- string (return [==[ ... ]==]), or a StringValue holding the JSON text.
function TutorialBot.loadModel()
	local own = ServerStorage:FindFirstChild("GameBrainModel")
	local source = own or ServerStorage.JacGameBrainData.RacingModel
	local model = if source:IsA("ModuleScript") then require(source) else source.Value
	if type(model) == "string" then
		model = JacGameBrain.jsonDecode(model)
	end
	if model.format == "jac-game-brain/2" then
		model = model.model -- the envelope the app saves (the model plus how it was made)
	end
	return model
end

-- One race: settings = { model, personality, difficulty, seed }.
function TutorialBot.newRace(settings)
	local self = {
		race = TwoCarRace.new(settings.seed),
		lines = {}, -- every receipt and the result, as text
		logLine = nil, -- the match log line, once the race is over
	}
	self.brain = JacGameBrain.Brain.new(settings.model, settings.difficulty, {
		seed = settings.seed,
		profile = JacGameBrain.Personality.preset(settings.personality),
		tags = TwoCarRace.TAGS,
		fallback = "cruise",
	})
	self.log = JacGameBrain.MatchLog.new("tutorial-race-s" .. settings.seed, { "bot", "rival" })
	self.log:setTags("bot", { personality = settings.personality, difficulty = settings.difficulty })
	self.log.labels = TwoCarRace.LABELS

	-- One tick of the race: the brain looks at the bot's features, the game carries out both options.
	function self.tick()
		local race = self.race
		local receipt = self.brain:think(race:features(race.bot, race.rival), race.t, race:allowed(race.bot, race.rival))
		if receipt then
			local line = string.format("RECEIPT t=%d %s", race.t, receipt.text)
			print(line)
			table.insert(self.lines, line)
		end
		local botOption = self.brain.current
		local rivalOption = race:rivalChoice()
		if race.t % 2 == 0 then
			self.log:row("bot", race.t, botOption, race:features(race.bot, race.rival))
			self.log:row("rival", race.t, rivalOption, race:features(race.rival, race.bot))
		end
		race:step(botOption, rivalOption)
		if race.over then
			local w = race:winner()
			local result = string.format("RESULT seed=%d winner=%s length=%d bot=%.3f rival=%.3f", race.seed, w or "draw",
				race.t, race.bot.progress, race.rival.progress)
			print(result)
			table.insert(self.lines, result)
			self.logLine = self.log:finish(w, race.t)
		end
		return receipt
	end

	return self
end

-- Many races at once (Edit mode, command bar). opts: { races, seed, personality, difficulty, vary }. vary uses a
-- different personality each race. Returns the match log text, and writes it into the folder
-- ServerStorage.JacGameBrainOutput.PracticeLog as ModuleScripts Part001, Part002, ... whose source is the JSONL text
-- (never require them). Studio keeps a script's source under 200,000 characters, so a long log takes several parts;
-- each part holds whole lines, so each one is a complete log file of its own.
function TutorialBot.playMany(opts)
	opts = opts or {}
	local model = TutorialBot.loadModel()
	local first = opts.seed or 1
	local out = {}
	for i = 0, (opts.races or 1) - 1 do
		local seed = first + i
		local personality = if opts.vary then TutorialBot.PRESETS[(seed - 1) % 6 + 1] else opts.personality or "aggressor"
		local r = TutorialBot.newRace({ model = model, personality = personality, difficulty = opts.difficulty or "normal",
			seed = seed })
		while not r.race.over do
			r.tick()
		end
		table.insert(out, r.logLine .. "\n")
		if i % 50 == 49 then
			task.wait() -- let Studio breathe during long runs
		end
	end
	local parts, current = {}, {}
	local size = 0
	for _, line in out do
		if size + #line > 190000 and #current > 0 then
			table.insert(parts, table.concat(current))
			current, size = {}, 0
		end
		table.insert(current, line)
		size += #line
	end
	table.insert(parts, table.concat(current))
	local ok, why = pcall(function()
		local output = ServerStorage:FindFirstChild("JacGameBrainOutput") or Instance.new("Folder")
		output.Name = "JacGameBrainOutput"
		output.Parent = ServerStorage
		local old = output:FindFirstChild("PracticeLog")
		if old then
			old:Destroy()
		end
		local folder = Instance.new("Folder")
		folder.Name = "PracticeLog"
		for n, text in parts do
			local holder = Instance.new("ModuleScript")
			holder.Name = string.format("Part%03d", n)
			holder.Source = text -- the command bar may write a script's source; a running game may not
			holder.Parent = folder
		end
		folder.Parent = output
	end)
	print(string.format("TUTORIAL LOG %d races in %d part(s)%s", #out, #parts,
		if ok then ": ServerStorage.JacGameBrainOutput.PracticeLog" else " (not stored: " .. tostring(why) .. ")"))
	return table.concat(out)
end

return TutorialBot
