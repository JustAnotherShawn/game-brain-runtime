--!nonstrict
-- A game developer's own tick-by-tick loop, written only against the public starter-match API (no Runner, no play):
--   local m = JacGameBrain.Match.new(spec, seed)
--   each tick: for each side in m:acting(), for each agent k: allowed = m:allowed(i, k, taken),
--              features = m:observeAgent(i, k, choices), the game's own agent picks, choices["i:k"] = pick
--   then m:step(choices)
-- It replays every match of tests/fixtures/sims.json (including the sports team starter, whose agents read
-- mate_<option> features) and compares, tick by tick, every agent's features, the choices and every decision's receipt
-- with the reference record, then the result. Prints one line:
--   TICKLOOP sims: <n> checked, <failed> failed
-- Studio: require(ServerStorage.JacGameBrainTests.JacGameBrainTickLoop).run(J, simsFixtureTable)
-- Lune:   lune run roblox/tests/tick_loop [tests/fixtures]

local TickLoop = {}

local TOL = 1e-9

local function near(a, b)
	return type(a) == "number" and type(b) == "number" and (math.abs(a - b) <= TOL or math.abs(a - b) <= TOL * math.abs(b))
end

local function sameMap(a, b)
	a, b = a or {}, b or {}
	for k, v in a do
		local w = b[k]
		if type(v) == "number" then
			if not near(v, w) then
				return false
			end
		elseif v ~= w then
			return false
		end
	end
	for k in b do
		if a[k] == nil then
			return false
		end
	end
	return true
end

-- One agent of the developer's game: a brain, a fixed option, random picks or an explorer (as the fixture's seats).
local function newAgent(J, a, g)
	if a.kind == "brain" then
		return { kind = "brain", brain = J.Brain.new(g.model, a.difficulty or "normal", { seed = a.seed or 1,
			profile = a.profile, tags = g.tags, fallback = a.fallback, trace = true }) }
	elseif a.kind == "fixed" then
		return { kind = "fixed", option = a.option }
	elseif a.kind == "random" then
		return { kind = "random", rng = J.Rng.new(a.seed) }
	end
	return { kind = "explorer", rng = J.Rng.new(a.seed), switch = a.switch or 0.25, every = math.max(1, a.every or 1) }
end

function TickLoop.run(J, fx)
	local ctx = { checked = 0, failed = 0, failures = {} }
	local function note(ok, what)
		ctx.checked += 1
		if not ok then
			ctx.failed += 1
			if #ctx.failures < 20 then
				table.insert(ctx.failures, what)
			end
		end
	end
	local observe = J.Match.observeAgent
	note(observe ~= nil, "the starter match has no observeAgent(i, k, choices)")
	if observe == nil then
		return ctx
	end
	for _, g in fx.games do
		for _, mt in g.matches do
			local at = string.format("%s seed %d", g.id, mt.seed)
			local rec = mt.record
			local m = J.Match.new(g.spec, mt.seed)
			local aps = m.agentsPerSide
			local agents = {}
			for i, side in mt.seats do
				agents[i] = {}
				for k, a in side do
					agents[i][k] = newAgent(J, a, g)
				end
			end
			local n, d = 0, 0
			while true do
				local want = rec.ticks[n + 1]
				local choices = {}
				for _, i in m:acting() do
					local taken = {}
					for k = 0, aps - 1 do
						local key = string.format("%d:%d", i, k)
						local allowed = m:allowed(i, k, taken)
						local feats = m:observeAgent(i, k, choices)
						local wi = want and want.inputs[key]
						note(wi ~= nil and sameMap(feats, wi.features), at .. " tick " .. n .. " " .. key .. " features")
						local ag = agents[i + 1][k + 1]
						local pick = nil
						if ag.kind == "brain" then
							local b = ag.brain
							local r = if b.current == nil then b:open(feats, m.t, allowed) else b:think(feats, m.t, allowed, true)
							if r ~= nil then
								d += 1
								local wd = rec.decisions[d]
								note(wd ~= nil and wd.tick == n and wd.seat == key and wd.receipt.kind == r.kind
									and wd.receipt.option == r.option and wd.receipt.text == r.text and wd.receipt.why == r.why
									and sameMap(r.raw, wd.receipt.raw) and sameMap(r.utility, wd.receipt.utility),
									at .. " decision " .. d .. " (tick " .. n .. " " .. key .. ")")
							end
							pick = if b.current ~= nil and table.find(allowed, b.current) then b.current else nil
						elseif ag.kind == "fixed" then
							pick = if table.find(allowed, ag.option) then ag.option else nil
						elseif ag.kind == "random" then
							pick = if #allowed > 0 then allowed[ag.rng:randi(#allowed) + 1] else nil
						elseif #allowed > 0 then
							local keep = ag.cur ~= nil and table.find(allowed, ag.cur) ~= nil
							if not keep or (n % ag.every == 0 and ag.rng:randf() < ag.switch) then
								ag.cur = allowed[ag.rng:randi(#allowed) + 1]
							end
							pick = ag.cur
						end
						if pick ~= nil then
							choices[key] = pick
							if g.spec.options[pick].exclusive then
								table.insert(taken, pick)
							end
						end
					end
				end
				note(want ~= nil and sameMap(choices, want.choices), at .. " tick " .. n .. " choices")
				n += 1
				if m:step(choices) then
					break
				end
			end
			note(n == rec.ticks_played, at .. " ticks " .. n .. ", want " .. tostring(rec.ticks_played))
			note(d == #rec.decisions, at .. " decisions " .. d .. ", want " .. #rec.decisions)
			local res = m:result()
			local w = rec.result.winner
			note((res.winner == nil and (w == nil or w == J.null)) or res.winner == w, at .. " winner")
			local okScores = true
			for s, v in rec.result.scores do
				if v ~= J.null and not near(res.scores[s], v) then
					okScores = false
				end
			end
			note(okScores, at .. " scores")
		end
	end
	return ctx
end

return TickLoop
