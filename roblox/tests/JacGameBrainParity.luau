--!nonstrict
-- Replays the five reference fixtures through the Luau runtime and prints one line per fixture:
--
--   PARITY <fixture>: <n> checked, <failed> failed
--
-- Numbers compare with a tolerance of 1e-9 (absolute or relative), objects by key set and values (key order does not
-- matter), strings, option ids and booleans exactly. A JSON null compares equal to a missing key, because a Luau
-- table cannot hold nil; inside arrays (where a position matters) the runtime keeps JacGameBrain.null.
--
-- It needs no Roblox API: pass the runtime and a function that returns a fixture's JSON text by name.
--   Studio:  require(ServerStorage.JacGameBrainTests.JacGameBrainParity).runAll(
--                require(ServerStorage.JacGameBrain), getFixtureText, task.wait)
-- (the test place's RunParity helper does this; see roblox/README.md).

local Parity = {}

local TOL = 1e-9
local MAX_REPORTED = 20

local function newContext(name: string)
	return { name = name, checked = 0, failed = 0, failures = {} }
end

local function note(ctx, ok: boolean, what: string)
	ctx.checked += 1
	if not ok then
		ctx.failed += 1
		if #ctx.failures < MAX_REPORTED then
			table.insert(ctx.failures, what)
		end
	end
end

local function short(v: any): string
	if type(v) == "table" then
		return "<table>"
	end
	return tostring(v)
end

-- Compares got (from the runtime) with want (decoded from the fixture).
local function compare(J, ctx, got: any, want: any, path: string)
	local NULL = J.null
	local wantNull = want == nil or want == NULL
	if wantNull then
		note(ctx, got == nil or got == NULL, path .. ": got " .. short(got) .. ", want null")
		return
	end
	local tw = type(want)
	if tw == "number" then
		local ok = type(got) == "number"
		if ok then
			local d = math.abs(got - want)
			ok = d <= TOL or d <= TOL * math.abs(want)
		end
		note(ctx, ok, path .. ": got " .. short(got) .. ", want " .. tostring(want))
	elseif tw == "string" or tw == "boolean" then
		note(ctx, got == want, path .. ": got " .. short(got) .. ", want " .. tostring(want))
	elseif tw == "table" then
		if type(got) ~= "table" or got == NULL then
			note(ctx, false, path .. ": got " .. short(got) .. ", want a table")
			return
		end
		local mt = getmetatable(want)
		if mt ~= nil and mt == getmetatable(J.array()) then
			local nw, ng = #want, #got
			note(ctx, nw == ng, string.format("%s: length %d, want %d", path, ng, nw))
			for i = 1, math.min(nw, ng) do
				compare(J, ctx, got[i], want[i], string.format("%s[%d]", path, i - 1))
			end
			return
		end
		-- an object: the same keys (ignoring nulls), then each value
		local extra, missing = {}, {}
		for k, v in got do
			if v ~= NULL and (want[k] == nil or want[k] == NULL) then
				table.insert(extra, tostring(k))
			end
		end
		for k, v in want do
			if v ~= NULL and (got[k] == nil or got[k] == NULL) then
				table.insert(missing, tostring(k))
			end
		end
		table.sort(extra)
		table.sort(missing)
		note(ctx, #extra == 0 and #missing == 0, string.format("%s: keys differ (extra: %s; missing: %s)", path,
			table.concat(extra, ","), table.concat(missing, ",")))
		for k, v in want do
			if v ~= NULL and got[k] ~= nil then
				compare(J, ctx, got[k], v, path .. "." .. tostring(k))
			end
		end
	else
		note(ctx, false, path .. ": unexpected fixture value")
	end
end

local function finishLine(ctx): string
	return string.format("PARITY %s: %d checked, %d failed", ctx.name, ctx.checked, ctx.failed)
end

-- parity.json: brain v1 ----------------------------------------------------------------------------------------

local function runV1Case(J, ctx, model, c, name: string)
	local mem = if c.memory then J.Memory.new(c.memory) else nil
	local b = J.Brain.new(model, c.style, c.seed, mem)
	for i, st in c.steps do
		local want = c.expect[i]
		local sc = b:score(st.x, st.allowed)
		compare(J, ctx, sc, want.scores, string.format("%s step %d scores", name, i - 1))
		local canSwitch = if st.can_switch == nil then true else st.can_switch
		local r = b:think(st.x, st.t, st.allowed, canSwitch)
		compare(J, ctx, r, want.receipt, string.format("%s step %d receipt", name, i - 1))
	end
	local fs = c.final_state
	compare(J, ctx, b.current, fs.current, name .. " final current")
	compare(J, ctx, b.rngS, fs.rng, name .. " final rng")
	compare(J, ctx, #b.story, fs.story_len, name .. " story length")
	if fs.last_text ~= nil then
		compare(J, ctx, b.story[#b.story] and b.story[#b.story].text, fs.last_text, name .. " last receipt")
	end
end

function Parity.parity(J, d, yield)
	local ctx = newContext("parity")
	local r = J.Rng.new(d.rng.seed)
	local rb = J.Brain.new(d.model, "normal", d.rng.seed)
	for i, v in d.rng.first do
		compare(J, ctx, rb:_next(), v, "brain rng " .. i)
		compare(J, ctx, r:next(), v, "Rng " .. i)
	end
	for k, c in d.cases do
		runV1Case(J, ctx, c.model or d.model, c, "case " .. (k - 1))
		if yield and k % 6 == 0 then
			yield()
		end
	end
	runV1Case(J, ctx, d.advantage_case.model, d.advantage_case, "advantage")
	-- save and restore mid-match (through JSON text, as a game would keep it)
	local c0 = d.cases[3]
	local b1 = J.Brain.new(d.model, c0.style, c0.seed)
	local b2 = nil
	for i, st in c0.steps do
		if i == math.floor(#c0.steps / 2) + 1 then
			b2 = J.Brain.new(d.model, c0.style, 1)
			b2:restore(J.jsonDecode(J.jsonEncode(b1:state())))
		end
		local r1 = b1:think(st.x, st.t)
		if b2 then
			local r2 = b2:think(st.x, st.t)
			note(ctx, (r1 == nil) == (r2 == nil) and (r1 == nil or r1.text == r2.text), "restore step " .. i)
		end
	end
	return ctx
end

-- profiles.json: personality and brain v2 ----------------------------------------------------------------------

local KEEP = { "t", "kind", "option", "from", "fallback", "retained", "why", "best_raw", "profile", "difficulty", "text" }

local function slimReceipt(J, r)
	if r == nil then
		return nil
	end
	local out = {}
	for _, k in KEEP do
		if r[k] ~= nil then
			out[k] = r[k]
		end
	end
	out.raw = r.raw or {}
	out.utility = r.utility or {}
	local alts = J.array()
	for i, a in r.alternatives or {} do
		alts[i] = a.option
	end
	out.alternatives = alts
	return out
end

function Parity.profiles(J, d, yield)
	local ctx = newContext("profiles")
	local decisions = 0
	for k, c in d.cases do
		local path = string.format("case%d:%s:%s", k - 1, c.preset, c.difficulty)
		local b = J.Brain.new(d.model, c.difficulty, { seed = c.seed, memory = c.memory, counters = d.counters,
			profile = c.profile, tags = d.tags, fallback = c.fallback, trace = true })
		compare(J, ctx, b.style, c.style, path .. " style")
		for i, st in c.steps do
			local want = c.expect[i]
			local canSwitch = if st.can_switch == nil then true else st.can_switch
			local r = b:think(st.x, st.t, st.allowed, canSwitch)
			if r ~= nil then
				decisions += 1
			end
			compare(J, ctx, slimReceipt(J, r), want.receipt, string.format("%s step%d receipt", path, i - 1))
			compare(J, ctx, b.lastCheck, want.check, string.format("%s step%d check", path, i - 1))
		end
		compare(J, ctx, b.current, c.final.current, path .. " final current")
		compare(J, ctx, b.rngS, c.final.rng, path .. " final rng")
		compare(J, ctx, #b.trace, c.final.trace_len, path .. " trace length")
		if yield and k % 6 == 0 then
			yield()
		end
	end
	note(ctx, decisions >= 60, "only " .. decisions .. " decisions compared")
	-- presets and checks
	for _, pid in J.Personality.PRESET_IDS do
		local p = J.Personality.preset(pid)
		note(ctx, #J.Personality.check(p) == 0, "preset " .. pid .. " passes its check")
	end
	local bad = J.Personality.check({ format = "jac-game-profile/1", traits = { aggression = 2, luck = 0.5 },
		prefer = { rush = 0.5 }, avoid = { rush = 0.5 }, memory_mode = "sometimes", timing = { commit = -1 } }, { rush = true })
	-- the reference's check reports: aggression out of range, unknown trait luck, rush both preferred and avoided,
	-- memory_mode, negative commit (in that order)
	local wantBad = { "trait aggression must be a number from 0 to 1", "unknown trait luck",
		"rush is both preferred and avoided: keep it in one list", "memory_mode must be auto, on or off",
		"timing commit must be a number of seconds, 0 or more" }
	compare(J, ctx, bad, J.array(wantBad), "bad profile problems")
	return ctx
end

-- rosters.json: roster and the General ------------------------------------------------------------------------

local function slimStep(J, out)
	local function tuple(r, keys)
		local t = J.array()
		for i, key in keys do
			t[i] = if r[key] == nil then J.null else r[key]
		end
		return t
	end
	local overdue, grants, refused, decisions = J.array(), J.array(), J.array(), J.array()
	for i, o in out.overdue do
		overdue[i] = o.slot
	end
	for i, g in out.grants do
		grants[i] = tuple(g, { "slot", "resource", "amount" })
	end
	for i, r in out.refused do
		refused[i] = tuple(r, { "slot", "resource", "reason" })
	end
	for i, d in out.decisions do
		local r = d.receipt
		local why = (r and r.why) or (d.check and d.check.why)
		local directive = nil
		if d.directive then
			directive = d.directive.directive or ("expired:" .. d.directive.expired)
		end
		decisions[i] = { slot = d.slot, current = d.current, forced = d.forced, kind = r and r.kind, why = why,
			directive = directive, adjust = r and r.adjust, utility = r and r.utility }
	end
	return { t = out.t, skipped = out.skipped, overdue = overdue, grants = grants, refused = refused,
		decisions = decisions }
end

local function newTeam(J, f, roster)
	return J.Team.new(roster or f.roster, f.models, f.profiles)
end

local function playSteps(J, ctx, team, f, from: number, to: number, label: string)
	for k = from, to do
		local st = f.steps[k + 1]
		local out = team:step(st.t, st.obs, st.requests)
		compare(J, ctx, slimStep(J, out), f.expect[k + 1], label .. " step" .. k)
	end
end

function Parity.rosters(J, f, yield)
	local ctx = newContext("rosters")
	local team = newTeam(J, f)
	for k = 0, #f.steps - 1 do
		local st = f.steps[k + 1]
		local out = team:step(st.t, st.obs, st.requests)
		compare(J, ctx, slimStep(J, out), f.expect[k + 1], "step" .. k)
		if k == f.save_at then
			compare(J, ctx, team:state(), f.save, "save")
			-- the save survives JSON text, as a game would keep it
			compare(J, ctx, J.jsonDecode(J.jsonEncode(team:state())), f.save, "save as JSON")
		end
	end
	if yield then
		yield()
	end
	-- resume from the reference's save in a fresh team
	local fresh = newTeam(J, f)
	fresh:restore(f.save)
	playSteps(J, ctx, fresh, f, 100, 199, "resumed")
	-- a save never enters a team with other slots, or one bound to other versions
	local other = newTeam(J, f, f.restore_refused.roster)
	local ok, err = pcall(function()
		other:restore(f.save)
	end)
	note(ctx, not ok and err == f.restore_refused.problem, "restore refused: " .. tostring(err))
	local bound = newTeam(J, f)
	bound.binding = { slots = { ["red-general"] = { model = "v2" } } }
	local ok2, err2 = pcall(function()
		bound:restore(f.save)
	end)
	note(ctx, not ok2 and string.find(tostring(err2), "other versions", 1, true) ~= nil, "bound restore refused: " .. tostring(err2))
	if yield then
		yield()
	end
	-- the order groups and slots were registered in never changes a decision
	local function reversedCopy(list)
		local out = J.array()
		for i = #list, 1, -1 do
			table.insert(out, list[i])
		end
		return out
	end
	local grev = table.clone(f.roster)
	grev.groups = reversedCopy(f.roster.groups)
	playSteps(J, ctx, newTeam(J, f, grev), f, 0, #f.steps - 1, "group-reversed")
	if yield then
		yield()
	end
	local srev = table.clone(f.roster)
	srev.slots = reversedCopy(f.roster.slots)
	playSteps(J, ctx, newTeam(J, f, srev), f, 0, #f.steps - 1, "reversed")
	for i, case in f.invalid do
		compare(J, ctx, J.Roster.check(case.roster), case.problems, "invalid roster " .. (i - 1))
	end
	if yield then
		yield()
	end
	-- a bad save (one field changed or removed) is refused with the reference's words and changes nothing
	local function copyOf(v)
		return J.jsonDecode(J.jsonEncode(v))
	end
	for _, case in f.restore_bad or {} do
		local d = copyOf(f.save)
		local node = d
		for i = 1, #case.path - 1 do
			node = node[case.path[i]]
		end
		-- "remove", or a value (a JSON null value decodes to nil: the same as removing it in Luau)
		node[case.path[#case.path]] = if case.remove then nil else case.value
		local t = newTeam(J, f)
		local before = t:state()
		local ok, err = pcall(function()
			t:restore(d)
		end)
		note(ctx, not ok and err == case.problem, "bad save '" .. case.name .. "': got " .. tostring(if ok then "restored" else err)
			.. ", want " .. case.problem)
		compare(J, ctx, t:state(), before, "bad save '" .. case.name .. "' left the team unchanged")
	end
	-- absent current, due_since and memory are valid (budget is always written: see below)
	for _, path in { { "slots", "red-general", "brain", "current" }, { "slots", "red-general", "due_since" },
		{ "slots", "red-general", "memory" } } do
		local d = copyOf(f.save)
		local node = d
		for i = 1, #path - 1 do
			node = node[path[i]]
		end
		node[path[#path]] = nil
		local ok, err = pcall(function()
			newTeam(J, f):restore(d)
		end)
		note(ctx, ok, "a save without " .. table.concat(path, ".") .. " was refused: " .. tostring(err))
	end
	-- a save's budget of 0 means no limit: it restores as no limit, and state() then writes 0 again
	do
		local d = copyOf(f.save)
		d.budget = 0
		local t0 = newTeam(J, f)
		local ok, err = pcall(function()
			t0:restore(d)
		end)
		note(ctx, ok, "a save with budget 0 was refused: " .. tostring(err))
		note(ctx, ok and t0.budget == nil, "budget 0 restores as no limit, got " .. tostring(t0.budget))
		note(ctx, ok and t0:state().budget == 0, "state() after budget 0 writes " .. tostring(ok and t0:state().budget))
		local capped = newTeam(J, f)
		capped:restore(f.save)
		note(ctx, capped.budget == f.save.budget and capped:state().budget == f.save.budget,
			"a capped save restores its cap " .. tostring(f.save.budget))
	end
	-- one exact rule for amounts: whole_units and the counted amount, against the reference's list
	for _, a in f.amounts or {} do
		local whole, cnt = J.Roster.wholeUnits(a.amount), J.Roster.counted(a.amount)
		note(ctx, whole == a.whole, string.format("whole_units(%.17g): got %s, want %s", a.amount, tostring(whole), tostring(a.whole)))
		note(ctx, cnt == a.counted, string.format("counted(%.17g): got %.17g, want %.17g", a.amount, cnt, a.counted))
	end
	-- a bad explicit budget never makes a team: refused with the reference's words (after the runtime's prefix:
	-- Luau's "<caller>:<line>: " position and "JacGameBrain: ")
	for _, bb in f.budget_bad or {} do
		local ok, err = pcall(function()
			J.Team.new(f.roster, f.models, f.profiles, nil, nil, nil, bb.budget)
		end)
		local text = if ok then "created" else tostring(err)
		local at = string.find(text, "JacGameBrain: ", 1, true)
		local msg = if at then string.sub(text, at + #"JacGameBrain: ") else text
		note(ctx, not ok and msg == bb.problem, string.format("budget %.17g: got %s, want %s", bb.budget, text, bb.problem))
	end
	if f.budget_bad then
		local ok, err = pcall(function()
			return J.Team.new(f.roster, f.models, f.profiles, nil, nil, nil, 1000000000)
		end)
		note(ctx, ok, "a budget of exactly 1000000000 was refused: " .. tostring(err))
	end
	-- a team created with an explicit budget of 0 has no limit, like a restored save with budget 0
	if f.budget_zero then
		local bz = J.Team.new(f.roster, f.models, f.profiles, nil, nil, nil, 0)
		local st = f.steps[1]
		local out0 = bz:step(st.t, st.obs, st.requests)
		compare(J, ctx, #out0.decisions, f.budget_zero.decisions, "budget 0: decisions")
		compare(J, ctx, #out0.overdue, f.budget_zero.overdue, "budget 0: overdue")
		compare(J, ctx, bz:state().budget, f.budget_zero.state_budget, "budget 0: state() budget")
	end
	-- scheduling with the time tolerance: every 0.1 s, so the due time after the step at 0.2 is 0.1 + 0.2
	local tight = copyOf(f.roster)
	tight.budget = nil
	for _, sl in tight.slots do
		sl.every = 0.1
	end
	local tt = newTeam(J, f, tight)
	local obs0 = f.steps[1].obs
	for _, t in { 0.0, 0.1, 0.2 } do
		tt:step(t, obs0)
	end
	local out = tt:step(0.3, obs0)
	local decided = {}
	for _, dd in out.decisions do
		decided[dd.slot] = true
	end
	local missing = {}
	for _, sl in tight.slots do
		if not decided[sl.slot] then
			table.insert(missing, sl.slot)
		end
	end
	note(ctx, #missing == 0 and #out.overdue == 0, "every slot decides at 0.3 (due 0.1 + 0.2); not deciding: "
		.. table.concat(missing, ", "))
	return ctx
end

-- starters.json: the starter interpreter --------------------------------------------------------------------------

function Parity.starters(J, fx, yield)
	local ctx = newContext("starters")
	for _, game in fx.games do
		local spec = game.spec
		compare(J, ctx, J.Starter.check(spec), J.array(), spec.id .. " check")
		for _, mt in game.matches do
			local m = J.Match.new(spec, mt.seed)
			for n, tk in mt.ticks do
				local at = string.format("%s seed %d tick %d", spec.id, mt.seed, n - 1)
				local choices = tk.choices
				-- allowed, rebuilt with the exclusive options teammates had legally taken
				for key, want in tk.allowed do
					local i, a = string.match(key, "^(%d+):(%d+)$")
					i, a = tonumber(i), tonumber(a)
					local taken = {}
					for b = 0, a - 1 do
						local o = choices[string.format("%d:%d", i, b)]
						if o ~= nil then
							local legal = table.find(tk.allowed[string.format("%d:%d", i, b)], o) ~= nil
							if legal and spec.options[o].exclusive == true then
								table.insert(taken, o)
							end
						end
					end
					compare(J, ctx, m:allowed(i, a, taken), want, at .. " allowed " .. key)
				end
				for i = 0, m.n - 1 do
					compare(J, ctx, m:observe(i), tk.obs[tostring(i)], at .. " observe " .. i)
				end
				m:step(choices)
				compare(J, ctx, m.t, tk.t, at .. " time")
				for i = 0, m.n - 1 do
					compare(J, ctx, m.side[i + 1], tk.state[i + 1], at .. " state " .. i)
				end
				compare(J, ctx, m.shared, tk.shared, at .. " shared")
			end
			note(ctx, m.over, string.format("%s seed %d over", spec.id, mt.seed))
			compare(J, ctx, m:result(), mt.result, string.format("%s seed %d result", spec.id, mt.seed))
			compare(J, ctx, m.log, mt.log, string.format("%s seed %d log", spec.id, mt.seed))
		end
		if yield then
			yield()
		end
	end
	return ctx
end

-- sims.json: the match runner, training logs and replays ----------------------------------------------------------

function Parity.sims(J, fx, yield)
	local ctx = newContext("sims")
	local played = 0
	for _, g in fx.games do
		for _, mt in g.matches do
			local seats = {}
			for i, side in mt.seats do
				seats[i] = {}
				for k, a in side do
					local agent = table.clone(a)
					if agent.kind == "brain" then
						agent.model = g.model
						agent.tags = g.tags
					end
					seats[i][k] = agent
				end
			end
			local at = string.format("%s seed %d", g.id, mt.seed)
			local rec = J.play(g.spec, mt.seed, seats, { record = true, logEvery = 2 })
			-- the whole record: ticks (inputs, choices, fizzles, state), decisions (full receipts and checks),
			-- agents, result, log and the training record
			compare(J, ctx, rec, mt.record, at)
			-- the writers: replay JSON and the training line parse back to the same record
			compare(J, ctx, J.jsonDecode(J.replayJson(rec), true), mt.record, at .. " replay JSON")
			compare(J, ctx, J.jsonDecode(J.trainingJson(rec), true), mt.record.training, at .. " training line")
			played += 1
			if yield then
				yield()
			end
		end
	end
	note(ctx, played == 28, "played " .. played .. " matches, want 28")
	-- a team of different fixed options, and the full portable labels (explorer switch/every, brain fallback, profile
	-- and model signatures). Expected values computed by the Python reference (python/jac_game_brain/sim.py) for
	-- these seats: sports, seed 9, log_every 2.
	for _, g in fx.games do
		if g.id == "sports" then
			local profile = J.Personality.preset("strategist")
			profile.prefer = { press = 0.5 }
			profile.timing = { commit = 12.5 }
			local seats = {
				{ { kind = "explorer", seed = 7, switch = 0.3, every = 3 },
					{ kind = "brain", model = g.model, tags = g.tags, difficulty = "normal", seed = 41, profile = profile,
						fallback = "pass" } },
				{ { kind = "fixed", option = "reposition" }, { kind = "fixed", option = "pass" } },
			}
			local labels = {}
			for _, side in seats do
				for _, a in side do
					table.insert(labels, J.Sim.label(a))
				end
			end
			compare(J, ctx, table.concat(labels, "|"), "e:7:0.300000:3|b:normal:41:pass:strategist/adaptability=0.700000,"
				.. "aggression=0.500000,counter_strength=0.500000,memory=0.300000,patience=0.800000,risk=0.350000,"
				.. "switching=0.300000,variety=0.300000/press=0.500000//commit=12.500000/auto:4x10:1.573540|f:reposition|f:pass",
				"portable labels")
			local tr = J.play(g.spec, 9, seats, { logEvery = 2 }).training
			compare(J, ctx, tr.match, "sports-s9-130949422", "mixed fixed team: match id")
			compare(J, ctx, tr.winner, "seat0", "mixed fixed team: winner")
			compare(J, ctx, tr.length, 90, "mixed fixed team: length")
			compare(J, ctx, #tr.sides[1].rows, 90, "mixed fixed team: rows of seat0")
			compare(J, ctx, tr.sides[2], { team = "seat1", rows = J.array(), learn = false,
				fixed_team = J.array({ "pass", "reposition" }) }, "mixed fixed team: seat1")
			compare(J, ctx, J.jsonDecode(J.trainingJson(tr), true).sides[2].fixed_team, J.array({ "pass", "reposition" }),
				"mixed fixed team: written")
		end
	end
	return ctx
end

-- MatchLog (the 1.x log writer) still writes lines the trainer reads -------------------------------------------------

function Parity.matchLog(J)
	local ctx = newContext("matchlog")
	for m = 1, 3 do
		local log = J.MatchLog.new("m" .. m, { "red", "blue" })
		log.labels.rush = 'Café "rush"'
		log:setTags("red", { start = "north", faction = "DIR" })
		log.matchTags.map = "islands"
		log:row("red", 0, "rush", { army_share = 0.5, en_air = 0.25 })
		log:row("red", 30, "air_power", { army_share = 0.6, en_air = 1 / 3 })
		if m == 2 then
			log:setFixed("blue", "turtle")
		end
		local line = log:finish(if m == 3 then nil else "red", 61.5)
		local back = J.jsonDecode(line, true)
		note(ctx, back.match == "m" .. m and back.length == 61.5, "round trip " .. m)
		note(ctx, back.sides[1].tags.start == "north" and back.tags.map == "islands", "tags " .. m)
		note(ctx, back.sides[1].rows[2].x.en_air == 1 / 3, "exact numbers " .. m)
		note(ctx, #back.sides[2].rows == 0 and string.find(line, '"rows":[]', 1, true) ~= nil, "empty rows written as [] " .. m)
		note(ctx, (m == 3) == (string.find(line, '"winner":null', 1, true) ~= nil), "draw written as null " .. m)
		note(ctx, back.labels.rush == 'Café "rush"', "labels " .. m)
	end
	local function refused(f)
		return not pcall(f)
	end
	note(ctx, refused(function() J.MatchLog.new("x", { "a" }):row("a", 0, "bad id", {}) end), "bad option refused")
	note(ctx, refused(function() J.MatchLog.new("x", { "a" }):row("a", 0, "ok", { f = 0 / 0 }) end), "NaN refused")
	note(ctx, refused(function() J.MatchLog.new("x", { "a" }):finish("Red", 1) end), "unknown winner refused")
	note(ctx, refused(function() J.MatchLog.new("x", { "a" }):row("a", 0 / 0, "ok", {}) end), "NaN time refused")
	note(ctx, refused(function() J.MatchLog.new("x", { "a" }):setTags("A", { s = "n" }) end), "tags for an unknown team refused")
	note(ctx, refused(function() J.MatchLog.new("x", { "a" }):setTags("a", { s = "" }) end), "empty tag refused")
	note(ctx, J.tagText(1.0) == "1" and J.tagText(2.5) == nil and J.tagText(1e15) == nil, "numeric tags")
	note(ctx, refused(function() local l = J.MatchLog.new("x", { "a" }); l:row("a", 5, "ok", {}); l:row("a", 4, "ok", {}) end), "time order refused")
	note(ctx, refused(function() local l = J.MatchLog.new("x", { "a" }); l:row("a", 50, "ok", {}); l:finish("a", 10) end), "short length refused")
	return ctx
end

-- The comparator itself: differences must be caught (so a 0 above means something) -----------------------------------

function Parity.selfTest(J, simsFixture)
	local ctx = newContext("comparator")
	local function fails(got, want, what)
		local probe = newContext("probe")
		compare(J, probe, got, want, what)
		note(ctx, probe.failed > 0, "not caught: " .. what)
	end
	local function passes(got, want, what)
		local probe = newContext("probe")
		compare(J, probe, got, want, what)
		note(ctx, probe.failed == 0, "wrongly failed: " .. what .. " " .. table.concat(probe.failures, "; "))
	end
	fails(1.0, 1.0 + 1e-6, "number off by 1e-6")
	passes(1.0, 1.0 + 1e-12, "number within 1e-9")
	passes(1e6, 1e6 + 1e-4, "large number within the relative tolerance")
	fails("push", "pit", "different strings")
	fails(true, false, "different booleans")
	fails({ a = 1 }, { a = 1, b = 2 }, "missing key")
	fails({ a = 1, b = 2 }, { a = 1 }, "extra key")
	fails(J.array({ 1, 2 }), J.array({ 1 }), "longer array")
	fails(J.array({ 2, 1 }), J.array({ 1, 2 }), "array order")
	fails(nil, 0, "missing number")
	passes(nil, J.null, "nil against null")
	passes({ a = 1 }, { a = 1, b = J.null }, "absent key against null")
	if simsFixture then
		-- a real record with one receipt option changed must fail, and the unchanged one must pass
		local g = simsFixture.games[1]
		local mt = g.matches[1]
		local seats = {}
		for i, side in mt.seats do
			seats[i] = {}
			for k, a in side do
				local agent = table.clone(a)
				if agent.kind == "brain" then
					agent.model, agent.tags = g.model, g.tags
				end
				seats[i][k] = agent
			end
		end
		local rec = J.play(g.spec, mt.seed, seats, { record = true, logEvery = 2 })
		passes(rec, mt.record, "the real record")
		local d = rec.decisions[#rec.decisions]
		local old = d.receipt.option
		d.receipt.option = if old == "turtle" then "rush" else "turtle"
		fails(rec, mt.record, "a record with one receipt option changed")
		d.receipt.option = old
		local row = rec.training.sides[1].rows[1]
		row.x.bias = 1.0 + 1e-7
		fails(rec, mt.record, "a training row feature off by 1e-7")
	end
	return ctx
end

-- Running everything ---------------------------------------------------------------------------------------------

Parity.FIXTURES = { "parity", "profiles", "rosters", "starters", "sims" }

-- Runs one fixture from its JSON text. Returns the result line, the context (checked, failed, failures).
function Parity.run(J, name: string, text: string, yield: (() -> ())?)
	local d = J.jsonDecode(text)
	if yield then
		yield()
	end
	local ok, ctx = pcall(Parity[name], J, d, yield)
	if not ok then
		local c = newContext(name)
		c.failed = 1
		c.failures = { "crashed: " .. tostring(ctx) }
		ctx = c
	end
	return finishLine(ctx), ctx
end

-- Runs all five fixtures (and the MatchLog checks), printing FAIL lines and one PARITY line each. getText(name)
-- returns a fixture's JSON text. Returns the lines and the total of failures.
function Parity.runAll(J, getText: (string) -> string, yield: (() -> ())?)
	local lines, failed = {}, 0
	for _, name in Parity.FIXTURES do
		local t0 = os.clock()
		local line, ctx = Parity.run(J, name, getText(name), yield)
		for _, f in ctx.failures do
			print("FAIL " .. name .. ": " .. f)
		end
		line ..= string.format(" (%.1f s)", os.clock() - t0)
		print(line)
		table.insert(lines, line)
		failed += ctx.failed
	end
	local mctx = Parity.matchLog(J)
	for _, f in mctx.failures do
		print("FAIL matchlog: " .. f)
	end
	local mline = string.format("MATCHLOG luau: %d checked, %d failed", mctx.checked, mctx.failed)
	print(mline)
	table.insert(lines, mline)
	failed += mctx.failed
	local ok, sctx = pcall(Parity.selfTest, J, J.jsonDecode(getText("sims")))
	if not ok then
		sctx = { checked = 0, failed = 1, failures = { "crashed: " .. tostring(sctx) } }
	end
	for _, f in sctx.failures do
		print("FAIL comparator: " .. f)
	end
	local sline = string.format("SELFTEST comparator: %d checked, %d failed", sctx.checked, sctx.failed)
	print(sline)
	table.insert(lines, sline)
	failed += sctx.failed
	print(string.format("PARITY DONE: %d failed (JacGameBrain %s)", failed, J.VERSION))
	return lines, failed
end

return Parity
