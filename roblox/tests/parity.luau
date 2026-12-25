-- Replays tests/fixtures/parity.json through the Luau runtime and checks every score and decision against the
-- Python reference.   lune run roblox/tests/parity tests/fixtures/parity.json
local fs = require("@lune/fs")
local serde = require("@lune/serde")
local process = require("@lune/process")
local JacGameBrain = require("../JacGameBrain")

local TOL = 1e-9
local fails, checks = 0, 0

local function check(ok: boolean, what: string)
	checks += 1
	if not ok then
		fails += 1
		if fails <= 25 then
			print("FAIL " .. what)
		end
	end
end

local function count(t: { [any]: any }): number
	local n = 0
	for _ in t do
		n += 1
	end
	return n
end

local function runCase(model: any, c: any, name: string)
	local mem = if c.memory then JacGameBrain.Memory.new(c.memory) else nil
	local b = JacGameBrain.Brain.new(model, c.style, c.seed, mem)
	for i, st in c.steps do
		local sc = b:score(st.x, st.allowed)
		local want = c.expect[i]
		check(count(sc) == count(want.scores), string.format("%s step %d: score count", name, i))
		for id, v in want.scores do
			check(sc[id] ~= nil and math.abs(sc[id] - v) <= TOL,
				string.format("%s step %d score %s: %s want %s", name, i, id, tostring(sc[id]), tostring(v)))
		end
		local canSwitch = if st.can_switch == nil then true else st.can_switch
		local r = b:think(st.x, st.t, st.allowed, canSwitch)
		if want.receipt == nil then
			check(r == nil, string.format("%s step %d: decided %s, want nothing", name, i, if r then r.text else ""))
		else
			check(r ~= nil, string.format("%s step %d: no decision, want %s", name, i, want.receipt.text))
			if r then
				check(r.option == want.receipt.option and r.kind == want.receipt.kind and r.text == want.receipt.text,
					string.format("%s step %d: %s / want %s", name, i, r.text, want.receipt.text))
			end
		end
	end
	check(b.current == c.final_state.current and b.rngS == c.final_state.rng, name .. " final state")
	if c.final_state.story_len ~= nil then
		check(#b.story == c.final_state.story_len, name .. " story length")
		if c.final_state.last_text ~= nil then
			check(b.story[#b.story].text == c.final_state.last_text, name .. " last receipt")
		end
	end
end

local path = process.args[1] or "tests/fixtures/parity.json"
local d = serde.decode("json", fs.readFile(path))

local rb = JacGameBrain.Brain.new(d.model, "normal", d.rng.seed)
for _, v in d.rng.first do
	check(rb:_next() == v, "rng sequence")
end
for k, c in d.cases do
	runCase(c.model or d.model, c, "case " .. (k - 1))
end
runCase(d.advantage_case.model, d.advantage_case, "advantage")

-- save and restore mid-match
local c0 = d.cases[3]
local b1 = JacGameBrain.Brain.new(d.model, c0.style, c0.seed)
local b2 = nil
for i, st in c0.steps do
	if i == math.floor(#c0.steps / 2) + 1 then
		b2 = JacGameBrain.Brain.new(d.model, c0.style, 1)
		b2:restore(serde.decode("json", serde.encode("json", b1:state())))
	end
	local r1 = b1:think(st.x, st.t)
	if b2 then
		local r2 = b2:think(st.x, st.t)
		check((r1 == nil) == (r2 == nil) and (r1 == nil or r1.text == r2.text), "restore step " .. i)
	end
end

print(string.format("PARITY luau: %d checks, %d failed", checks, fails))
process.exit(if fails > 0 then 1 else 0)
