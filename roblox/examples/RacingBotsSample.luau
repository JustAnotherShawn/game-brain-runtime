--!nonstrict
-- Sample: bots race on the server with Game Brain 2.0 (Just Another Classifier).
--
-- The Racing starter (starters/racing.json) runs tick by tick on the server. Seat 0 is a Rival bot (hard) that
-- keeps a memory per player id and opens with a counter once it has seen a habit; seat 1 stands in for the player
-- (a Survivor bot here: in your game the player's own choices go there). After each race the server keeps:
--   ServerStorage.JacGameBrainOutput.TrainingLog   trainer-format lines (one per race), for the Games screen
--   ServerStorage.JacGameBrainOutput.LastReplay    the last race as jac-game-replay/1 JSON
--   ServerStorage.JacGameBrainOutput.Memory_<id>   each player's memory as JSON (no DataStore, no online service)
-- and shows the latest decision text to clients through ReplicatedStorage.JacGameBrainStatus (a StringValue the
-- server writes; clients only read it, they never run the brain).
--
-- Setup (see the README): ServerStorage.JacGameBrain (the runtime); ServerStorage.JacGameBrainData with the Racing
-- starter and its model, either as an engine package lays them out (ModuleScripts games/racing and
-- models/starter-racing, each returning JSON text) or as StringValues RacingSpec and RacingModel; this module in
-- ServerStorage.JacGameBrainExamples; and the RacingBotsServer Script in ServerScriptService.

local ServerStorage = game:GetService("ServerStorage")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local JacGameBrain = require(ServerStorage:WaitForChild("JacGameBrain"))

local Sample = {}

-- What the Rival watches for in the player's racing, and what it opens with in answer.
local COUNTERS = {
	{ trait = "pushed", above = 0.4, options = { "defend" }, note = "pushed hard in recent races" },
	{ trait = "cruised", above = 0.5, options = { "push" }, note = "cruised in recent races" },
}
local MAX_LOG_CHARS = 190000 -- keep each StringValue comfortably small

local function folder(parent: Instance, name: string): Folder
	local f = parent:FindFirstChild(name)
	if f == nil then
		f = Instance.new("Folder")
		f.Name = name
		f.Parent = parent
	end
	return f :: Folder
end

local function stringValue(parent: Instance, name: string): StringValue
	local v = parent:FindFirstChild(name)
	if v == nil then
		v = Instance.new("StringValue")
		v.Name = name
		v.Parent = parent
	end
	return v :: StringValue
end

-- The JSON text of a StringValue or of a ModuleScript that returns it.
local function textOf(inst: Instance): string
	if inst:IsA("StringValue") then
		return inst.Value
	end
	return require(inst :: ModuleScript)
end

-- The first of the given paths (folder/name) that exists under the data folder.
local function findData(data: Instance, paths: { string }): Instance?
	for _, path in paths do
		local cur: Instance? = data
		for part in string.gmatch(path, "[^/]+") do
			cur = cur and cur:FindFirstChild(part)
		end
		if cur then
			return cur
		end
	end
	return nil
end

-- Loads the spec and model once (JSON text; no HttpService, no online service). Waits at most 10 seconds for the
-- data folder, then says exactly what is missing instead of waiting forever.
local function loadData()
	local data = ServerStorage:WaitForChild("JacGameBrainData", 10)
	assert(data, "add a Folder JacGameBrainData in ServerStorage with the Racing starter (games/racing) and its model (models/starter-racing)")
	local specInst = findData(data, { "games/racing", "RacingSpec" })
	assert(specInst, "add the Racing starter: JacGameBrainData.games.racing (ModuleScript from the package) or a StringValue RacingSpec")
	local modelInst = findData(data, { "models/starter-racing", "RacingModel" })
	assert(modelInst, "add the racing model: JacGameBrainData.models.starter-racing (ModuleScript from the package) or a StringValue RacingModel")
	local spec = JacGameBrain.jsonDecode(textOf(specInst))
	local file = JacGameBrain.jsonDecode(textOf(modelInst))
	local problems = JacGameBrain.Starter.check(spec)
	assert(#problems == 0, "racing spec: " .. table.concat(problems, "; "))
	-- a package model carries its tags; a jac-game-brain/2 file keeps them in provenance
	if file.model ~= nil then
		return spec, file.model, (file.provenance and file.provenance.tags) or file.model.tags
	end
	return spec, file, file.tags
end

-- Each player's memory, kept on the server for the session and mirrored as JSON in a StringValue.
local memories: { [number]: any } = {}

function Sample.memoryFor(userId: number)
	local m = memories[userId]
	if m == nil then
		local out = folder(ServerStorage, "JacGameBrainOutput")
		local saved = out:FindFirstChild("Memory_" .. userId)
		m = JacGameBrain.Memory.new(if saved and saved.Value ~= "" then JacGameBrain.jsonDecode(saved.Value) else nil)
		memories[userId] = m
	end
	return m
end

local function saveMemory(userId: number)
	local out = folder(ServerStorage, "JacGameBrainOutput")
	stringValue(out, "Memory_" .. userId).Value = JacGameBrain.jsonEncode(memories[userId]:toTable())
end

-- One race. opts: { seed, userId (whose memory the Rival uses), tickSeconds (wait per game tick; 0 = no waits),
-- quiet }. Returns the record.
function Sample.race(opts)
	local spec, model, tags = loadData()
	local userId = opts.userId or 0
	local memory = Sample.memoryFor(userId)
	local seats = {
		{ { kind = "brain", model = model, tags = tags, difficulty = "hard", seed = opts.seed,
			profile = JacGameBrain.Personality.preset("rival"), memory = memory, counters = COUNTERS } },
		{ { kind = "brain", model = model, tags = tags, difficulty = "normal", seed = opts.seed + 1000,
			profile = JacGameBrain.Personality.preset("survivor") } },
	}
	local status = stringValue(ReplicatedStorage, "JacGameBrainStatus")
	local runner = JacGameBrain.Runner.new(spec, opts.seed, seats, { record = true, logEvery = 2,
		pair = string.format("racing-player%d", userId) })
	local seen = 0
	repeat
		local done = runner:step()
		-- receipts the brains wrote this tick: show them (server-owned decisions, read-only for clients)
		for n = seen + 1, #runner.decisions do
			local d = runner.decisions[n]
			local line = string.format("RACE seed %d t=%g seat %s: %s", opts.seed, d.t, d.seat, d.receipt.text)
			status.Value = line
			if not opts.quiet then
				print(line)
			end
		end
		seen = #runner.decisions
		if opts.tickSeconds and opts.tickSeconds > 0 then
			task.wait(opts.tickSeconds)
		end
	until done
	local record = runner:record()
	-- the player's habits from this race (seat 1 stands in for the player)
	local usage = record.agents[2].usage
	local total = math.max(1, record.agents[2].ticks_with_choice)
	memory:remember({
		pushed = ((usage.push or 0) + (usage.overtake or 0)) / total,
		cruised = (usage.cruise or 0) / total,
	})
	saveMemory(userId)
	-- the training line and the replay
	local out = folder(ServerStorage, "JacGameBrainOutput")
	local log = stringValue(out, "TrainingLog")
	local line = JacGameBrain.trainingJson(record)
	local text = if log.Value == "" then line else log.Value .. "\n" .. line
	while #text > MAX_LOG_CHARS and string.find(text, "\n", 1, true) do
		text = string.sub(text, (string.find(text, "\n", 1, true) :: number) + 1)
	end
	log.Value = text
	local replay = JacGameBrain.replayJson(record)
	stringValue(out, "LastReplay").Value = if #replay <= MAX_LOG_CHARS then replay else JacGameBrain.replayJson({
		format = record.format, game = record.game, seed = record.seed, sides = record.sides,
		agents_per_side = record.agents_per_side, ticks_played = record.ticks_played, result = record.result,
		agents = record.agents, log = record.log, decisions = record.decisions })
	local winner = record.result.winner
	print(string.format("RACE DONE seed %d: winner %s after %g s, %d decisions, training line %d chars, replay %d chars, memory %s",
		opts.seed, if winner == nil then "none (draw)" else "seat" .. winner, record.result.length, #record.decisions,
		#line, #replay, JacGameBrain.jsonEncode(memory:toTable())))
	return record
end

-- Several races in a row for one player id. Returns the records.
function Sample.run(opts)
	opts = opts or {}
	local records = {}
	for n = 1, opts.races or 3 do
		table.insert(records, Sample.race({ seed = (opts.seed or 100) + n, userId = opts.userId, tickSeconds = opts.tickSeconds,
			quiet = opts.quiet }))
	end
	local out = folder(ServerStorage, "JacGameBrainOutput")
	local lines = 0
	for _ in string.gmatch(stringValue(out, "TrainingLog").Value, "[^\n]+") do
		lines += 1
	end
	print(string.format("SAMPLE DONE: %d races for player %d, %d training lines kept", #records, opts.userId or 0, lines))
	return records
end

return Sample
