--!nonstrict
-- Game Brain performance protocol (perf/PROTOCOL.md) for the Roblox runtime, through its public API only.
--
-- One script, two ways to run it (see perf/roblox/README.md):
--   Lune:   lune run perf/roblox/perf.luau <label>          (from the repository root; writes perf/roblox/results/)
--   Studio: a ModuleScript in ServerStorage next to ServerStorage.JacGameBrain and ServerStorage.PerfData
--           (StringValues RacingModel and RacingSpec); during a playtest, on the Server data model:
--           print(require(game.ServerStorage.Perf)({ label = "studio-run1" }))   -- returns the JSON text
--
-- Every timed brain is a plain brain, made the way a game makes one: JacGameBrain.Brain.new(model, "hard", { seed }).
-- look_personality_us adds the strategist preset. The next look time is read from the public brain:state().
-- Times come from os.clock. Memory comes from the Luau heap counter (gcinfo(), kilobytes).

local IS_LUNE = game == nil

local J, modelText, specText, collect, pause, writeOut
if IS_LUNE then
	local fs = require("@lune/fs")
	J = require("../../roblox/JacGameBrain")
	modelText = fs.readFile("starters/models/racing.json")
	specText = fs.readFile("starters/racing.json")
	collect = function()
		-- Lune, like Roblox, does not let a script force a collection (collectgarbage only counts)
		require("@lune/task").wait(3)
	end
	pause = function() end
	writeOut = function(label, text)
		if not fs.isDir("perf/roblox/results") then
			fs.writeDir("perf/roblox/results")
		end
		fs.writeFile("perf/roblox/results/" .. label .. ".json", text)
	end
else
	local SS = game:GetService("ServerStorage")
	J = require(SS:WaitForChild("JacGameBrain"))
	modelText = SS.PerfData.RacingModel.Value
	specText = SS.PerfData.RacingSpec.Value
	collect = function()
		-- Roblox does not let a script force a collection: give the incremental collector time to catch up
		task.wait(3)
	end
	pause = function()
		task.wait()
	end
	writeOut = function() end
end

local clock = os.clock

local function median(t)
	table.sort(t)
	local n = #t
	if n % 2 == 1 then
		return t[(n + 1) // 2]
	end
	return (t[n // 2] + t[n // 2 + 1]) / 2
end

local function p99(t)
	table.sort(t)
	return t[math.max(1, math.ceil(#t * 0.99))]
end

local function round(v, places)
	local m = 10 ^ (places or 3)
	return math.floor(v * m + 0.5) / m
end

-- The public record of a brain's plan and next look time: brain:state() (the documented save of a match in progress).
local function lookState(b)
	local st = b:state()
	return st.next_think, st.current
end

local function run(opts)
	opts = opts or {}
	local out = { engine = if IS_LUNE then "Lune (standalone Luau)" else "Roblox Studio", runtime_version = J.VERSION,
		engine_version = opts.engine_version or (if IS_LUNE then "unknown" else version()),
		build = if IS_LUNE then "interpreter: Lune runs the Luau VM outside Roblox (not a Roblox server)"
			else "editor: Studio playtest, Server data model (a local test server on this PC); a live Roblox server's hardware differs",
		hardware = opts.hardware or "not given", cpu_load_before_percent = opts.cpu_load_before_percent,
		date = os.date("!%Y-%m-%dT%H:%M:%SZ"), label = opts.label, protocol = "perf/PROTOCOL.md, plain brains on hard (tightened version)" }
	local file = J.jsonDecode(modelText)
	local model, tags = file.model, file.provenance.tags
	local spec = J.jsonDecode(specText)
	out.model = { features = #model.features, options = 0, name = "starters/models/racing.json (the Racing sample model)" }
	for _ in model.options do
		out.model.options += 1
	end
	local function newBrain(seed, m)
		return J.Brain.new(m or model, "hard", { seed = seed })
	end
	local function newPersonalityBrain(seed)
		return J.Brain.new(model, "hard", { seed = seed, profile = J.Personality.preset("strategist"), tags = tags })
	end
	local match = J.Match.new(spec, 7)
	local features = match:observeAgent(0, 0, {})
	local allowed = match:allowed(0, 0, {})

	-- 1. init --------------------------------------------------------------------------------------------------
	for _ = 1, 50 do
		J.jsonDecode(modelText)
	end
	local loads = {}
	for _ = 1, 600 do
		local t0 = clock()
		local f = J.jsonDecode(modelText)
		loads[#loads + 1] = (clock() - t0) * 1e6
		assert(f.model ~= nil)
	end
	for i = 1, 200 do
		newBrain(i)
	end
	local news = {}
	for i = 1, 1000 do
		local t0 = clock()
		local b = newBrain(i)
		news[#news + 1] = (clock() - t0) * 1e6
		assert(b ~= nil)
	end
	local batches = {}
	for rep = 1, 7 do
		local t0 = clock()
		local keep = table.create(1000)
		for i = 1, 1000 do
			keep[i] = newBrain(rep * 1000 + i)
		end
		batches[#batches + 1] = (clock() - t0) * 1000
	end
	out.init = { model_load_us = round(median(loads)), model_load_p99_us = round(p99(loads)), loads = 600,
		brain_new_us = round(median(news)), brain_new_p99_us = round(p99(news)), brains_1000_ms = round(median(batches)),
		note = "model_load_us: JSON text to model table (jsonDecode), median of 600; brains_1000_ms: median of 7 batches; plain brains, hard" }
	pause()

	-- 2. preprocess ------------------------------------------------------------------------------------------
	for _ = 1, 2000 do
		match:observeAgent(0, 0, {})
	end
	local obs = table.create(20000)
	for i = 1, 20000 do
		local t0 = clock()
		local f = match:observeAgent(0, 0, {})
		obs[i] = (clock() - t0) * 1e6
		assert(f ~= nil)
	end
	out.preprocess = { observe_us = round(median(obs)), observe_p99_us = round(p99(obs)), calls = 20000,
		note = "Match:observeAgent(0, 0, choices) on the Racing starter, seed 7 (the starter's observations)" }
	pause()

	-- 3. inference -------------------------------------------------------------------------------------------
	-- A look is forced by calling think with the clock at the brain's next look time (read from brain:state() before
	-- the call, outside the timing); it counts as a look when the next look time moved or the plan changed.
	local N = 100000
	local function lookTimes(b, count)
		b:think(features, 0, allowed, true) -- opens
		local times, looked = table.create(count), 0
		for i = 1, count + 5000 do
			local nt, cur = lookState(b)
			local t0 = clock()
			b:think(features, nt, allowed, true)
			local dt = (clock() - t0) * 1e6
			local nt2, cur2 = lookState(b)
			if i > 5000 then
				times[i - 5000] = dt
				if nt2 ~= nt or cur2 ~= cur then
					looked += 1
				end
			end
		end
		return times, looked
	end
	local looks, looked = lookTimes(newBrain(11), N)
	local b = newBrain(12)
	b:think(features, 0, allowed, true)
	local waitAt = 0.5 * (select(1, lookState(b))) -- before the next look time
	local waits, waited = table.create(N), 0
	for i = 1, N + 5000 do
		local nt, cur = lookState(b)
		local t0 = clock()
		b:think(features, waitAt, allowed, true)
		local dt = (clock() - t0) * 1e6
		local nt2, cur2 = lookState(b)
		if i > 5000 then
			waits[i - 5000] = dt
			if nt2 == nt and cur2 == cur then
				waited += 1
			end
		end
	end
	local plooks, plooked = lookTimes(newPersonalityBrain(13), N)
	out.inference = { look_us = round(median(looks)), look_p99_us = round(p99(looks)), wait_us = round(median(waits)),
		wait_p99_us = round(p99(waits)), look_personality_us = round(median(plooks)), look_personality_p99_us = round(p99(plooks)),
		calls_each = N, looked_calls = looked, waiting_calls = waited, personality_looked_calls = plooked,
		how_forced = "think is called with the clock at the brain's next look time, read from the public brain:state().next_think before the call (outside the timing); a call counts as a look when next_think moved or the plan changed. Wait calls use a clock time before the next look time.",
		personality_profile = "strategist" }
	pause()

	-- 4. memory ----------------------------------------------------------------------------------------------
	local perBrain, perModel = {}, {}
	collect()
	for rep = 1, 9 do
		local before = gcinfo()
		local keep = table.create(1000)
		for i = 1, 1000 do
			keep[i] = newBrain(i)
		end
		local after = gcinfo()
		perBrain[#perBrain + 1] = (after - before) * 1024 / 1000
		keep = nil
		before = gcinfo()
		local models = table.create(100)
		for i = 1, 100 do
			models[i] = J.jsonDecode(modelText).model
		end
		after = gcinfo()
		perModel[#perModel + 1] = (after - before) * 1024 / 100
		models = nil
		if rep % 3 == 0 then
			collect()
		end
	end
	collect()
	local before10k = gcinfo()
	local keep10k = table.create(10000)
	for i = 1, 10000 do
		keep10k[i] = newBrain(i)
	end
	local per10k = (gcinfo() - before10k) * 1024 / 10000
	keep10k = nil
	out.memory = { bytes_per_brain = math.floor(median(perBrain) + 0.5), model_bytes = math.floor(median(perModel) + 0.5),
		bytes_per_brain_from_10000 = math.floor(per10k + 0.5),
		counter = "gcinfo() (Luau heap, KB) just before and just after making the objects, which stay alive; a script cannot force a collection here, so the growth can include short-lived garbage made while building them, and the collector can also free older garbage in between, so single samples are noisy: median of 9 samples of 1,000 brains, plus one sample of 10,000 brains",
		samples_bytes_per_brain = perBrain }
	pause()

	-- 5. scheduling ------------------------------------------------------------------------------------------
	local probe = newBrain(1)
	probe:think(features, 0, allowed, true)
	local interval = (lookState(probe))
	local function scaled(factor)
		local m = J.jsonDecode(modelText).model
		for _, w in m.options do
			for j = 1, #w do
				w[j] *= factor
			end
		end
		return m
	end
	local function schedule(models, staggered)
		local n = 1000
		local brains, startAt = table.create(n), table.create(n)
		local due, count, started = table.create(n, 0), table.create(n, 0), table.create(n, false)
		for i = 1, n do
			brains[i] = newBrain(1000 + i, models[(i - 1) % #models + 1])
			startAt[i] = if staggered then interval * (i - 1) / n else 0
		end
		local prevNt, prevCur = table.create(n, 0), table.create(n, false)
		local tickTimes, busiest, maxDelay = table.create(600), 0, 0
		for k = 0, 599 do
			local t = k * 0.1
			local t0 = clock()
			for i = 1, n do
				if started[i] or startAt[i] <= t + 1e-9 then
					started[i] = true
					brains[i]:think(features, t, allowed, true)
				end
			end
			tickTimes[k + 1] = (clock() - t0) * 1000
			local looksThisTick = 0
			for i = 1, n do
				if started[i] then
					local nt, cur = lookState(brains[i])
					if nt ~= prevNt[i] or cur ~= prevCur[i] then
						looksThisTick += 1
						count[i] += 1
						if prevCur[i] then -- not the first call
							maxDelay = math.max(maxDelay, t - due[i])
						end
						due[i] = nt
						prevNt[i], prevCur[i] = nt, cur
					end
				end
			end
			busiest = math.max(busiest, looksThisTick)
		end
		local lo, hi, sum, worst = math.huge, -math.huge, 0, 0
		for i = 1, n do
			lo, hi = math.min(lo, count[i]), math.max(hi, count[i])
		end
		for _, v in tickTimes do
			sum += v
			worst = math.max(worst, v)
		end
		-- a look runs in the first tick at or after it is due and the next one is timed from there, so a brain looks once
		-- per look interval rounded up to whole ticks; a staggered start costs at most one look
		local effective = math.ceil(interval / 0.1 - 1e-9) * 0.1
		local need = math.floor(60 / effective + 1e-9) - (if staggered then 1 else 0)
		return { tick_mean_ms = round(sum / #tickTimes), tick_max_ms = round(worst), looks_busiest_tick = busiest,
			max_delay_s = round(maxDelay, 6), looks_min = lo, looks_max = hi, fair = lo >= need, looks_needed = need,
			effective_interval_s = round(effective, 6) }
	end
	local three = { model, scaled(0.9), scaled(1.1) }
	out.scheduling = { look_interval_s = round(interval, 6), ticks = 600, tick_s = 0.1, agents = 1000,
		note = "plain brains on hard; every started agent calls think every tick with the same observation (preprocess is measured above); the first call opens the brain and counts as a look; a look is counted when brain:state().next_think moved or the plan changed; three models = the sample model plus copies with every weight times 0.9 and 1.1 (334, 333, 333 agents); staggered: brain i of n makes its first call in the first tick at or after i/n of one look interval; fair = looks_min >= looks_needed, where looks_needed = floor(60 s / look interval rounded up to whole 0.1 s ticks), less one for the staggered start" }
	out.scheduling.one_model_synchronous = schedule({ model }, false)
	pause()
	out.scheduling.one_model_staggered = schedule({ model }, true)
	pause()
	out.scheduling.three_models_synchronous = schedule(three, false)
	pause()
	out.scheduling.three_models_staggered = schedule(three, true)
	pause()

	-- 6. full_game -------------------------------------------------------------------------------------------
	local seats = {
		{ { kind = "brain", model = model, tags = tags, difficulty = "hard", seed = 1 } },
		{ { kind = "brain", model = model, tags = tags, difficulty = "hard", seed = 2 } },
	}
	for _ = 1, 5 do
		J.play(spec, 7, seats)
	end
	local plays, ticks = {}, 0
	for _ = 1, 30 do
		local t0 = clock()
		local rec = J.play(spec, 7, seats)
		plays[#plays + 1] = (clock() - t0) * 1000
		ticks = rec.ticks_played
	end
	local mm = median(plays)
	out.full_game = { match_ms = round(mm, 4), match_p99_ms = round(p99(plays), 4), plays = 30, ticks = ticks,
		ticks_per_second = math.floor(ticks / (mm / 1000) + 0.5), note = "JacGameBrain.play (the runtime's own runner), Racing, seed 7, both seats the sample model on hard (plain brains)" }
	pause()

	-- 7. overload --------------------------------------------------------------------------------------------
	local overTimes, allLooked = {}, true
	for rep = 0, 21 do -- rep 0 is the warm-up
		local many, before = table.create(10000), table.create(10000)
		for i = 1, 10000 do
			local br = newBrain(50000 + i)
			br:think(features, 0, allowed, true)
			many[i] = br
			before[i] = (lookState(br))
		end
		local tOver = before[1] -- every brain's next look time (they all opened at 0)
		local t0 = clock()
		for i = 1, 10000 do
			many[i]:think(features, tOver, allowed, true)
		end
		local ms = (clock() - t0) * 1000
		if rep > 0 then
			overTimes[#overTimes + 1] = ms
			for i = 1, 10000 do
				if (lookState(many[i])) == before[i] then
					allLooked = false
				end
			end
		end
		pause()
	end
	out.overload = { brains = 10000, tick_ms = round(median(overTimes)), tick_p99_ms = round(p99(overTimes)), repetitions = #overTimes,
		all_looked = allLooked, note = "fresh brains each repetition, one warm-up repetition first; the clock is at every brain's next look time" }
	local text = J.jsonEncode(out)
	writeOut(opts.label or "run", text)
	return text
end

if IS_LUNE then
	local process = require("@lune/process")
	local label = process.args[1] or "lune-run"
	local env = process.env
	print(run({ label = label, engine_version = env.PERF_ENGINE_VERSION, hardware = env.PERF_HARDWARE,
		cpu_load_before_percent = tonumber(env.PERF_CPU_LOAD or "") }))
	return nil
end
return run
