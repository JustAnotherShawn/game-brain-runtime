--!nonstrict
-- Game Brain 2.0 for Roblox (Luau), from Just Another Classifier: a small decision layer for game AI.
--
-- Your AI keeps doing the work (moving, building, fighting). The brain only chooses which option to play
-- (a plan, a strategy, a stance) from a model trained on your own matches, and keeps a receipt for every
-- choice so players (and you) can see why.
--
-- Decisions are server-owned. Put this ModuleScript in ServerStorage and require it from a server Script in
-- ServerScriptService. Clients never run the brain: they only see the results the server replicates (an option id,
-- a receipt's text). Requiring it on a client during a running game is an error.
--
--   local ServerStorage = game:GetService("ServerStorage")
--   local JacGameBrain = require(ServerStorage.JacGameBrain)
--   local model = JacGameBrain.jsonDecode(ServerStorage.JacGameBrainData.Model.Value)
--   local brain = JacGameBrain.Brain.new(model, "hard", { seed = matchId,
--       profile = JacGameBrain.Personality.preset("rival"), memory = memoryForThisPlayer })
--   local plan = brain:open({ army_share = 0.5, en_air = 0.2 }, 0).option
--   -- then on every AI tick:
--   local change = brain:think(features, matchTime)   -- nil, or a receipt when it changes
--   if change then plan = change.option end           -- change.text says why
--
-- What is here (each part replays the reference fixtures exactly):
--   Brain (v1 styles, and v2 personalities: profiles, leans, timing precedence, receipts, checks, set_extra),
--   Personality (presets, check, apply), Memory, Roster/Team (the General: directives, budgets, resources,
--   saves), Starter (jac-game-starter/1 interpreter), Runner/play (bots playing a starter, training rows,
--   replays), MatchLog (trainer-format lines), jsonEncode/jsonDecode, replayJson/trainingJson.
--
-- Same math and same random numbers as the Python, Godot and Rust runtimes: one model, the same decisions.

local JacGameBrain = {}

JacGameBrain.VERSION = "2.0.0"
JacGameBrain.FORMAT = "jac-game-brain/1"
local RNG_M = 2147483647
-- Times are compared with this tolerance (one billionth of a second), in every runtime, so a due time that is a sum
-- of fractions (0.1 + 0.2) does not slip one step past the moment it was meant for.
local TIME_EPS = 1e-9
JacGameBrain.TIME_EPS = TIME_EPS
local PACE_BASE = 1200 -- the preset styles' timings suit matches of about this many seconds
local STORY_MAX = 64

-- Server only: decisions belong to the server. (Outside a running game, such as Studio's command bar or a test
-- runner, the check does nothing.)
do
	local ok, RunService = pcall(function()
		return (game :: any):GetService("RunService")
	end)
	if ok and RunService and RunService:IsRunning() and RunService:IsClient() and not RunService:IsServer() then
		error("JacGameBrain runs on the server only: keep it in ServerStorage and require it from a server Script", 2)
	end
end

export type Style = {
	rethink_every: number,
	commit: number,
	margin: number,
	opening: string,
	fair_floor: number,
	wildcard: number,
	reach: number,
	temperature: number,
	memory: boolean,
}

export type Receipt = { [string]: any }
export type CounterRule = { trait: string, above: number?, options: { string }, note: string? }

JacGameBrain.STYLES = {
	easy = { rethink_every = 0, commit = 0, margin = 0.05, opening = "variety", fair_floor = 0.3,
		wildcard = 0.5, reach = 0.45, temperature = 0.10, memory = false },
	normal = { rethink_every = 40, commit = 150, margin = 0.05, opening = "best", fair_floor = 0.3,
		wildcard = 0.3, reach = 0.3, temperature = 0.06, memory = false },
	hard = { rethink_every = 20, commit = 90, margin = 0.03, opening = "best", fair_floor = 0.3,
		wildcard = 0.15, reach = 0.25, temperature = 0.04, memory = true },
} :: { [string]: Style }

-- Helpers --------------------------------------------------------------------------------------------------------

-- Arrays that may be empty carry this metatable so the JSON writer writes [] (an unmarked empty table is {}).
local ARRAY_MT = {}
local function newArray(t: { any }?): { any }
	return setmetatable(t or {}, ARRAY_MT)
end
JacGameBrain.array = newArray

local function isArrayMarked(v: any): boolean
	local mt = getmetatable(v)
	return mt == ARRAY_MT or mt == "array"
end

-- JSON null where a position must be kept (inside arrays, such as a result's scores when a game has no score) and
-- in written replays. Everywhere else a missing value is nil.
local NULL = setmetatable({}, { __tostring = function()
	return "null"
end })
table.freeze(NULL)
JacGameBrain.null = NULL

local function isNull(v: any): boolean
	return v == nil or v == NULL
end

local function clamp(v: number, lo: number, hi: number): number
	if v < lo then
		return lo
	elseif v > hi then
		return hi
	end
	return v
end

local function sigmoid(z: number): number
	if z >= 0 then
		return 1 / (1 + math.exp(-z))
	end
	local e = math.exp(z)
	return e / (1 + e)
end

local function pct(v: number): number
	return math.floor(100 * v)
end

local function finite(v: any): boolean
	return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

local function isInt(v: any): boolean
	return finite(v) and math.floor(v) == v
end

-- Python's int(): toward zero.
local function trunc(v: number): number
	if v < 0 then
		return math.ceil(v)
	end
	return math.floor(v)
end

local function contains(list: { string }?, v: string): boolean
	if list == nil then
		return true
	end
	return table.find(list, v) ~= nil
end

local function sortedKeys(t: { [any]: any }?): { string }
	local keys = {}
	if t ~= nil then
		for k in t do
			table.insert(keys, k)
		end
	end
	table.sort(keys)
	return keys
end

local function copyArray(a: { any }?): { any }
	local out = newArray()
	if a ~= nil then
		for i, v in ipairs(a) do
			out[i] = v
		end
	end
	return out
end

local function shallow(t: { [any]: any }?): { [any]: any }
	local out = {}
	if t ~= nil then
		for k, v in t do
			out[k] = v
		end
	end
	return out
end

-- A deep copy without JSON nulls in objects (a save or receipt read from JSON).
local function denull(v: any): any
	if v == NULL then
		return nil
	end
	if type(v) ~= "table" then
		return v
	end
	local out = {}
	if isArrayMarked(v) then
		setmetatable(out, ARRAY_MT)
		for i, x in ipairs(v) do
			out[i] = if x == NULL then NULL else denull(x)
		end
		return out
	end
	for k, x in v do
		if x ~= NULL then
			out[k] = denull(x)
		end
	end
	return out
end
JacGameBrain.denull = denull

local function deepEqual(a: any, b: any): boolean
	if isNull(a) and isNull(b) then
		return true
	end
	if type(a) ~= "table" or type(b) ~= "table" then
		return a == b
	end
	for k, v in a do
		if not deepEqual(v, b[k]) then
			return false
		end
	end
	for k, v in b do
		if not isNull(v) and isNull(a[k]) then
			return false
		end
	end
	return true
end
JacGameBrain.deepEqual = deepEqual

-- JSON -----------------------------------------------------------------------------------------------------------
-- jsonDecode reads models, profiles, rosters, starters and saves from a StringValue or a ModuleScript string, with
-- no online service. Numbers are doubles; arrays are marked so they write back as arrays. A null inside an object
-- is dropped (nil) unless keepNull is true; a null inside an array is JacGameBrain.null, so positions are kept.

local ESCAPES = { ['"'] = '"', ["\\"] = "\\", ["/"] = "/", b = "\b", f = "\f", n = "\n", r = "\r", t = "\t" }

function JacGameBrain.jsonDecode(text: string, keepNull: boolean?): any
	local pos = 1
	local sfind, ssub, sbyte = string.find, string.sub, string.byte
	local function fail(what: string)
		error(string.format("JacGameBrain: bad JSON at character %d: %s", pos, what), 0)
	end
	local function skip()
		local _, e = sfind(text, "^[ \t\r\n]*", pos)
		pos = (e :: number) + 1
	end
	local function parseString(): string
		local i = pos + 1
		local parts: { string }? = nil
		while true do
			local s = sfind(text, '["\\]', i)
			if s == nil then
				fail("unterminated string")
			end
			local c = sbyte(text, s)
			if c == 34 then
				local chunk = ssub(text, i, s - 1)
				pos = s + 1
				if parts then
					table.insert(parts, chunk)
					return table.concat(parts)
				end
				return chunk
			end
			parts = parts or {}
			table.insert(parts :: { string }, ssub(text, i, s - 1))
			local esc = ssub(text, s + 1, s + 1)
			if esc == "u" then
				local cp = tonumber(ssub(text, s + 2, s + 5), 16)
				if cp == nil then
					fail("bad \\u escape")
				end
				i = s + 6
				if cp >= 0xD800 and cp <= 0xDBFF and ssub(text, i, i + 1) == "\\u" then
					local lo = tonumber(ssub(text, i + 2, i + 5), 16)
					if lo and lo >= 0xDC00 and lo <= 0xDFFF then
						cp = 0x10000 + (cp - 0xD800) * 0x400 + (lo - 0xDC00)
						i += 6
					end
				end
				table.insert(parts :: { string }, utf8.char(cp))
			else
				local ch = ESCAPES[esc]
				if ch == nil then
					fail("bad escape")
				end
				table.insert(parts :: { string }, ch)
				i = s + 2
			end
		end
	end
	local parseValue
	parseValue = function(): any
		skip()
		local c = sbyte(text, pos)
		if c == 123 then -- {
			pos += 1
			local obj = {}
			skip()
			if sbyte(text, pos) == 125 then
				pos += 1
				return obj
			end
			while true do
				skip()
				if sbyte(text, pos) ~= 34 then
					fail("expected a key")
				end
				local k = parseString()
				skip()
				if sbyte(text, pos) ~= 58 then
					fail("expected :")
				end
				pos += 1
				local v = parseValue()
				if v ~= NULL or keepNull then
					obj[k] = v
				end
				skip()
				local d = sbyte(text, pos)
				pos += 1
				if d == 125 then
					return obj
				elseif d ~= 44 then
					fail("expected , or }")
				end
			end
		elseif c == 91 then -- [
			pos += 1
			local arr = newArray()
			skip()
			if sbyte(text, pos) == 93 then
				pos += 1
				return arr
			end
			local n = 0
			while true do
				n += 1
				arr[n] = parseValue()
				skip()
				local d = sbyte(text, pos)
				pos += 1
				if d == 93 then
					return arr
				elseif d ~= 44 then
					fail("expected , or ]")
				end
			end
		elseif c == 34 then
			return parseString()
		elseif c == 116 then
			if ssub(text, pos, pos + 3) == "true" then
				pos += 4
				return true
			end
		elseif c == 102 then
			if ssub(text, pos, pos + 4) == "false" then
				pos += 5
				return false
			end
		elseif c == 110 then
			if ssub(text, pos, pos + 3) == "null" then
				pos += 4
				return NULL
			end
		else
			local s, e = sfind(text, "^-?[%d%.eE+%-]+", pos)
			if s then
				local v = tonumber(ssub(text, s, e))
				if v ~= nil then
					pos = (e :: number) + 1
					return v
				end
			end
		end
		fail("unexpected value")
		return nil
	end
	local v = parseValue()
	skip()
	if pos <= #text then
		fail("text after the value")
	end
	return v
end

local function jsonString(t: string): string
	local out = string.gsub(t, '[%c"\\]', function(ch: string): string
		if ch == '"' then
			return '\\"'
		elseif ch == "\\" then
			return "\\\\"
		elseif ch == "\n" then
			return "\\n"
		end
		return string.format("\\u%04x", string.byte(ch))
	end)
	return '"' .. out .. '"'
end

-- Numbers parse back to the same double: whole numbers below 1e15 without a point, else the shortest of 15, 16 or
-- 17 significant digits that round-trips.
local function jsonNumber(v: number): string
	if not finite(v) then
		error("JacGameBrain: cannot write " .. tostring(v) .. " to JSON (not a finite number)", 0)
	end
	if math.floor(v) == v and math.abs(v) < 1e15 then
		return string.format("%d", v)
	end
	for _, fmt in { "%.15g", "%.16g" } do
		local s = string.format(fmt, v)
		if tonumber(s) == v then
			return s
		end
	end
	return string.format("%.17g", v)
end

-- JSON text for any table of strings, numbers, booleans, arrays and objects (keys sorted, so output is stable).
local function jsonEncode(v: any): string
	local kind = type(v)
	if v == nil or v == NULL then
		return "null"
	elseif kind == "boolean" then
		return if v then "true" else "false"
	elseif kind == "number" then
		return jsonNumber(v)
	elseif kind == "string" then
		return jsonString(v)
	elseif kind == "table" then
		if v[1] ~= nil or (next(v) == nil and isArrayMarked(v)) then
			local parts: { string } = {}
			for _, item in ipairs(v) do
				table.insert(parts, jsonEncode(item))
			end
			return "[" .. table.concat(parts, ",") .. "]"
		end
		local keys: { string } = {}
		for k in v do
			table.insert(keys, tostring(k))
		end
		table.sort(keys)
		local parts: { string } = {}
		for _, k in keys do
			table.insert(parts, jsonString(k) .. ":" .. jsonEncode(v[k]))
		end
		return "{" .. table.concat(parts, ",") .. "}"
	end
	error("JacGameBrain: cannot write a " .. kind .. " to JSON")
end
JacGameBrain.jsonEncode = jsonEncode

-- Random numbers ---------------------------------------------------------------------------------------------------

-- Spreads a seed before the generator starts (Park-Miller's first draw from a small seed is tiny, so sequential
-- match ids would all take the same path). Four xorshift32 rounds, the same in every runtime.
function JacGameBrain.seedState(seed: number): number
	local x = math.abs(trunc(seed)) % 4294967296
	if x == 0 then
		x = 0x9E3779B9
	end
	for _ = 1, 4 do
		x = bit32.bxor(x, bit32.lshift(x, 13))
		x = bit32.bxor(x, bit32.rshift(x, 17))
		x = bit32.bxor(x, bit32.lshift(x, 5))
	end
	return x % (RNG_M - 1) + 1
end

-- Park-Miller "minimal standard" generator: every product fits a double exactly, so all runtimes agree.
local Rng = {}
Rng.__index = Rng
JacGameBrain.Rng = Rng

function Rng.new(seed: number)
	return setmetatable({ s = JacGameBrain.seedState(seed) }, Rng)
end

function Rng.next(self): number
	self.s = (self.s * 48271) % RNG_M
	return self.s
end

function Rng.randf(self): number
	return self:next() / RNG_M
end

function Rng.randi(self, n: number): number
	return self:next() % n
end

-- Problems that make a model unusable, as plain sentences; an empty list means it is fine.
function JacGameBrain.checkModel(model: any): { string }
	local out: { string } = {}
	if type(model) ~= "table" then
		return { "the model is not a table" }
	end
	if model.format ~= JacGameBrain.FORMAT then
		table.insert(out, "format is not " .. JacGameBrain.FORMAT)
	end
	local kind = model.kind or "win"
	if kind ~= "win" and kind ~= "advantage" then
		table.insert(out, "kind must be win or advantage")
	end
	local feats = model.features
	if type(feats) ~= "table" or #feats == 0 then
		table.insert(out, "features must be a list of names")
		return out
	end
	for _, f in feats do
		if type(f) ~= "string" then
			table.insert(out, "features must be a list of names")
			return out
		end
	end
	local n = #feats
	local function weights(w: any): boolean
		if type(w) ~= "table" or #w ~= n then
			return false
		end
		for _, v in w do
			if not finite(v) then
				return false
			end
		end
		return true
	end
	if type(model.options) ~= "table" or next(model.options) == nil then
		table.insert(out, "options must hold at least one option")
		return out
	end
	for _, id in sortedKeys(model.options) do
		if not weights(model.options[id]) then
			table.insert(out, string.format("option %s needs %d finite weights", tostring(id), n))
		end
	end
	if kind == "advantage" and not weights(model.value) then
		table.insert(out, string.format("an advantage model needs %d finite value weights", n))
	end
	for _, key in { "prior", "offset" } do
		local d = model[key]
		if d ~= nil then
			if type(d) ~= "table" then
				table.insert(out, key .. " must map options to numbers")
			else
				for _, v in d do
					if not finite(v) then
						table.insert(out, key .. " must map options to numbers")
						break
					end
				end
			end
		end
	end
	if model.pace ~= nil and not (finite(model.pace) and model.pace > 0) then
		table.insert(out, "pace must be a positive number of seconds")
	end
	return out
end

-- Memory -------------------------------------------------------------------------------------------------------
-- What a player did in recent matches: a rolling average per trait (0..1). Keep one per player (by UserId) on the
-- server; toTable() gives plain data you can keep in a StringValue (jsonEncode) or your own save system.

type MemoryData = { matches: number, traits: { [string]: number } }

local Memory = {}
Memory.__index = Memory
JacGameBrain.Memory = Memory

export type Memory = typeof(setmetatable({} :: MemoryData, Memory))

function Memory.new(data: MemoryData?): Memory
	local d: any = if isNull(data) then {} else data
	local traits: { [string]: number } = {}
	if type(d.traits) == "table" then
		for k, v in d.traits do
			if v ~= NULL then
				traits[k] = v
			end
		end
	end
	local fields: MemoryData = { matches = trunc(tonumber(d.matches) or 0), traits = traits }
	return setmetatable(fields, Memory)
end

function Memory.remember(self: Memory, traits: { [string]: number }, weight: number?)
	local w = weight or 0.35
	for _, k in sortedKeys(traits) do
		local old = self.traits[k] or 0
		self.traits[k] = old + (traits[k] - old) * w
	end
	self.matches += 1
end

function Memory.toTable(self: Memory): MemoryData
	return { matches = self.matches, traits = shallow(self.traits) }
end
Memory.toDict = Memory.toTable

-- Personality (format jac-game-profile/1) ----------------------------------------------------------------------
-- A personality changes how a brain uses the model, never the model's estimates:
--   raw(o)      the model's chance of winning with option o (unchanged, always in the receipt)
--   adjust(o)   the personality's lean toward o, in the same units, from the developer's option tags
--   utility(o)  raw(o) + adjust(o): what the brain ranks and samples
-- Precedence: 1. difficulty preset (pace-scaled), 2. trait multipliers, 3. explicit timing overrides in seconds and
-- memory_mode ("auto", "on", "off"), 4. bounds.

local Personality = {}
JacGameBrain.Personality = Personality

Personality.FORMAT = "jac-game-profile/1"
Personality.TRAITS = { "aggression", "risk", "patience", "adaptability", "switching", "variety", "memory",
	"counter_strength" }
Personality.NEUTRAL = { aggression = 0.5, risk = 0.5, patience = 0.5, adaptability = 0.5, switching = 0.5,
	variety = 0.5, memory = 0.0, counter_strength = 0.5 }
Personality.LEAN = { aggression = 0.2, risk = 0.15 }
Personality.PREFER_MAX = 0.15
Personality.PRESET_IDS = { "aggressor", "strategist", "survivor", "gambler", "rival", "general" }
Personality.PRESETS = {
	aggressor = { name = "Aggressor", summary = "Commits early to attacking plans and presses its advantage.",
		traits = { aggression = 0.9, risk = 0.65, patience = 0.3, adaptability = 0.5, switching = 0.6, variety = 0.4,
			memory = 0.0, counter_strength = 0.5 } },
	strategist = { name = "Strategist", summary = "Weighs the long game, holds a plan and changes only for a clear gain.",
		traits = { aggression = 0.5, risk = 0.35, patience = 0.8, adaptability = 0.7, switching = 0.3, variety = 0.3,
			memory = 0.3, counter_strength = 0.5 } },
	survivor = { name = "Survivor", summary = "Plays safe, protects what it has and avoids risky plans.",
		traits = { aggression = 0.15, risk = 0.1, patience = 0.65, adaptability = 0.55, switching = 0.5, variety = 0.3,
			memory = 0.0, counter_strength = 0.5 } },
	gambler = { name = "Gambler", summary = "Takes long shots, varies its openings and switches on a hunch.",
		traits = { aggression = 0.6, risk = 0.95, patience = 0.25, adaptability = 0.4, switching = 0.75, variety = 0.95,
			memory = 0.0, counter_strength = 0.5 } },
	rival = { name = "Rival", summary = "Learns the player's habits (memory the game keeps) and opens with counters.",
		traits = { aggression = 0.55, risk = 0.5, patience = 0.5, adaptability = 0.85, switching = 0.6, variety = 0.5,
			memory = 1.0, counter_strength = 0.85 } },
	general = { name = "General", summary = "Balanced commander that sets directives for specialist roles.",
		traits = { aggression = 0.5, risk = 0.45, patience = 0.6, adaptability = 0.6, switching = 0.45, variety = 0.35,
			memory = 0.2, counter_strength = 0.5 }, coordinates = true },
}

local TRAIT_SET = {}
for _, t in Personality.TRAITS do
	TRAIT_SET[t] = true
end

local function num01(v: any): boolean
	return finite(v) and v >= 0 and v <= 1
end

-- A fresh, editable profile from a named preset.
function Personality.preset(pid: string): { [string]: any }
	local p = Personality.PRESETS[pid]
	if p == nil then
		error(string.format("JacGameBrain: unknown personality %s: use %s", tostring(pid),
			table.concat(Personality.PRESET_IDS, ", ")), 2)
	end
	local out = { format = Personality.FORMAT, id = pid, name = p.name, base = pid, traits = shallow(p.traits),
		prefer = {}, avoid = {}, timing = {} }
	if p.coordinates then
		out.coordinates = true
	end
	return out
end

-- Problems that make a profile unusable, as plain sentences; an empty list means it is fine. optionIds: a set
-- { [id] = true } of the model's options, or nil to skip that check.
function Personality.check(profile: any, optionIds: { [string]: boolean }?): { string }
	local out: { string } = {}
	if type(profile) ~= "table" then
		return { "the profile is not an object" }
	end
	if profile.format ~= Personality.FORMAT then
		table.insert(out, "format is not " .. Personality.FORMAT)
	end
	local traits = if isNull(profile.traits) then {} else profile.traits
	if type(traits) ~= "table" or isArrayMarked(traits) and next(traits) ~= nil then
		table.insert(out, "traits must be an object")
		return out
	end
	for _, k in sortedKeys(traits) do
		local v = traits[k]
		if not TRAIT_SET[k] then
			table.insert(out, "unknown trait " .. tostring(k))
		elseif not num01(v) then
			table.insert(out, "trait " .. k .. " must be a number from 0 to 1")
		end
	end
	for _, key in { "prefer", "avoid" } do
		local d = if isNull(profile[key]) then {} else profile[key]
		if type(d) ~= "table" then
			table.insert(out, key .. " must map options to strengths from 0 to 1")
			continue
		end
		for _, oid in sortedKeys(d) do
			local v = d[oid]
			if not num01(v) then
				table.insert(out, string.format("%s strength for %s must be a number from 0 to 1", key, oid))
			elseif optionIds ~= nil and not optionIds[oid] then
				table.insert(out, string.format("%s names %s, which the model does not have", key, oid))
			end
		end
	end
	local prefer = if type(profile.prefer) == "table" then profile.prefer else {}
	local avoid = if type(profile.avoid) == "table" then profile.avoid else {}
	for _, oid in sortedKeys(prefer) do
		if avoid[oid] ~= nil then
			table.insert(out, oid .. " is both preferred and avoided: keep it in one list")
		end
	end
	local mode = if isNull(profile.memory_mode) then "auto" else profile.memory_mode
	if mode ~= "auto" and mode ~= "on" and mode ~= "off" then
		table.insert(out, "memory_mode must be auto, on or off")
	end
	local timing = if isNull(profile.timing) then {} else profile.timing
	if type(timing) ~= "table" then
		table.insert(out, "timing must be an object")
	else
		for _, k in sortedKeys(timing) do
			local v = timing[k]
			if k ~= "rethink_every" and k ~= "commit" then
				table.insert(out, "unknown timing " .. tostring(k) .. ": use rethink_every or commit")
			elseif not isNull(v) and (not finite(v) or v < 0) then
				table.insert(out, "timing " .. k .. " must be a number of seconds, 0 or more")
			end
		end
	end
	return out
end

function Personality.traitsOf(profile: any): { [string]: number }
	local t = shallow(Personality.NEUTRAL)
	if type(profile.traits) == "table" then
		for k, v in profile.traits do
			if TRAIT_SET[k] and type(v) == "number" then
				t[k] = v
			end
		end
	end
	return t
end

-- Difficulty style (already pace-scaled) plus the personality, in the order of precedence above.
function Personality.apply(baseStyle: Style, profile: any, difficultyMemory: boolean): Style
	local t = Personality.traitsOf(profile)
	local st = table.clone(baseStyle)
	st.rethink_every = st.rethink_every * (1.5 - t.adaptability)
	st.commit = st.commit * (0.25 + 1.5 * t.patience)
	st.margin = st.margin * (0.2 + 1.6 * (1.0 - t.switching))
	st.wildcard = math.min(0.9, st.wildcard * 2.0 * t.variety)
	st.temperature = st.temperature * (0.5 + t.variety)
	local mode = if isNull(profile.memory_mode) then "auto" else profile.memory_mode
	if mode == "off" then
		st.memory = false -- memory-off play, even on Hard
	elseif mode == "on" then
		st.memory = true
	else
		st.memory = difficultyMemory or t.memory > 0.0
	end
	local timing = if type(profile.timing) == "table" then profile.timing else {}
	for _, k in { "rethink_every", "commit" } do
		if not isNull(timing[k]) then
			(st :: any)[k] = timing[k]
		end
	end
	st.rethink_every = math.max(0.0, st.rethink_every)
	st.commit = math.max(0.0, st.commit)
	st.margin = math.max(0.0, st.margin)
	st.temperature = math.max(1e-4, st.temperature)
	return st
end

-- Per option, the personality's lean and where it comes from: { [option] = { total = x, parts = {...} } }.
function Personality.adjustments(profile: any, tags: any, ids: { string }): { [string]: any }
	local t = Personality.traitsOf(profile)
	local prefer = if type(profile.prefer) == "table" then profile.prefer else {}
	local avoid = if type(profile.avoid) == "table" then profile.avoid else {}
	local out = {}
	for _, oid in ids do
		local tg = (if type(tags) == "table" then tags[oid] else nil) or {}
		local parts = {}
		local total = 0
		for _, trait in { "aggression", "risk" } do
			local lean = tonumber(tg[trait]) or 0.0
			local v = Personality.LEAN[trait] * (t[trait] - 0.5) * 2.0 * lean
			if v ~= 0.0 then
				parts[trait] = v
				total += v
			end
		end
		if prefer[oid] ~= nil then
			local v = Personality.PREFER_MAX * prefer[oid]
			parts.prefer = v
			total += v
		end
		if avoid[oid] ~= nil then
			local v = -Personality.PREFER_MAX * avoid[oid]
			parts.avoid = v
			total += v
		end
		out[oid] = { total = total, parts = parts }
	end
	return out
end

-- Brain ----------------------------------------------------------------------------------------------------------

local Brain = {}
Brain.__index = Brain
JacGameBrain.Brain = Brain

export type Brain = typeof(setmetatable({} :: { [string]: any }, Brain))

-- Brain.new(model, style, seed, memory, counters)            the 1.x form, still supported
-- Brain.new(model, style, { seed =, memory =, counters =, profile =, tags =, fallback =, trace = })
--   model: a jac-game-brain/1 table (jsonDecode it from a StringValue, or require a module that returns it).
--   style: "easy", "normal", "hard" (timings follow the model's pace), or a style table over "normal". With a
--          profile, style is the difficulty and must be one of the three names.
--   profile: a jac-game-profile/1 personality (Personality.preset("rival"), or your own JSON).
--   tags: { [option] = { aggression = -1..1, risk = -1..1 } } (default: model.tags).
--   fallback: the game's safe option when nothing is allowed. trace: keep every receipt (story keeps the last 64).
function Brain.new(input: any, style: any?, seed: any?, memory: any?, counters: { CounterRule }?, options: any?): Brain
	if type(seed) == "table" then
		options = seed
		seed = options.seed
		memory = options.memory
		counters = options.counters
	end
	options = options or {}
	local problems = JacGameBrain.checkModel(input)
	if #problems > 0 then
		error("JacGameBrain: unusable model: " .. table.concat(problems, "; "), 2)
	end
	local model = input
	local ids: { string } = sortedKeys(model.options)
	local profile = options.profile
	if isNull(profile) then
		profile = nil
	end
	local chosen = style or "normal"
	if profile ~= nil then
		local set = {}
		for _, id in ids do
			set[id] = true
		end
		local pp = Personality.check(profile, set)
		if #pp > 0 then
			error("JacGameBrain: unusable profile: " .. table.concat(pp, "; "), 2)
		end
		if type(chosen) ~= "string" then
			error("JacGameBrain: with a profile, style is the difficulty: easy, normal or hard", 2)
		end
	end
	local st: Style = table.clone(JacGameBrain.STYLES.normal)
	if type(chosen) == "string" then
		local preset = JacGameBrain.STYLES[chosen]
		if preset == nil then
			error("JacGameBrain: unknown style " .. chosen .. ": use easy, normal, hard or a style table", 2)
		end
		st = table.clone(preset)
		-- preset timings follow the game's pace: a 36-second race re-reads far sooner than a 20-minute battle
		local scale = clamp((model.pace or PACE_BASE) / PACE_BASE, 0.02, 4)
		st.rethink_every = st.rethink_every * scale
		st.commit = st.commit * scale
	elseif type(chosen) == "table" then
		for k, v in chosen do
			(st :: any)[k] = v
		end
	else
		error("JacGameBrain: style must be a name or a table", 2)
	end
	local tags = options.tags
	if isNull(tags) then
		tags = model.tags or {}
	end
	local adjust = nil
	if profile ~= nil then
		st = Personality.apply(st, profile, JacGameBrain.STYLES[chosen].memory)
		adjust = Personality.adjustments(profile, tags, ids)
	end
	if memory ~= nil and getmetatable(memory) ~= Memory then
		memory = Memory.new(memory)
	end
	local fallback = options.fallback
	if fallback == NULL then
		fallback = nil
	end
	local fields = {
		model = model,
		features = model.features,
		ids = ids,
		labels = model.labels or {},
		style = st,
		rngS = JacGameBrain.seedState(seed or 1),
		memory = memory,
		counters = counters or model.counters or {},
		current = nil,
		lastSwitch = -1e9,
		nextThink = 0,
		story = {},
		profile = profile,
		difficulty = if type(chosen) == "string" then chosen else "custom",
		tags = tags,
		adjust = adjust,
		fallback = fallback,
		trace = if options.trace then {} else nil,
		lastCheck = nil, -- personality mode: why the last call did what it did ({ t, kind, why, ... })
		extra = nil, -- per-option lean from outside the personality (a commander's directive)
		extraParts = nil,
	}
	return setmetatable(fields, Brain)
end

function Brain.label(self: Brain, id: string): string
	return self.labels[id] or id
end

-- Park-Miller: every product fits a double exactly, so all runtimes agree.
function Brain._next(self: Brain): number
	self.rngS = (self.rngS * 48271) % RNG_M
	return self.rngS
end

function Brain.randf(self: Brain): number
	return self:_next() / RNG_M
end

function Brain.randi(self: Brain, n: number): number
	return self:_next() % n
end

-- Feature values in model order. A table with names is read by name (missing names count as 0, "bias" as 1);
-- an array is taken as already in model order and must have one value per feature.
function Brain.vector(self: Brain, f: { [any]: any }): { number }
	local out: { number } = {}
	if f[1] ~= nil then
		if #f ~= #self.features then
			error(string.format("JacGameBrain: %d feature values for %d names", #f, #self.features), 3)
		end
		for i, name in self.features do
			local v = f[i]
			if not finite(v) then
				error("JacGameBrain: feature " .. name .. " is not a finite number (check for a division by zero)", 3)
			end
			out[i] = v
		end
		return out
	end
	for i, name in self.features do
		local v = f[name]
		if v == nil then
			v = if name == "bias" then 1 else 0
		end
		if not finite(v) then
			error("JacGameBrain: feature " .. name .. " is not a finite number (check for a division by zero)", 3)
		end
		out[i] = v
	end
	return out
end

local function dot(w: { number }?, x: { number }): number
	local z = 0
	if w == nil then
		return z
	end
	for i = 1, math.min(#w, #x) do
		z += w[i] * x[i]
	end
	return z
end

-- Chance of winning from here for every option: { [id]: 0.01..0.99 }. `allowed` (a list of ids) limits it.
function Brain.score(self: Brain, f: { [any]: any }, allowed: { string }?): { [string]: number }
	local x = self:vector(f)
	local m = self.model
	local adv = (m.kind or "win") == "advantage"
	local base = if adv then sigmoid(dot(m.value, x)) else 0
	local prior: { [string]: number } = m.prior or {}
	local offset: { [string]: number } = m.offset or {}
	local out: { [string]: number } = {}
	for _, id in self.ids do
		if contains(allowed, id) then
			local z = dot(m.options[id], x)
			local sc = if adv then clamp(base + z, 0.01, 0.99) else sigmoid(z)
			local p = prior[id]
			if p ~= nil then
				sc = clamp(sc - (offset[id] or 0) + p, 0.01, 0.99)
			end
			out[id] = sc
		end
	end
	return out
end

-- Keeps the most recent receipts (at most STORY_MAX); with trace on, every receipt as well.
function Brain._keep(self: Brain, rec: Receipt)
	if self.trace ~= nil then
		table.insert(self.trace, rec)
	end
	table.insert(self.story, rec)
	if #self.story > STORY_MAX then
		table.remove(self.story, 1)
	end
end

function Brain._sample(self: Brain, scores: { [string]: number }, live: { string }, temp: number): string
	local best = -math.huge
	for _, id in live do
		best = math.max(best, scores[id])
	end
	local ws: { number } = {}
	local total = 0
	for i, id in live do
		local w = math.exp((scores[id] - best) / math.max(temp, 1e-4))
		ws[i] = w
		total += w
	end
	local r = self:randf() * total
	for i, id in live do
		r -= ws[i]
		if r <= 0 then
			return id
		end
	end
	return live[#live]
end

function Brain._pickOpening(self: Brain, scores: { [string]: number }, live: { string }): string
	local st = self.style
	local best = -math.huge
	for _, id in live do
		best = math.max(best, scores[id])
	end
	if st.opening == "variety" then
		local fair: { string } = {}
		for _, id in live do
			if scores[id] >= st.fair_floor then
				table.insert(fair, id)
			end
		end
		if #fair > 0 then
			return fair[self:randi(#fair) + 1]
		end
	end
	if self:randf() < st.wildcard then
		local pool: { string } = {}
		for _, id in live do
			if scores[id] >= best - st.reach then
				table.insert(pool, id)
			end
		end
		if #pool > 0 then
			return pool[self:randi(#pool) + 1]
		end
	end
	return self:_sample(scores, live, st.temperature)
end

function Brain._counterFrom(self: Brain, live: { string }): (string?, string?)
	local memory = self.memory
	for _, rule in self.counters do
		if (memory.traits[rule.trait] or 0) > (rule.above or 0.5) then
			local opts: { string } = {}
			for _, o in rule.options do
				if table.find(live, o) then
					table.insert(opts, o)
				end
			end
			if #opts > 0 then
				return opts[self:randi(#opts) + 1], rule.note or "played this way before"
			end
		end
	end
	return nil, nil
end

function Brain._memoryCounter(self: Brain, live: { string }): (string?, string?)
	local memory = self.memory
	if not self.style.memory or memory == nil or memory.matches < 2 or #self.counters == 0 then
		return nil, nil
	end
	if self:randf() < 0.35 then
		return nil, nil -- not every time: it should stay unpredictable
	end
	return self:_counterFrom(live)
end

-- The opening choice. Returns its receipt; the option is receipt.option. In personality mode with nothing allowed
-- it returns a no_option receipt (option nil, fallback and retained say what the game should do).
function Brain.open(self: Brain, f: { [any]: any }, now: number?, allowed: { string }?): Receipt
	local t = now or 0
	if self.adjust ~= nil then
		return self:_openP(f, t, allowed)
	end
	self.lastCheck = nil -- the plain brain keeps no check; never report an older one as current
	local scores = self:score(f, allowed)
	local live: { string } = {}
	for _, id in self.ids do
		if scores[id] ~= nil then
			table.insert(live, id)
		end
	end
	if #live == 0 then
		error("JacGameBrain: no options allowed", 2)
	end
	local pick = self:_pickOpening(scores, live)
	local rec: Receipt = { t = t, kind = "open", option = pick, score = scores[pick],
		text = string.format("opens with %s (rates its chances at %d%%)", self:label(pick), pct(scores[pick])) }
	local cpick, note = self:_memoryCounter(live)
	if cpick ~= nil and note ~= nil and scores[cpick] >= scores[pick] - 0.08 then
		pick = cpick
		rec = { t = t, kind = "counter", option = pick, score = scores[pick], note = note,
			text = string.format("opens with %s: you %s", self:label(pick), note) }
	end
	self.current = pick
	self.lastSwitch = t
	self.nextThink = t + self.style.rethink_every
	self:_keep(rec)
	return rec
end

-- The option in play is no longer allowed: change now, whatever the timing, margin or canSwitch. With nothing
-- allowed there is nothing to change to, so it returns nil.
function Brain._forced(self: Brain, f: { [any]: any }, now: number, allowed: { string }, current: string): Receipt?
	local scores = self:score(f, allowed)
	local best: string? = nil
	for _, id in self.ids do
		local sc = scores[id]
		if sc ~= nil and (best == nil or sc > scores[best :: string]) then
			best = id
		end
	end
	if best == nil then
		return nil
	end
	local rec: Receipt = { t = now, kind = "forced", option = best, score = scores[best], from = current,
		text = string.format("changes to %s: %s is not available now (rates %s at %d%%)", self:label(best),
			self:label(current), self:label(best), pct(scores[best])) }
	self.current = best
	self.lastSwitch = now
	self.nextThink = now + self.style.rethink_every
	self:_keep(rec)
	return rec
end

-- Call often (every Heartbeat is fine); it re-reads only every `rethink_every` seconds. Returns a receipt when
-- it changes option, else nil. Pass canSwitch = false while a change would be wasteful (mid-attack); an option
-- that is no longer allowed is changed anyway. In personality mode, brain.lastCheck says why it held.
function Brain.think(self: Brain, f: { [any]: any }, now: number, allowed: { string }?, canSwitch: boolean?): Receipt?
	if self.adjust ~= nil then
		return self:_thinkP(f, now, allowed, canSwitch ~= false)
	end
	self.lastCheck = nil
	local current = self.current
	if current == nil then
		return self:open(f, now, allowed)
	end
	if allowed ~= nil and not table.find(allowed, current) then
		return self:_forced(f, now, allowed, current)
	end
	local st = self.style
	if st.rethink_every <= 0 or now + TIME_EPS < self.nextThink then
		return nil
	end
	local scores = self:score(f, allowed) -- errors on bad features, leaving the clock as it was
	self.nextThink = now + st.rethink_every
	local cur = scores[current] or 0
	local best, bs = current, cur
	for _, id in self.ids do
		local sc = scores[id]
		if sc ~= nil and sc > bs then
			best, bs = id, sc
		end
	end
	if best ~= current and bs - cur >= st.margin and canSwitch ~= false and now - self.lastSwitch + TIME_EPS >= st.commit then
		local rec: Receipt = { t = now, kind = "switch", option = best, score = bs, from = current, from_score = cur,
			text = string.format("changes to %s (rates it %d%% against %d%% for %s)", self:label(best), pct(bs),
				pct(cur), self:label(current)) }
		self.current = best
		self.lastSwitch = now
		self:_keep(rec)
		return rec
	end
	if best ~= current and bs - cur >= st.margin and canSwitch ~= false then
		self:_lookAtUnlock() -- only the commitment held it
	end
	return nil
end

-- A better plan was held only by the commitment: look again when the commitment ends, if that is before the next
-- scheduled look. Otherwise a bot polled more often could find the plan locked just before the unlock, schedule its
-- next look a whole interval later and decide after a bot polled less often.
function Brain._lookAtUnlock(self: Brain)
	self.nextThink = math.min(self.nextThink, self.lastSwitch + self.style.commit)
end

-- Personality mode -------------------------------------------------------------------------------------------------

-- The personality's ranking: raw chance plus its lean (and any directive), per option in `scores`.
function Brain.utility(self: Brain, scores: { [string]: number }): { [string]: number }
	local out = {}
	local extra = self.extra
	for o, s in scores do
		if extra == nil then
			out[o] = s + self.adjust[o].total
		else
			out[o] = s + self.adjust[o].total + (extra[o] or 0.0)
		end
	end
	return out
end

-- A lean from outside the personality, such as a commander's directive: { [option] = lean }; nil clears it.
-- parts: { [option] = { directive = lean } }, shown in receipts' adjust.
function Brain.setExtra(self: Brain, extra: { [string]: number }?, parts: { [string]: any }?)
	self.extra = extra
	self.extraParts = parts
end
Brain.set_extra = Brain.setExtra

-- Adds what a person needs to check a choice: raw estimates, leans, alternatives and the reason.
function Brain._explain(self: Brain, rec: Receipt, scores: { [string]: number }, util: { [string]: number }, why: string)
	rec.why = why
	local raw, ut, adj = {}, {}, {}
	for _, o in self.ids do
		if scores[o] ~= nil then
			raw[o] = scores[o]
		end
		if util[o] ~= nil then
			ut[o] = util[o]
		end
	end
	rec.raw = raw
	rec.utility = ut
	local ep = self.extraParts
	for _, o in self.ids do
		if scores[o] ~= nil then
			local parts = shallow(self.adjust[o].parts)
			if ep ~= nil and ep[o] ~= nil and next(ep[o]) ~= nil then
				for k, v in ep[o] do
					parts[k] = v
				end
			end
			if next(parts) ~= nil then
				adj[o] = parts
			end
		end
	end
	rec.adjust = adj
	local bestRaw = nil
	for _, o in self.ids do
		if scores[o] ~= nil and (bestRaw == nil or scores[o] > scores[bestRaw]) then
			bestRaw = o
		end
	end
	rec.best_raw = bestRaw
	local ranked = {}
	for _, o in self.ids do
		if util[o] ~= nil and o ~= rec.option then
			table.insert(ranked, o)
		end
	end
	table.sort(ranked, function(a, b)
		if util[a] ~= util[b] then
			return util[a] > util[b]
		end
		return a < b
	end)
	local alts = newArray()
	for i = 1, math.min(3, #ranked) do
		local o = ranked[i]
		alts[i] = { option = o, raw = scores[o], utility = util[o] }
	end
	rec.alternatives = alts
	rec.profile = self.profile.id
	rec.difficulty = self.difficulty
	return rec
end

-- Nothing is allowed. The plan in play is kept (retained) for when options return; the game's own safe action
-- (fallback, or nil to wait) is reported separately. No option is chosen.
function Brain._noOption(self: Brain, now: number, scores: { [string]: number }): Receipt
	local rec: Receipt = { t = now, kind = "no_option", option = nil, fallback = self.fallback, retained = self.current,
		score = nil }
	rec.text = if self.fallback ~= nil
		then "nothing is allowed: the game uses its safe action " .. self:label(self.fallback)
		else "nothing is allowed: waits for the game"
	if self.current ~= nil then
		rec.text ..= "; keeps " .. self:label(self.current) .. " for when options return"
	end
	self:_explain(rec, scores, {}, "no_legal_option")
	self.lastCheck = { t = now, kind = "no_option", why = "no_legal_option" }
	self:_keep(rec)
	return rec
end

function Brain._trait(self: Brain, name: string): number
	return Personality.traitsOf(self.profile)[name]
end

function Brain._weighted(self: Brain, ids: { string }, util: { [string]: number }, temp: number): string
	local best = -math.huge
	for _, i in ids do
		best = math.max(best, util[i])
	end
	local ws, total = {}, 0
	for n, i in ids do
		local w = math.exp((util[i] - best) / temp)
		ws[n] = w
		total += w
	end
	local r = self:randf() * total
	for n, i in ids do
		r -= ws[n]
		if r <= 0.0 then
			return i
		end
	end
	return ids[#ids]
end

function Brain._memoryCounterP(self: Brain, live: { string }): (string?, string?)
	local memory = self.memory
	if not self.style.memory or memory == nil or memory.matches < 2 or #self.counters == 0 then
		return nil, nil
	end
	if self:randf() < 0.35 * (1.5 - self:_trait("counter_strength")) then
		return nil, nil
	end
	return self:_counterFrom(live)
end

function Brain._openP(self: Brain, f: { [any]: any }, now: number, allowed: { string }?): Receipt
	local scores = self:score(f, allowed)
	local ids: { string } = {}
	for _, i in self.ids do
		if scores[i] ~= nil then
			table.insert(ids, i)
		end
	end
	if #ids == 0 then
		return self:_noOption(now, scores)
	end
	local util = self:utility(scores)
	local st = self.style
	local why = "best_utility"
	local pick = nil
	if st.opening == "variety" then
		local fair = {}
		for _, i in ids do
			if scores[i] >= st.fair_floor then
				table.insert(fair, i)
			end
		end
		if #fair > 0 then
			pick = self:_weighted(fair, util, 0.08)
			why = "variety"
		end
	end
	if pick == nil then
		local best = -math.huge
		for _, i in ids do
			best = math.max(best, util[i])
		end
		if self:randf() < st.wildcard then
			local pool = {}
			for _, i in ids do
				if util[i] >= best - st.reach then
					table.insert(pool, i)
				end
			end
			pick = pool[self:randi(#pool) + 1]
			why = "wildcard"
		else
			pick = self:_sample(util, ids, st.temperature)
		end
	end
	local rec: Receipt = { t = now, kind = "open", option = pick, score = scores[pick],
		text = string.format("opens with %s (rates its chances at %d%%)", self:label(pick), pct(scores[pick])) }
	local cpick, note = self:_memoryCounterP(ids)
	local window = 0.08 * (0.5 + self:_trait("counter_strength"))
	if cpick ~= nil and util[cpick] >= util[pick] - window then
		pick = cpick
		rec = { t = now, kind = "counter", option = pick, score = scores[pick], note = note,
			text = string.format("opens with %s: you %s", self:label(pick), note) }
		why = "counter"
	end
	self:_explain(rec, scores, util, why)
	self.current = pick
	self.lastSwitch = now
	self.nextThink = now + st.rethink_every
	self.lastCheck = { t = now, kind = rec.kind, why = why }
	self:_keep(rec)
	return rec
end

function Brain._thinkP(self: Brain, f: { [any]: any }, now: number, allowed: { string }?, canSwitch: boolean): Receipt?
	local current = self.current
	if current == nil then
		return self:_openP(f, now, allowed)
	end
	if allowed ~= nil and not table.find(allowed, current) then
		local scores = self:score(f, allowed)
		if next(scores) == nil then
			return self:_noOption(now, scores)
		end
		local util = self:utility(scores)
		local best = nil
		for _, oid in self.ids do
			if util[oid] ~= nil and (best == nil or util[oid] > util[best]) then
				best = oid
			end
		end
		local rec: Receipt = { t = now, kind = "forced", option = best, score = scores[best], from = current,
			text = string.format("changes to %s: %s is not available now (rates %s at %d%%)", self:label(best),
				self:label(current), self:label(best), pct(scores[best])) }
		self:_explain(rec, scores, util, "forced")
		self.current = best
		self.lastSwitch = now
		self.nextThink = now + self.style.rethink_every
		self.lastCheck = { t = now, kind = "forced", why = "forced" }
		self:_keep(rec)
		return rec
	end
	if self.style.rethink_every <= 0.0 then
		self.lastCheck = { t = now, kind = "hold", why = "never_rethinks" }
		return nil
	end
	if now + TIME_EPS < self.nextThink then
		self.lastCheck = { t = now, kind = "hold", why = "waiting", next_think = self.nextThink }
		return nil
	end
	local scores = self:score(f, allowed)
	self.nextThink = now + self.style.rethink_every
	local util = self:utility(scores)
	local cur = util[current] or 0.0
	local best, bu = current, cur
	for _, oid in self.ids do
		if util[oid] ~= nil and util[oid] > bu then
			best, bu = oid, util[oid]
		end
	end
	local why: string? = nil
	if best == current then
		why = "current_is_best"
	elseif bu - cur < self.style.margin then
		why = "margin_not_met"
	elseif not canSwitch then
		why = "game_blocked_switch"
	elseif now - self.lastSwitch + TIME_EPS < self.style.commit then
		why = "commitment_lock"
		self:_lookAtUnlock()
	end
	if why == nil then
		local rec: Receipt = { t = now, kind = "switch", option = best, score = scores[best], from = current,
			from_score = scores[current],
			text = string.format("changes to %s (rates it %d%% against %d%% for %s)", self:label(best),
				pct(scores[best]), pct(scores[current]), self:label(current)) }
		self:_explain(rec, scores, util, "better_utility")
		self.current = best
		self.lastSwitch = now
		self.lastCheck = { t = now, kind = "switch", why = "better_utility" }
		self:_keep(rec)
		return rec
	end
	self.lastCheck = { t = now, kind = "hold", why = why, best = best, gap = bu - cur,
		commit_until = self.lastSwitch + self.style.commit }
	return nil
end

-- Saving a match in progress. Every receipt is copied, so a saved state never shares tables with a brain.
function Brain.state(self: Brain): { [string]: any }
	local story = newArray()
	for i, r in self.story do
		story[i] = table.clone(r)
	end
	return { current = self.current, last_switch = self.lastSwitch, next_think = self.nextThink, rng = self.rngS,
		story = story }
end

-- A save from a different model may name an option this one lacks: the brain then opens afresh at the next think.
function Brain.restore(self: Brain, d: { [string]: any })
	local current = d.current
	self.current = if type(current) == "string" and table.find(self.ids, current) then current else nil
	self.lastSwitch = if isNull(d.last_switch) then -1e9 else d.last_switch
	self.nextThink = if isNull(d.next_think) then 0 else d.next_think
	if not isNull(d.rng) then
		self.rngS = trunc(d.rng)
	end
	local story = {}
	if type(d.story) == "table" then
		for _, r in ipairs(d.story) do
			table.insert(story, denull(r))
		end
	end
	while #story > STORY_MAX do
		table.remove(story, 1)
	end
	self.story = story
end

-- MatchLog ------------------------------------------------------------------------------------------------------
-- Writes match logs in the format the Games screen of Just Another Classifier reads: one JSON line per match.
-- Roblox servers cannot write files, so finish() returns the line: keep it in a StringValue, print it in a Studio
-- playtest and copy it from Output, or send it to your own storage.
--
--   local log = JacGameBrain.MatchLog.new("match-" .. matchId, { "red", "blue" })
--   log:setTags("red", { start = "north" })               -- optional: groups for the balance report
--   log:row("red", matchTime, brain.current, features)   -- whenever a side decides, and every 30 s or so
--   print(log:finish(winnerTeam, matchLength))           -- winner nil for a draw

type LogRow = { t: number, option: string, x: { [string]: number }, actor: number? }

local MatchLog = {}
MatchLog.__index = MatchLog
JacGameBrain.MatchLog = MatchLog

export type MatchLog = typeof(setmetatable({} :: { [string]: any }, MatchLog))

-- Every team is listed even if it records no rows, so the winner is always one of them.
function MatchLog.new(matchId: string, teams: { string }): MatchLog
	local rows: { [string]: { LogRow } } = {}
	for _, t in teams do
		rows[t] = {}
	end
	local fields = { matchId = matchId, teams = table.clone(teams), rows = rows, fixed = {}, labels = {},
		matchTags = {}, sideTags = {} }
	return setmetatable(fields, MatchLog)
end

-- One decision: the option this side plays from now on and the features it could see. Errors on an unknown team,
-- an option id with characters other than letters, digits, - and _, or a feature that is not a finite number.
-- actor: which agent of the team decided (teams of several agents); leave it out for one agent per team.
function MatchLog.row(self: MatchLog, team: string, t: number, option: string, features: { [string]: number }, actor: number?)
	local list = self.rows[team]
	if list == nil then
		error("JacGameBrain: unknown team " .. team, 2)
	end
	if not string.match(option, "^[%w_%-]+$") then
		error("JacGameBrain: option " .. option .. ": use letters, digits, - and _", 2)
	end
	if not finite(t) or t < 0 or (#list > 0 and t < list[#list].t) then
		error("JacGameBrain: row time must be a number of seconds, not before the side's last row", 2)
	end
	local x: { [string]: number } = {}
	for k, v in features do
		if not finite(v) then
			error("JacGameBrain: feature " .. k .. " is not a finite number", 2)
		end
		x[k] = v
	end
	table.insert(list, { t = t, option = option, x = x, actor = actor })
end

-- A tag value as text: non-empty strings as they are, whole numbers below 1e15 without a decimal point (as the
-- Godot writer); nil for anything else. Write other numbers as text in a fixed form, such as "0.33".
local function tagText(v: any): string?
	if type(v) == "string" then
		return if string.match(v, "^%s*$") then nil else v
	elseif type(v) == "number" and finite(v) and v == math.floor(v) and math.abs(v) < 1e15 then
		return string.format("%d", v)
	end
	return nil
end
JacGameBrain.tagText = tagText

-- Labels a side for the balance report, e.g. log:setTags("red", { start = "north", faction = "DIR" }). It replaces
-- that team's tags. Errors on an unknown team or an empty or unsupported value.
function MatchLog.setTags(self: MatchLog, team: string, tags: { [string]: any })
	if self.rows[team] == nil then
		error("JacGameBrain: unknown team " .. team, 2)
	end
	local clean: { [string]: string } = {}
	for k, v in tags do
		local text = tagText(v)
		if text == nil then
			error("JacGameBrain: tag " .. tostring(k) .. " needs a non-empty text or number value", 2)
		end
		clean[tostring(k)] = text
	end
	self.sideTags[team] = clean
end

-- Marks a side that played one option all match long (a ladder match). Its rows are not learned from.
function MatchLog.setFixed(self: MatchLog, team: string, option: string)
	self.fixed[team] = option
end

-- The match as one JSON line. winner: one of the teams, or nil for a draw.
function MatchLog.finish(self: MatchLog, winner: string?, length: number): string
	if winner ~= nil and not table.find(self.teams, winner) then
		error("JacGameBrain: winner " .. winner .. " is not one of the teams", 2)
	end
	local last = 0
	for _, t in self.teams do
		local rows = self.rows[t]
		if #rows > 0 then
			last = math.max(last, rows[#rows].t)
		end
	end
	if not finite(length) or length <= 0 or length < last then
		error("JacGameBrain: length must be a positive number of seconds, at least the last row's time", 2)
	end
	local sides = {}
	for _, t in self.teams do
		local rows = self.rows[t]
		local side: { [string]: any } = { team = t, rows = copyArray(rows) }
		if self.fixed[t] ~= nil then
			side.fixed = self.fixed[t]
			side.learn = false
		end
		if self.sideTags[t] ~= nil then
			side.tags = self.sideTags[t]
		end
		table.insert(sides, side)
	end
	local rec: { [string]: any } = { match = self.matchId, length = length, sides = sides, winner = winner or NULL }
	if next(self.labels) ~= nil then
		rec.labels = self.labels
	end
	if next(self.matchTags) ~= nil then
		local mt: { [string]: string } = {}
		for k, v in self.matchTags do
			local text = tagText(v)
			if text ~= nil then
				mt[k] = text
			end
		end
		rec.tags = mt
	end
	return jsonEncode(rec)
end

-- Roster and the General (format jac-game-roster/1) --------------------------------------------------------------
-- Many brains in one game. A roster lists slots (one bot each: model, personality, difficulty, seed, decision
-- interval, memory). A group puts a commander over members; the commander's current option is a directive, mapped
-- to bounded leans for each member. Each step the team decides in a fixed order: forced work, then due work (oldest
-- first, commanders before members, priority, slot id), at most `budget` optional decisions per step. Resources are
-- granted in millionths so nothing is spent twice. Saves (jac-game-team-state/1) are bound to their roster.

local Roster = {}
JacGameBrain.Roster = Roster
Roster.FORMAT = "jac-game-roster/1"
Roster.STATE_FORMAT = "jac-game-team-state/1"
Roster.UNITS = 1000000
Roster.LIMIT = 1000000000 -- the largest amount, per-step limit and budget: every runtime counts it exactly
Roster.DIRECTIVE_MAX = 0.25

-- A slot's own seed from the roster seed and its id: a polynomial hash over the UTF-8 bytes of "<seed>:<slot>",
-- modulo 2^31 - 1 (every product stays below 2^38, so every runtime computes it exactly).
local function slotSeed(rosterSeed: number, slot: string): number
	local h = 7
	local s = string.format("%d:%s", trunc(rosterSeed), slot)
	for i = 1, #s do
		h = (h * 131 + string.byte(s, i)) % 2147483647
	end
	return h % 2000000000 + 1
end
Roster.slotSeed = slotSeed
JacGameBrain.slotSeed = slotSeed

-- A resource amount in millionths (half rounds up), so sums are exact in every runtime.
local function units(v: number): number
	return math.floor(v * Roster.UNITS + 0.5)
end
Roster.units = units

-- Why a resource request is refused before ordering, or nil.
-- An amount as it is counted: the nearest whole number of millionths. A grant reports this value, so what is granted
-- and what is taken from the budget are the same number.
local function counted(v: number): number
	return math.floor(v * Roster.UNITS + 0.5) / Roster.UNITS
end
Roster.counted = counted

-- Whether an amount is a whole number of millionths, give or take one step of floating-point noise (0.1 + 0.2 counts
-- as 0.3). Anything finer is refused: it could not be granted as asked.
local function wholeUnits(v: number): boolean
	return math.abs(v - counted(v)) <= math.abs(v) * 2.5e-16
end
Roster.wholeUnits = wholeUnits

local function requestProblem(rq: any): string?
	if type(rq) ~= "table" or type(rq.slot) ~= "string" or type(rq.resource) ~= "string" then
		return "invalid_request"
	end
	local a = rq.amount
	if not finite(a) or a < 0 or a > 1e9 then
		return "invalid_amount"
	end
	if not wholeUnits(a) then
		return "invalid_amount"
	end
	local p = if rq.priority == nil then 0 else rq.priority
	if not finite(p) or p < 0 then
		return "invalid_priority"
	end
	return nil
end
Roster.requestProblem = requestProblem

-- Problems as sentences: unknown fields, duplicate slots, groups naming missing slots, cycles.
function Roster.check(roster: any): { string }
	local out: { string } = {}
	if type(roster) ~= "table" then
		return { "the roster is not an object" }
	end
	if roster.format ~= Roster.FORMAT then
		table.insert(out, "format is not " .. Roster.FORMAT)
	end
	local slots = roster.slots
	if type(slots) ~= "table" or #slots == 0 then
		table.insert(out, "slots must list at least one slot")
		return out
	end
	local ids: { string } = {}
	for _, s in slots do
		if type(s) ~= "table" or type(s.slot) ~= "string" or s.slot == "" then
			table.insert(out, "every slot needs a slot id")
			continue
		end
		if table.find(ids, s.slot) then
			table.insert(out, "slot " .. s.slot .. " appears twice")
		end
		table.insert(ids, s.slot)
		local d = s.difficulty or "normal"
		if d ~= "easy" and d ~= "normal" and d ~= "hard" then
			table.insert(out, "slot " .. s.slot .. ": difficulty must be easy, normal or hard")
		end
		for _, k in { "every", "priority" } do
			if s[k] ~= nil and (type(s[k]) ~= "number" or s[k] < 0) then
				table.insert(out, string.format("slot %s: %s must be a number, 0 or more", s.slot, k))
			end
		end
		if s.seed ~= nil and not isInt(s.seed) then
			table.insert(out, "slot " .. s.slot .. ": seed must be a whole number")
		end
	end
	if not isNull(roster.budget) and not (isInt(roster.budget) and roster.budget >= 1 and roster.budget <= Roster.LIMIT) then
		table.insert(out, "budget must be a whole number from 1 to 1000000000")
	end
	local res = roster.resources
	if res ~= nil and (type(res) ~= "table" or (isArrayMarked(res) and next(res) ~= nil)) then
		table.insert(out, "resources must map names to {per_step}")
	else
		for _, k in sortedKeys(res) do
			local v = res[k]
			local ps = if type(v) == "table" then v.per_step else nil
			if not finite(ps) or ps < 0 or ps > Roster.LIMIT then
				table.insert(out, "resource " .. k .. ": per_step must be a number from 0 to 1000000000")
			elseif not wholeUnits(ps) then
				table.insert(out, "resource " .. k .. ": per_step must be a whole number of millionths")
			end
		end
	end
	local parent: { [string]: string } = {}
	local inGroup: { [string]: string } = {}
	local names = {}
	for _, g in (if type(roster.groups) == "table" then roster.groups else {}) do
		local gname = g.group
		if type(gname) ~= "string" or gname == "" then
			table.insert(out, "every group needs a name")
		elseif table.find(names, gname) then
			table.insert(out, "group " .. gname .. " appears twice")
		end
		table.insert(names, gname)
		local c = g.commander
		if not table.find(ids, c) then
			table.insert(out, string.format("group %s: commander %s is not a slot", tostring(gname), tostring(c)))
			continue
		end
		local members = g.members or {}
		for _, m in members do
			if not table.find(ids, m) then
				table.insert(out, string.format("group %s: member %s is not a slot", tostring(gname), tostring(m)))
			elseif m == c then
				table.insert(out, string.format("group %s: %s cannot command itself", tostring(gname), m))
			elseif parent[m] ~= nil and parent[m] ~= c then
				table.insert(out, string.format("%s has two commanders (%s and %s)", m, parent[m], c))
			elseif inGroup[m] ~= nil then
				table.insert(out, string.format("%s is in two groups (%s and %s)", m, inGroup[m], tostring(gname)))
			else
				parent[m] = c
				inGroup[m] = gname
			end
		end
		local directives = if type(g.directives) == "table" then g.directives else {}
		for _, directive in sortedKeys(directives) do
			local per = directives[directive] or {}
			for _, m in sortedKeys(per) do
				local d = per[m]
				if not table.find(members, m) then
					table.insert(out, string.format("group %s: directive %s names %s, who is not a member", tostring(gname),
						directive, m))
				end
				for _, k in { "prefer", "avoid" } do
					local lean = if type(d) == "table" then d[k] else nil
					for _, o in sortedKeys(lean) do
						if not num01(lean[o]) then
							table.insert(out, string.format("group %s: %s %s for %s must be 0 to 1", tostring(gname), k, o, m))
						end
					end
				end
			end
		end
	end
	for _, start in sortedKeys(parent) do
		local seen, cur = { start }, start
		while parent[cur] ~= nil do
			cur = parent[cur]
			if table.find(seen, cur) then
				table.insert(seen, cur)
				table.insert(out, "command cycle: " .. table.concat(seen, " -> "))
				break
			end
			table.insert(seen, cur)
		end
	end
	return out
end

local Team = {}
Team.__index = Team
Roster.Team = Team
JacGameBrain.Team = Team

-- One running roster. models, profiles, tags, memories and counters map slot id to that slot's inputs (models is
-- required; the rest may be nil). budget overrides the roster's budget.
function Team.new(roster: any, models: any, profiles: any?, tags: any?, memories: any?, counters: any?, budget: number?)
	local problems = Roster.check(roster)
	if #problems > 0 then
		error("JacGameBrain: unusable roster: " .. table.concat(problems, "; "), 2)
	end
	if budget ~= nil and not (isInt(budget) and budget >= 0 and budget <= Roster.LIMIT) then
		error("JacGameBrain: budget must be a whole number from 0 to 1000000000 (0 means no limit)", 2)
	end
	local self = setmetatable({}, Team)
	self.roster = roster
	self.budget = if budget ~= nil then budget elseif isNull(roster.budget) then nil else roster.budget
	if self.budget == 0 then
		self.budget = nil -- an explicit 0 means no limit, here as in a save
	end
	local seed = roster.seed or 1
	self.slots = {}
	for _, s in roster.slots do
		local sid = s.slot
		local model = models[sid]
		if model == nil then
			error("JacGameBrain: no model for slot " .. sid, 2)
		end
		-- a slot without a personality still takes directives, so it gets a neutral one
		local prof = profiles and profiles[sid] or { format = Personality.FORMAT, id = "neutral", traits = {} }
		local mem = memories and memories[sid]
		local b = Brain.new(model, s.difficulty or "normal", {
			seed = if s.seed ~= nil then s.seed else slotSeed(seed, sid),
			memory = if mem then Memory.new(mem) else nil,
			counters = counters and counters[sid],
			profile = prof,
			tags = tags and tags[sid],
			fallback = s.fallback,
			trace = true,
		})
		self.slots[sid] = { spec = s, brain = b, next = 0.0, due_since = nil }
	end
	self.budgetGiven = budget ~= nil
	self.parent = {}
	self.groupOf = {} -- member -> its group (a commander may lead several groups)
	for _, g in roster.groups or {} do
		for _, m in g.members or {} do
			self.parent[m] = g.commander
			self.groupOf[m] = g
		end
	end
	self.directive = {} -- member -> { from, directive } or { from, expired }
	self.binding = nil -- set by the host: resolved versions this team was built from
	self.t = 0.0
	self.obs = {}
	return self
end

function Team.depth(self, sid: string): number
	local d = 0
	while self.parent[sid] ~= nil do
		sid = self.parent[sid]
		d += 1
	end
	return d
end

local function priorityOf(st): number
	return st.spec.priority or 0
end

-- Recomputes the member's directive lean from its commander's current option.
function Team._applyDirective(self, member: string)
	local b = self.slots[member].brain
	local extra, parts = {}, {}
	for _, o in b.ids do
		extra[o] = 0.0
		parts[o] = {}
	end
	local c = self.parent[member]
	local info = nil
	if c ~= nil then
		local cur = self.slots[c].brain.current
		local g = self.groupOf[member]
		local co = self.obs[c]
		local expired = nil
		if co == nil then
			expired = "commander_not_observed"
		elseif cur == nil then
			expired = "commander_has_no_plan"
		elseif co.allowed ~= nil and not table.find(co.allowed, cur) then
			expired = "commander_option_not_allowed"
		end
		local d = nil
		if not expired then
			local byOption = (g.directives or {})[cur]
			d = byOption and byOption[member]
		end
		if expired then
			info = { from = c, expired = expired }
		end
		if d then
			local lean = Roster.DIRECTIVE_MAX
			for o, v in d.prefer or {} do
				if extra[o] ~= nil then
					extra[o] += lean * v
					parts[o].directive = (parts[o].directive or 0.0) + lean * v
				end
			end
			for o, v in d.avoid or {} do
				if extra[o] ~= nil then
					extra[o] -= lean * v
					parts[o].directive = (parts[o].directive or 0.0) - lean * v
				end
			end
			info = { from = c, directive = cur }
		end
	end
	b:setExtra(extra, parts)
	self.directive[member] = info
end

-- obs: { [slot] = { features = {...}, allowed = {...}?, can_switch = bool? } }. Slots missing from obs are skipped
-- this step (reported). requests: { { slot, resource, amount, priority? } }. Returns
-- { t, decisions = { { slot, receipt, check, current, forced, directive } }, overdue, skipped, grants, refused }.
function Team.step(self, now: number, obs: any, requests: any?)
	self.t = now
	self.obs = obs
	local out = { t = now, decisions = newArray(), overdue = newArray(), skipped = newArray(), grants = newArray(),
		refused = newArray() }
	local forced, due, isForced = {}, {}, {}
	for _, sid in sortedKeys(self.slots) do
		local st = self.slots[sid]
		local o = obs[sid]
		if o == nil then
			table.insert(out.skipped, sid)
			continue
		end
		local b = st.brain
		local allowed = o.allowed
		if b.current ~= nil and allowed ~= nil and not table.find(allowed, b.current) then
			table.insert(forced, sid)
			isForced[sid] = true
		elseif now + TIME_EPS >= st.next then
			if st.due_since == nil then
				st.due_since = now
			end
			table.insert(due, sid)
		end
	end
	local depth = {}
	for sid in self.slots do
		depth[sid] = self:depth(sid)
	end
	table.sort(forced, function(a, b)
		if depth[a] ~= depth[b] then
			return depth[a] < depth[b]
		end
		local pa, pb = -priorityOf(self.slots[a]), -priorityOf(self.slots[b])
		if pa ~= pb then
			return pa < pb
		end
		return a < b
	end)
	table.sort(due, function(a, b)
		local sa, sb = self.slots[a], self.slots[b]
		if sa.due_since ~= sb.due_since then
			return sa.due_since < sb.due_since
		end
		if depth[a] ~= depth[b] then
			return depth[a] < depth[b]
		end
		local pa, pb = -priorityOf(sa), -priorityOf(sb)
		if pa ~= pb then
			return pa < pb
		end
		return a < b
	end)
	local limit = if self.budget ~= nil then self.budget else #due
	local run = table.clone(forced)
	for n, sid in due do
		if n <= limit then
			table.insert(run, sid)
		else
			table.insert(out.overdue, { slot = sid, due_since = self.slots[sid].due_since })
		end
	end
	for _, sid in run do
		local st = self.slots[sid]
		local o = obs[sid]
		if self.parent[sid] ~= nil then
			self:_applyDirective(sid)
		end
		local b = st.brain
		local r = b:think(o.features, now, o.allowed, if o.can_switch == nil then true else o.can_switch)
		st.next = now + (st.spec.every or 0.0)
		st.due_since = nil
		table.insert(out.decisions, { slot = sid, receipt = r, check = b.lastCheck, current = b.current,
			forced = isForced[sid] == true, directive = self.directive[sid] })
	end
	out.grants, out.refused = self:_grant(requests or {})
	return out
end

function Team._grant(self, requests: any)
	local left = {}
	for k, v in self.roster.resources or {} do
		left[k] = units(v.per_step or 0.0)
	end
	local grants, refused, valid = newArray(), newArray(), {}
	for i, rq in ipairs(requests) do
		local bad = requestProblem(rq)
		if bad then
			if type(rq) == "table" then
				local r = shallow(rq)
				r.reason = bad
				table.insert(refused, r)
			else
				table.insert(refused, { request = rq, reason = bad })
			end
		else
			table.insert(valid, { pri = -(rq.priority or 0), amt = units(rq.amount), i = i, rq = rq })
		end
	end
	table.sort(valid, function(a, b)
		if a.pri ~= b.pri then
			return a.pri < b.pri
		end
		if a.rq.slot ~= b.rq.slot then
			return a.rq.slot < b.rq.slot
		end
		if a.rq.resource ~= b.rq.resource then
			return a.rq.resource < b.rq.resource
		end
		if a.amt ~= b.amt then
			return a.amt < b.amt
		end
		return a.i < b.i
	end)
	for _, v in valid do
		local rq, amt = v.rq, v.amt
		local res = rq.resource
		if left[res] == nil then
			local r = shallow(rq)
			r.reason = "unknown_resource"
			table.insert(refused, r)
		elseif self.slots[rq.slot] == nil then
			local r = shallow(rq)
			r.reason = "unknown_slot"
			table.insert(refused, r)
		elseif amt <= left[res] then
			left[res] -= amt
			local g = shallow(rq)
			g.amount = amt / Roster.UNITS -- the counted amount: what was taken from the budget
			table.insert(grants, g)
		else
			local r = shallow(rq)
			r.reason = "budget_spent"
			r.left = left[res] / Roster.UNITS
			table.insert(refused, r)
		end
	end
	return grants, refused
end

-- The team as plain data (format jac-game-team-state/1): keep it with jsonEncode in a StringValue or your own save.
function Team.state(self)
	local slots = {}
	for sid, st in self.slots do
		slots[sid] = { brain = st.brain:state(), next = st.next, due_since = st.due_since,
			memory = if st.brain.memory then st.brain.memory:toTable() else nil }
	end
	-- budget is always written: 0 means no limit, so a save that lost the field is refused, never uncapped
	return { format = Roster.STATE_FORMAT, t = self.t, budget = self.budget or 0, binding = self.binding, slots = slots }
end

-- JSON shapes. A Luau table stands for both a JSON object and a JSON array: arrays read by jsonDecode (and made by
-- state()) are marked; an unmarked table is a list when its keys are exactly 1..n (so an empty table is an empty list)
-- and an object when it is not a marked array and has no element 1.
local function isList(v: any): boolean
	if type(v) ~= "table" or v == NULL then
		return false
	end
	local n = 0
	for k in v do
		if type(k) ~= "number" then
			return false
		end
		n += 1
	end
	return n == #v
end

local function isObject(v: any): boolean
	return type(v) == "table" and v ~= NULL and not isArrayMarked(v) and v[1] == nil
end

-- What is wrong with one slot's saved team record, or nil (the same checks, in the same order, in every runtime). A
-- save always has next and the brain's last_switch, next_think, rng and story; current, due_since and memory may be
-- absent or null.
local function slotProblem(s: any): string?
	if not isObject(s) then
		return "the record is not an object"
	end
	if not finite(s.next) then
		return "next is not a number"
	end
	if not isNull(s.due_since) and not finite(s.due_since) then
		return "due_since is not a number"
	end
	local b = s.brain
	if not isObject(b) then
		return "there is no brain state"
	end
	if not isNull(b.current) and type(b.current) ~= "string" then
		return "the brain's current option is not text"
	end
	if not finite(b.last_switch) then
		return "the brain's last_switch is not a number"
	end
	if not finite(b.next_think) then
		return "the brain's next_think is not a number"
	end
	if not (isInt(b.rng) and b.rng >= 1 and b.rng < RNG_M) then
		return "the brain's rng is not a whole number from 1 to 2147483646"
	end
	if not isList(b.story) then
		return "the brain's story is not a list"
	end
	for _, e in b.story do
		if not isObject(e) then
			return "the brain's story has an entry that is not an object"
		end
	end
	local m = s.memory
	if not isNull(m) then
		if not isObject(m) then
			return "memory is not an object"
		end
		if not isNull(m.matches) and not (isInt(m.matches) and m.matches >= 0) then
			return "memory matches is not a whole number"
		end
		if not isNull(m.traits) then
			if not isObject(m.traits) then
				return "memory traits is not an object"
			end
			for _, v in m.traits do
				if not (finite(v) and v >= 0 and v <= 1) then
					return "a memory trait is not a number from 0 to 1"
				end
			end
		end
	end
	return nil
end

function Team.restoreProblem(self, d: any): string?
	if type(d) ~= "table" or d.format ~= Roster.STATE_FORMAT then
		return "not a " .. Roster.STATE_FORMAT .. " save"
	end
	local saved = sortedKeys(if type(d.slots) == "table" then d.slots else nil)
	local mine = sortedKeys(self.slots)
	local same = #saved == #mine
	if same then
		for i = 1, #mine do
			if saved[i] ~= mine[i] then
				same = false
				break
			end
		end
	end
	if not same then
		local missing, extra = {}, {}
		for _, s in mine do
			if not table.find(saved, s) then
				table.insert(missing, s)
			end
		end
		for _, s in saved do
			if self.slots[s] == nil then
				table.insert(extra, s)
			end
		end
		return string.format("the save has different slots (missing: %s; not in this roster: %s)",
			if #missing > 0 then table.concat(missing, ", ") else "none",
			if #extra > 0 then table.concat(extra, ", ") else "none")
	end
	if self.binding ~= nil and not deepEqual(d.binding, self.binding) then
		return "the save was made with other versions of this team's models, personalities or memories"
	end
	-- every field a restore reads is checked first, so a bad save is refused whole and changes nothing
	if not finite(d.t) then
		return "the save's time is not a number"
	end
	if not (isInt(d.budget) and d.budget >= 0 and d.budget <= Roster.LIMIT) then
		return "the save's budget is not a whole number from 0 to 1000000000 (0 means no limit)"
	end
	for _, sid in saved do
		local why = slotProblem(d.slots[sid])
		if why then
			return string.format("slot %s: %s", sid, why)
		end
		local cur = d.slots[sid].brain.current
		if type(cur) == "string" and not table.find(self.slots[sid].brain.ids, cur) then
			return string.format("slot %s: the saved current option %s is not an option of this slot's model", sid, cur)
		end
	end
	return nil
end

-- Restores a save from state() (or its JSON, decoded). Refuses a save from a different team (other slots, or
-- another binding) with an error "incompatible save: ...".
function Team.restore(self, d: any)
	local problem = self:restoreProblem(d)
	if problem then
		error("incompatible save: " .. problem, 0)
	end
	d = denull(d)
	self.t = d.t or 0.0
	if not self.budgetGiven then
		self.budget = if d.budget == 0 then nil else d.budget -- 0: no limit
	end
	for sid, s in d.slots do
		local st = self.slots[sid]
		st.brain:restore(s.brain)
		st.next = s.next or 0.0
		st.due_since = s.due_since
		st.brain.memory = if s.memory ~= nil then Memory.new(s.memory) else nil
	end
end

-- Starter interpreter (format jac-game-starter/1) ---------------------------------------------------------------
-- One JSON specification runs the same small game in every runtime: sides, state, options with effects, costs,
-- cooldowns and requirements, events, interactions, rounds, observations and an end check. Exact operations only,
-- and independent dice streams per seat (action, world) plus shared world and event streams, each seeded with
-- slotSeed(seed, "<kind>:<seat>") or "<kind>:shared". Seats are numbered from 0, as in the reference; choices and
-- log entries name agents "<side>:<agent>".

local Starter = {}
JacGameBrain.Starter = Starter
Starter.FORMAT = "jac-game-starter/1"

local Match = {}
Match.__index = Match
Starter.Match = Match
JacGameBrain.Match = Match

local function isEffectList(v: any): boolean
	return type(v) == "table" and (v[1] ~= nil or isArrayMarked(v))
end

-- Upkeep as phases: a list of effect lists, or one flat list (a single phase).
local function upkeepPhases(spec: any): { any }
	local u = spec.upkeep
	if type(u) == "table" and #u > 0 then
		if isEffectList(u[1]) then
			return u
		end
		return { u }
	end
	return {}
end
Starter.upkeepPhases = upkeepPhases

function Match.new(spec: any, seed: number)
	local self = setmetatable({}, Match)
	self.spec = spec
	local n = trunc(spec.sides or 2)
	self.n = n
	self.streams = {}
	for _, kind in { "action", "world", "event" } do
		local list = {}
		for i = 0, n - 1 do
			list[i + 1] = Rng.new(slotSeed(seed, string.format("%s:%d", kind, i)))
		end
		list[n + 1] = Rng.new(slotSeed(seed, kind .. ":shared"))
		self.streams[kind] = list
	end
	self.kind = "world"
	self.rng = self.streams.world[n + 1]
	self.roundShare = 0.0
	self.roundWinners = 0.0
	self.agentsPerSide = trunc(spec.agents_per_side or 1)
	self.tick = spec.tick or 1.0
	self.length = spec.length or 60.0
	self.t = 0.0
	self.side = {}
	for i = 1, n do
		local s = {}
		for k, v in spec.state or {} do
			s[k] = v.init or 0.0
		end
		self.side[i] = s
	end
	self.shared = {}
	for k, v in spec.shared or {} do
		self.shared[k] = v.init or 0.0
	end
	self.cooldown = {}
	self.choice = {}
	for i = 1, n do
		self.cooldown[i] = {}
		self.choice[i] = {}
		for k = 1, self.agentsPerSide do
			self.cooldown[i][k] = {}
		end
	end
	self.events = {} -- event id -> ticks left
	self.lastPick = {} -- "<side>:<agent>" -> the option it submitted the last time its side acted (for mate_ features)
	self.over = false
	self.winner = nil
	self.turn = 0 -- turn-based games: which seat acts
	self.log = newArray()
	-- the deal: shared setup first (a kickoff coin), then each seat's setup in order (world dice)
	self:_apply(spec.setup_shared, 0, true)
	for i = 0, n - 1 do
		self:_apply(spec.setup, i, false)
	end
	return self
end

function Match.otherOf(self, i: number): number
	if self.n == 2 then
		return 1 - i
	end
	-- several opponents: "other" is the leading opponent by the specification's score variable
	local key = self.spec.leader_var
	local best = nil
	for j = 0, self.n - 1 do
		if j ~= i and (best == nil or (self.side[j + 1][key] or 0.0) > (self.side[best + 1][key] or 0.0)) then
			best = j
		end
	end
	return best
end

-- Evaluates an expression for seat i (0-based). Operands evaluate left to right, and only where the reference
-- evaluates them, so a "rand" draws exactly when it does there.
function Match.ev(self, e: any, i: number): number
	local te = type(e)
	if te == "number" then
		return e
	elseif te == "boolean" then
		return if e then 1.0 else 0.0
	elseif te ~= "table" then
		error("JacGameBrain: bad expression " .. tostring(e), 0)
	end
	local op, a = next(e)
	if op == nil or next(e, op) ~= nil then
		error("JacGameBrain: bad expression (an expression is a number or an object with one operation)", 0)
	end
	if op == "var" then
		return self.side[i + 1][a] or 0.0
	elseif op == "other" then
		return self.side[self:otherOf(i) + 1][a] or 0.0
	elseif op == "shared" then
		return self.shared[a] or 0.0
	elseif op == "time" then
		return self.t
	elseif op == "seat" then
		return i
	elseif op == "round_share" then
		return self.roundShare
	elseif op == "round_winners" then
		return self.roundWinners
	elseif op == "add" then
		local v = 0.0
		for _, x in a do
			v += self:ev(x, i)
		end
		return v
	elseif op == "mul" then
		local v = 1.0
		for _, x in a do
			v *= self:ev(x, i)
		end
		return v
	elseif op == "sub" then
		local x = self:ev(a[1], i)
		local y = self:ev(a[2], i)
		return x - y
	elseif op == "div" then
		local d = self:ev(a[2], i) -- the divisor first, as the reference does
		if d == 0.0 then
			return 0.0
		end
		return self:ev(a[1], i) / d
	elseif op == "min" or op == "max" then
		local vals = {}
		for n, x in a do
			vals[n] = self:ev(x, i)
		end
		local m = vals[1]
		for n = 2, #vals do
			local v = vals[n]
			if (op == "min" and v < m) or (op == "max" and v > m) then
				m = v
			end
		end
		return m
	elseif op == "clamp" then
		local x = self:ev(a[1], i)
		local lo = self:ev(a[2], i)
		local hi = self:ev(a[3], i)
		return clamp(x, lo, hi)
	elseif op == "gte" or op == "lte" or op == "gt" or op == "lt" or op == "eq" then
		local x = self:ev(a[1], i)
		local y = self:ev(a[2], i)
		local r
		if op == "gte" then
			r = x >= y
		elseif op == "lte" then
			r = x <= y
		elseif op == "gt" then
			r = x > y
		elseif op == "lt" then
			r = x < y
		else
			r = x == y
		end
		return if r then 1.0 else 0.0
	elseif op == "if" then
		if self:ev(a[1], i) ~= 0.0 then
			return self:ev(a[2], i)
		end
		return self:ev(a[3], i)
	elseif op == "rand" then
		local lo = self:ev(a[1], i)
		local hi = self:ev(a[2], i)
		return lo + (hi - lo) * self.rng:randf()
	end
	error("JacGameBrain: unknown expression " .. tostring(op), 0)
end

-- Features for side i (0-based): { [name] = value }.
function Match.observe(self, i: number, _k: number?): { [string]: number }
	local out = {}
	for _, o in self.spec.observations or {} do
		out[o.feature] = self:ev(o.expr, i)
	end
	return out
end

-- The features agent k of side i reads this tick: the side's observations and, in a team starter (team_features,
-- several agents per side), one mate_<option> feature per option: how many teammates hold it. The rule, the same in
-- every runtime and in the app: a teammate that acts earlier in this tick (a lower agent number) counts with the
-- option it chose this tick (pass the choices made so far this tick, "<side>:<agent>" -> option); a teammate that
-- acts later counts with the option it submitted the last time its side acted; a teammate with no option counts for
-- none. Call it for agents in order (k = 0, 1, ...), as the match runner does. Observations never draw dice
-- (Starter.check refuses that), so calling this once per agent changes nothing in the match.
function Match.observeAgent(self, i: number, k: number, choices: { [string]: string }?): { [string]: number }
	local out = self:observe(i, k)
	local aps = self.agentsPerSide
	if self.spec.team_features == true and aps > 1 then
		for _, o in sortedKeys(self.spec.options) do
			local c = 0
			for j = 0, aps - 1 do
				if j ~= k then
					local key = string.format("%d:%d", i, j)
					local role = if j < k then (choices and choices[key]) else self.lastPick[key]
					if role == o then
						c += 1
					end
				end
			end
			out["mate_" .. o] = c
		end
	end
	return out
end

-- Which sides act this tick, in the order their choices resolve (0-based seats).
function Match.acting(self): { number }
	if self.spec.turn_based then
		return { self.turn % self.n }
	end
	local first = math.floor(self.t / self.tick + 0.5) % self.n
	local out = {}
	for j = 0, self.n - 1 do
		out[j + 1] = (first + j) % self.n
	end
	return out
end

local function requiresMet(self, o, i): boolean
	for _, r in o.requires or {} do
		if self:ev(r, i) == 0.0 then
			return false
		end
	end
	return true
end

local function choiceHas(self, i: number, o: string): boolean
	local row = self.choice[i + 1]
	for k = 1, self.agentsPerSide do
		if row[k] == o then
			return true
		end
	end
	return false
end

-- The options agent k of side i may choose now, sorted (taken: exclusive options teammates already took).
function Match.allowed(self, i: number, k: number?, taken: { string }?): { string }
	local out = newArray()
	if not table.find(self:acting(), i) then
		return out
	end
	local kk = (k or 0) + 1
	for _, oid in sortedKeys(self.spec.options) do
		local o = self.spec.options[oid]
		if (self.cooldown[i + 1][kk][oid] or 0) > 0 then
			continue
		end
		if not requiresMet(self, o, i) then
			continue
		end
		if o.exclusive and taken ~= nil and table.find(taken, oid) then
			continue
		end
		table.insert(out, oid)
	end
	return out
end

function Match._apply(self, effects: any, i: number, shared: boolean?)
	self.rng = self.streams[self.kind][if shared then self.n + 1 else i + 1]
	if effects == nil then
		return
	end
	local spec = self.spec
	for _, f in effects do
		local tgt = f.target or "self"
		local targets
		if tgt == "self" then
			targets = { i }
		elseif tgt == "other" then
			targets = { self:otherOf(i) }
		elseif tgt == "all_others" then
			targets = {}
			for j = 0, self.n - 1 do
				if j ~= i then
					table.insert(targets, j)
				end
			end
		elseif tgt == "shared" then
			targets = { -1 }
		else
			error("JacGameBrain: bad target " .. tostring(tgt), 0)
		end
		for _, j in targets do
			local isShared = j == -1
			local store = if isShared then self.shared else self.side[j + 1]
			local var = f.var
			local old = store[var] or 0.0
			local new
			if f.set ~= nil then
				new = self:ev(f.set, i)
			elseif f.add ~= nil then
				new = old + self:ev(f.add, i)
			elseif f.mul ~= nil then
				new = old * self:ev(f.mul, i)
			else
				error("JacGameBrain: an effect needs set, add or mul", 0)
			end
			local defs = if isShared then spec.shared else spec.state
			local def = defs and defs[var]
			if type(def) == "table" then
				if def.min ~= nil then
					new = math.max(new, def.min)
				end
				if def.max ~= nil then
					new = math.min(new, def.max)
				end
			end
			store[var] = new
		end
	end
end

-- choices: { ["<side>:<agent>"] = option } for this tick only; an agent with no choice does nothing. A choice from
-- a side that is not acting, or one that is not allowed now, is refused (logged). Then options, interactions,
-- upkeep phases, round showdowns and events apply, and time advances. Returns true when the match is over.
function Match.step(self, choices: { [string]: string }): boolean
	if self.over then
		return true
	end
	local spec = self.spec
	local n, aps = self.n, self.agentsPerSide
	local acting = self:acting()
	-- what each agent of an acting side submitted (nil: nothing), for the next tick's mate_ features
	for _, i in acting do
		for k = 0, aps - 1 do
			local key = string.format("%d:%d", i, k)
			self.lastPick[key] = choices[key]
		end
	end
	for i = 1, n do
		self.choice[i] = {}
	end
	for i = 0, n - 1 do
		local taken = {}
		for k = 0, aps - 1 do
			local key = string.format("%d:%d", i, k)
			local oid = choices[key]
			if oid == nil then
				continue
			end
			if not table.find(acting, i) or not table.find(self:allowed(i, k, taken), oid) then
				table.insert(self.log, { t = self.t, refused = key, option = oid })
				continue
			end
			self.choice[i + 1][k + 1] = oid
			if spec.options[oid].exclusive then
				table.insert(taken, oid)
			end
		end
	end
	self.kind = "action"
	for _, i in acting do
		for k = 0, aps - 1 do
			local oid = self.choice[i + 1][k + 1]
			if oid == nil then
				continue
			end
			local o = spec.options[oid]
			if not requiresMet(self, o, i) then
				self.choice[i + 1][k + 1] = nil
				table.insert(self.log, { t = self.t, fizzled = string.format("%d:%d", i, k), option = oid })
				continue
			end
			self:_apply(o.effects, i, false)
			if o.cooldown and o.cooldown ~= 0 then
				self.cooldown[i + 1][k + 1][oid] = trunc(o.cooldown) + 1
			end
		end
	end
	local missed = spec.missed_turn
	if type(missed) == "table" and #missed > 0 then
		for _, i in acting do
			for k = 0, aps - 1 do
				if self.choice[i + 1][k + 1] == nil then
					self:_apply(missed, i, false)
					table.insert(self.log, { t = self.t, missed_turn = string.format("%d:%d", i, k) })
				end
			end
		end
	end
	for _, rule in spec.interactions or {} do
		local a, b = rule.when[1], rule.when[2]
		for _, i in acting do
			for j = 0, n - 1 do
				if i == j then
					continue
				end
				if choiceHas(self, i, a) and choiceHas(self, j, b) then
					self:_apply(rule.effects, i, false)
				end
			end
		end
	end
	self.kind = "world"
	for _, phase in upkeepPhases(spec) do
		for i = 0, n - 1 do
			self:_apply(phase, i, false)
		end
	end
	local rnd = spec.round
	if type(rnd) == "table" and (math.floor(self.t / self.tick + 0.5) + 1) % trunc(rnd.every) == 0 then
		self:_showdown(rnd)
	end
	self.kind = "event"
	local dice = self.streams.event[n + 1]
	for _, ev in spec.events or {} do
		local eid = ev.id
		if (self.events[eid] or 0) > 0 then
			self.events[eid] -= 1
			if self.events[eid] == 0 then
				self:_apply(ev["end"], 0, true)
			end
		elseif dice:randf() < ev.chance then
			self.events[eid] = trunc(ev.duration or 1)
			self:_apply(ev.start, 0, true)
		end
	end
	self.kind = "world"
	for i = 1, n do
		for k = 1, aps do
			local cd = self.cooldown[i][k]
			for _, oid in sortedKeys(cd) do
				cd[oid] -= 1
				if cd[oid] <= 0 then
					cd[oid] = nil
				end
			end
		end
	end
	if spec.turn_based then
		self.turn += 1
	end
	self.t += self.tick
	self:_checkEnd()
	return self.over
end

-- End of a round: the eligible seats with the highest rank win; each runs the award with round_share =
-- 1 / winners. Then every seat runs the reset effects, then the shared reset.
function Match._showdown(self, rnd: any)
	local ranks = {}
	for i = 0, self.n - 1 do
		local eligible = if rnd.eligible == nil then 1 else rnd.eligible
		if self:ev(eligible, i) ~= 0.0 then
			table.insert(ranks, { self:ev(rnd.rank, i), i })
		end
	end
	local top = newArray()
	if #ranks > 0 then
		local best = -math.huge
		for _, r in ranks do
			best = math.max(best, r[1])
		end
		for _, r in ranks do
			if r[1] == best then
				table.insert(top, r[2])
			end
		end
	end
	self.roundWinners = #top
	self.roundShare = if #top > 0 then 1.0 / #top else 0.0
	for _, w in top do
		self:_apply(rnd.award, w, false)
	end
	table.insert(self.log, { t = self.t, round_winners = top })
	for i = 0, self.n - 1 do
		self:_apply(rnd.reset, i, false)
	end
	self:_apply(rnd.reset_shared, 0, true)
	self.roundShare = 0.0
	self.roundWinners = 0.0
end

local function anyTrue(self, conds, i): boolean
	for _, c in conds or {} do
		if self:ev(c, i) ~= 0.0 then
			return true
		end
	end
	return false
end

-- Every side is checked together: one winner wins; with two sides, one loser loses; several winners, or every
-- side losing at once, is a draw.
function Match._checkEnd(self)
	local finish = self.spec["end"] or {}
	local won, lost = {}, {}
	for i = 0, self.n - 1 do
		if anyTrue(self, finish.win_if, i) then
			table.insert(won, i)
		end
	end
	for i = 0, self.n - 1 do
		if anyTrue(self, finish.lose_if, i) then
			table.insert(lost, i)
		end
	end
	if #won > 0 then
		self.over = true
		self.winner = if #won == 1 then won[1] else self:_best(won)
		return
	end
	if #lost > 0 then
		local alive = {}
		for i = 0, self.n - 1 do
			if not table.find(lost, i) then
				table.insert(alive, i)
			end
		end
		if #alive <= 1 then
			self.over = true
			self.winner = alive[1]
			return
		end
	end
	if self.t >= self.length then
		self.over = true
		local score = finish.score
		if score ~= nil then
			local vals, best = {}, -math.huge
			for i = 0, self.n - 1 do
				vals[i + 1] = self:ev(score, i)
				best = math.max(best, vals[i + 1])
			end
			local leaders = {}
			for i = 0, self.n - 1 do
				if vals[i + 1] == best then
					table.insert(leaders, i)
				end
			end
			self.winner = if #leaders == 1 then leaders[1] else nil
		else
			self.winner = nil
		end
	end
end

-- Among seats that finished together, the single highest score; a tie is a draw.
function Match._best(self, seats: { number }): number?
	local score = (self.spec["end"] or {}).score
	if score == nil then
		return nil
	end
	local vals, best = {}, -math.huge
	for n, i in seats do
		vals[n] = self:ev(score, i)
		best = math.max(best, vals[n])
	end
	local top = {}
	for n, i in seats do
		if vals[n] == best then
			table.insert(top, i)
		end
	end
	return if #top == 1 then top[1] else nil
end

-- { winner (seat number, 0-based, or nil for a draw), length, scores (JacGameBrain.null without a score),
--   state (per seat), shared }
function Match.result(self)
	local score = (self.spec["end"] or {}).score
	local scores, state = newArray(), newArray()
	for i = 0, self.n - 1 do
		scores[i + 1] = if score ~= nil then self:ev(score, i) else NULL
		state[i + 1] = shallow(self.side[i + 1])
	end
	return { winner = self.winner, length = self.t, scores = scores, state = state, shared = shallow(self.shared) }
end

-- Problems as sentences; an empty list means the specification can be played.
local ARITY = { add = { 1, nil }, mul = { 1, nil }, min = { 1, nil }, max = { 1, nil }, sub = { 2, 2 }, div = { 2, 2 },
	gte = { 2, 2 }, lte = { 2, 2 }, gt = { 2, 2 }, lt = { 2, 2 }, eq = { 2, 2 }, clamp = { 3, 3 }, ["if"] = { 3, 3 },
	rand = { 2, 2 } }

local function repr(v: any): string
	if type(v) == "string" then
		return "'" .. v .. "'"
	end
	return tostring(v)
end

local function checkExpr(e: any, state, shared, where: string, out: { string })
	if type(e) == "boolean" or type(e) == "number" then
		return
	end
	if type(e) ~= "table" then
		table.insert(out, where .. ": an expression is a number or an object with one operation")
		return
	end
	local op, a = next(e)
	if op == nil or next(e, op) ~= nil then
		table.insert(out, where .. ": an expression is a number or an object with one operation")
		return
	end
	if op == "var" or op == "other" then
		if state[a] == nil then
			table.insert(out, string.format("%s: %s %s is not in state", where, op, repr(a)))
		end
	elseif op == "shared" then
		if shared[a] == nil then
			table.insert(out, string.format("%s: shared %s is not in shared", where, repr(a)))
		end
	elseif op == "time" or op == "seat" or op == "round_share" or op == "round_winners" then
		if a ~= true then
			table.insert(out, string.format("%s: %s takes true", where, op))
		end
	elseif ARITY[op] then
		local lo, hi = ARITY[op][1], ARITY[op][2]
		if type(a) ~= "table" or #a < lo or (hi ~= nil and #a > hi) then
			table.insert(out, string.format("%s: %s takes %s arguments", where, op,
				if lo == hi then tostring(lo) else string.format("%d or more", lo)))
			return
		end
		for _, x in a do
			checkExpr(x, state, shared, where, out)
		end
	else
		table.insert(out, string.format("%s: unknown operation %s", where, repr(op)))
	end
end

local function checkEffects(effects: any, state, shared, where: string, out: { string })
	if effects == nil then
		return
	end
	if type(effects) ~= "table" then
		table.insert(out, where .. ": effects must be a list")
		return
	end
	for _, f in effects do
		if type(f) ~= "table" then
			table.insert(out, where .. ": an effect must be an object")
			continue
		end
		local tgt = f.target or "self"
		if tgt ~= "self" and tgt ~= "other" and tgt ~= "shared" and tgt ~= "all_others" then
			table.insert(out, string.format("%s: target %s is not self, other, shared or all_others", where, repr(tgt)))
			continue
		end
		local names = if tgt == "shared" then shared else state
		if f.var == nil or names[f.var] == nil then
			table.insert(out, string.format("%s: var %s is not in %s", where, repr(f.var),
				if tgt == "shared" then "shared" else "state"))
		end
		local ops = {}
		for _, k in { "set", "add", "mul" } do
			if f[k] ~= nil then
				table.insert(ops, k)
			end
		end
		if #ops ~= 1 then
			table.insert(out, where .. ": an effect needs exactly one of set, add or mul")
			continue
		end
		checkExpr(f[ops[1]], state, shared, where, out)
	end
end

local function hasRand(e: any): boolean
	if type(e) == "table" then
		if e.rand ~= nil then
			return true
		end
		for _, v in e do
			if hasRand(v) then
				return true
			end
		end
	end
	return false
end

function Starter.check(spec: any): { string }
	local out: { string } = {}
	if type(spec) ~= "table" then
		return { "the specification is not an object" }
	end
	if spec.format ~= Starter.FORMAT then
		table.insert(out, "format is not " .. Starter.FORMAT)
	end
	local opts = if type(spec.options) == "table" then spec.options else {}
	if next(opts) == nil then
		table.insert(out, "options must hold at least one option")
	end
	if type(spec.observations) ~= "table" or #spec.observations == 0 then
		table.insert(out, "observations must name at least one feature")
	end
	local n = if spec.sides == nil then 2 else spec.sides
	if not isInt(n) or n < 2 or n > 8 then
		table.insert(out, "sides must be 2 to 8")
	end
	for _, oid in sortedKeys(opts) do
		if #oid > 64 or not string.match(oid, "^[a-z0-9][a-z0-9_%-]*$") then
			table.insert(out, string.format("option id %s must be lower-case letters, digits, - or _ (up to 64)", repr(oid)))
		end
	end
	local fixed = {}
	for _, oid in sortedKeys(opts) do
		if type(opts[oid]) == "table" then
			table.insert(fixed, { "requires", opts[oid].requires or false })
		end
	end
	local obsExprs = {}
	for _, o in spec.observations or {} do
		if type(o) == "table" then
			table.insert(obsExprs, o.expr or false)
		end
	end
	table.insert(fixed, { "observations", obsExprs })
	local finish = if type(spec["end"]) == "table" then spec["end"] else {}
	table.insert(fixed, { "end", { finish.win_if or {}, finish.lose_if or {}, finish.score or false } })
	local rnd = if type(spec.round) == "table" then spec.round else {}
	table.insert(fixed, { "round rank and eligible", { rnd.rank or false, rnd.eligible or false } })
	for _, pair in fixed do
		if hasRand(pair[2]) then
			table.insert(out, pair[1] .. " must not draw random numbers (only effects, events and rounds may)")
		end
	end
	local state = if type(spec.state) == "table" then spec.state else {}
	local shared = if type(spec.shared) == "table" then spec.shared else {}
	for _, src in { state, shared } do
		for _, name in sortedKeys(src) do
			local d = src[name]
			if type(d) ~= "table" then
				table.insert(out, string.format("state %s must be an object", repr(name)))
				continue
			end
			for _, k in { "init", "min", "max" } do
				if d[k] ~= nil and type(d[k]) ~= "number" then
					table.insert(out, string.format("state %s: %s must be a number", repr(name), k))
				end
			end
		end
	end
	if spec.leader_var ~= nil and state[spec.leader_var] == nil then
		table.insert(out, string.format("leader_var %s is not in state", repr(spec.leader_var)))
	end
	for _, oid in sortedKeys(opts) do
		local o = opts[oid]
		if type(o) ~= "table" then
			table.insert(out, string.format("option %s must be an object", repr(oid)))
			continue
		end
		for _, r in o.requires or {} do
			checkExpr(r, state, shared, "option " .. oid .. " requires", out)
		end
		checkEffects(o.effects, state, shared, "option " .. oid, out)
		if o.cooldown ~= nil and (not isInt(o.cooldown) or o.cooldown < 0) then
			table.insert(out, "option " .. oid .. ": cooldown must be a whole number of ticks")
		end
	end
	for _, r in spec.interactions or {} do
		local w = if type(r) == "table" then r.when else nil
		if type(w) ~= "table" or #w ~= 2 or opts[w[1]] == nil or opts[w[2]] == nil then
			table.insert(out, "an interaction's when must name two options")
			continue
		end
		checkEffects(r.effects, state, shared, string.format("interaction %s/%s", w[1], w[2]), out)
	end
	local u = spec.upkeep
	if type(u) == "table" and #u > 0 and isEffectList(u[1]) then
		for k, ph in u do
			checkEffects(ph, state, shared, "upkeep phase " .. k, out)
		end
	else
		checkEffects(u, state, shared, "upkeep", out)
	end
	checkEffects(spec.setup, state, shared, "setup", out)
	checkEffects(spec.missed_turn, state, shared, "missed_turn", out)
	checkEffects(spec.setup_shared, state, shared, "setup_shared", out)
	for _, ev in spec.events or {} do
		if type(ev) ~= "table" or type(ev.id) ~= "string" then
			table.insert(out, "an event needs an id")
			continue
		end
		if not finite(ev.chance) or ev.chance < 0 or ev.chance > 1 then
			table.insert(out, "event " .. ev.id .. ": chance must be 0 to 1")
		end
		local d = if ev.duration == nil then 1 else ev.duration
		if not isInt(d) or d < 1 then
			table.insert(out, "event " .. ev.id .. ": duration must be a whole number of ticks, at least 1")
		end
		for _, k in { "start", "end" } do
			checkEffects(ev[k], state, shared, string.format("event %s %s", ev.id, k), out)
		end
	end
	if spec.round ~= nil then
		local r = spec.round
		if type(r) ~= "table" or not isInt(r.every) or r.every < 1 then
			table.insert(out, "round.every must be a whole number of ticks, at least 1")
		else
			checkExpr(r.rank, state, shared, "round rank", out)
			checkExpr(if r.eligible == nil then 1 else r.eligible, state, shared, "round eligible", out)
			for _, k in { "award", "reset", "reset_shared" } do
				checkEffects(r[k], state, shared, "round " .. k, out)
			end
		end
	end
	for _, o in spec.observations or {} do
		if type(o) ~= "table" or type(o.feature) ~= "string" then
			table.insert(out, "an observation needs a feature name")
			continue
		end
		checkExpr(o.expr, state, shared, "observation " .. o.feature, out)
	end
	for _, k in { "win_if", "lose_if" } do
		for _, c in finish[k] or {} do
			checkExpr(c, state, shared, "end " .. k, out)
		end
	end
	if finish.score ~= nil then
		checkExpr(finish.score, state, shared, "end score", out)
	end
	if isInt(n) and n > 2 and spec.leader_var == nil then
		table.insert(out, "leader_var is required with more than two sides")
	end
	for _, k in { "tick", "length" } do
		local v = if spec[k] == nil then 1 else spec[k]
		if type(v) ~= "number" or v <= 0 then
			table.insert(out, k .. " must be a positive number")
		end
	end
	return out
end

-- Match runner and replays (format jac-game-replay/1) ------------------------------------------------------------
-- Every seat's agent is a table:
--   { kind = "brain", model =, profile =?, difficulty = "normal", seed = 1, tags =?, fallback =?, memory =?,
--     counters =? }
--   { kind = "fixed", option = "push" }      { kind = "random", seed = 5 }
--   { kind = "explorer", seed = 7, switch = 0.25, every = 1 }   (training data)
-- seats[side][agent], 1-based Luau arrays (side 1 is seat 0). Each brain decides every tick from the starter's
-- observations, and only options the game allows are sent. A match is reproducible from its seed and seats.

local Sim = {}
JacGameBrain.Sim = Sim
Sim.REPLAY_FORMAT = "jac-game-replay/1"

local function sigPairs(d: any): string
	local parts = {}
	if type(d) == "table" then
		for _, key in sortedKeys(d) do
			table.insert(parts, string.format("%s=%.6f", key, d[key]))
		end
	end
	return table.concat(parts, ",")
end

-- Everything in a profile that shapes play, as portable text ("none" without a profile).
function Sim.profileSig(p: any): string
	if isNull(p) or (type(p) == "table" and next(p) == nil) then
		return "none"
	end
	return string.format("%s/%s/%s/%s/%s/%s", tostring(p.id or ""), sigPairs(p.traits), sigPairs(p.prefer),
		sigPairs(p.avoid), sigPairs(p.timing), tostring(if isNull(p.memory_mode) then "auto" else p.memory_mode))
end

-- A model's shape and the sum of its weights (option ids sorted, then weight order), as portable text.
function Sim.modelSig(m: any): string
	local total = 0.0
	local ids = sortedKeys(m.options)
	for _, o in ids do
		for _, w in m.options[o] do
			total += w
		end
	end
	return string.format("%dx%d:%.6f", #ids, #m.features, total)
end

-- A portable label of everything that shapes an agent's play, used for default match ids: every runtime builds the
-- same text (numbers as %.6f), so a revised personality, model or setting gets a different id.
function Sim.label(a: any): string
	if a.kind == "brain" then
		local fallback = if isNull(a.fallback) or a.fallback == "" then "-" else a.fallback
		return string.format("b:%s:%d:%s:%s:%s", a.difficulty or "normal", trunc(a.seed or 1), fallback,
			Sim.profileSig(a.profile), Sim.modelSig(a.model))
	elseif a.kind == "fixed" then
		return "f:" .. a.option
	elseif a.kind == "random" then
		return string.format("r:%d", trunc(a.seed))
	end
	return string.format("e:%d:%.6f:%d", trunc(a.seed), a.switch or 0.25, trunc(a.every or 1))
end

local function teamName(i: number): string
	return string.format("seat%d", i)
end
Sim.team = teamName

-- "<game>-s<seed>-<slotSeed(seed, labels joined by "|")>"
function Sim.defaultMatchId(gameId: string, seed: number, seats: any): string
	local labels = {}
	for _, side in seats do
		for _, a in side do
			table.insert(labels, Sim.label(a))
		end
	end
	return string.format("%s-s%d-%d", gameId, seed, slotSeed(seed, table.concat(labels, "|")))
end

local Runner = {}
Runner.__index = Runner
Sim.Runner = Runner
JacGameBrain.Runner = Runner

-- opts: { record = bool (ticks and decisions with receipts), logEvery = n (training rows every n turns per agent),
--         maxTicks = 100000, matchId = string?, pair = string? }. Step it with runner:step() (one game tick; true
-- when over), or call JacGameBrain.play to run it to the end.
function Runner.new(spec: any, seed: number, seats: any, opts: any?)
	opts = opts or {}
	local self = setmetatable({}, Runner)
	self.spec = spec
	self.seed = seed
	self.seats = seats
	self.recordOn = opts.record == true
	self.logEvery = opts.logEvery or opts.log_every or 0
	self.maxTicks = opts.maxTicks or opts.max_ticks or 100000
	self.matchId = opts.matchId or opts.match_id
	self.pair = opts.pair
	local nSides = trunc(spec.sides or 2)
	local aps = trunc(spec.agents_per_side or 1)
	self.nSides, self.aps = nSides, aps
	self.ids = sortedKeys(spec.options)
	self.exclusive = {}
	for _, o in self.ids do
		if spec.options[o].exclusive then
			self.exclusive[o] = true
		end
	end
	self.runners = {}
	for i, side in seats do
		local row = {}
		for k, a in side do
			if a.kind == "brain" then
				for _, o in sortedKeys(a.model.options) do
					if spec.options[o] == nil then
						error(string.format("JacGameBrain: seat %d:%d: the model's option %s is not an option of %s", i - 1,
							k - 1, o, tostring(spec.id)), 2)
					end
				end
				local b = Brain.new(a.model, a.difficulty or "normal", { seed = a.seed or 1, profile = a.profile,
					tags = a.tags, fallback = a.fallback, trace = self.recordOn, memory = a.memory, counters = a.counters })
				row[k] = { kind = "brain", brain = b }
			elseif a.kind == "fixed" then
				row[k] = { kind = "fixed", option = a.option }
			elseif a.kind == "random" then
				row[k] = { kind = "random", rng = Rng.new(a.seed) }
			elseif a.kind == "explorer" then
				row[k] = { kind = "explorer", rng = Rng.new(a.seed), switch = a.switch or 0.25,
					every = math.max(1, trunc(a.every or 1)), cur = nil }
			else
				error("JacGameBrain: unknown agent kind " .. tostring(a.kind), 2)
			end
		end
		self.runners[i] = row
	end
	self.match = Match.new(spec, seed)
	local nSlots = nSides * aps
	self.ticks, self.decisions = newArray(), newArray()
	self.rows, self.switches, self.reversals, self.usage, self.history = {}, {}, {}, {}, {}
	self.turns, self.fizzled = {}, {}
	for s = 1, nSlots do
		self.rows[s] = {}
		self.switches[s] = 0
		self.reversals[s] = 0
		self.usage[s] = {}
		self.history[s] = {}
		self.turns[s] = 0
		self.fizzled[s] = 0
	end
	self.teamFeatures = spec.team_features == true and aps > 1
	self.n = 0
	self.done = false
	return self
end

-- One tick: every acting agent decides, the game steps. Returns true when the match is over.
function Runner.step(self): boolean
	if self.done then
		return true
	end
	if self.n >= self.maxTicks then
		error(string.format("JacGameBrain: the match passed %d ticks", self.maxTicks), 2)
	end
	local m, aps, n = self.match, self.aps, self.n
	local pending = {}
	local choices, inputs = {}, {}
	for _, i in m:acting() do
		local taken = {}
		for k = 0, aps - 1 do
			local allowed = m:allowed(i, k, taken)
			local slot = i * aps + k + 1
			local key = string.format("%d:%d", i, k)
			-- the same call a game's own loop makes: side observations plus mate_ features (Match.observeAgent)
			local feats = m:observeAgent(i, k, choices)
			if self.recordOn then
				inputs[key] = { features = shallow(feats), allowed = copyArray(allowed) }
			end
			local r = self.runners[i + 1][k + 1]
			local pick = nil
			if r.kind == "brain" then
				local b = r.brain
				local now = m.t
				local rec = if b.current == nil then b:open(feats, now, allowed) else b:think(feats, now, allowed, true)
				if self.recordOn and rec ~= nil then
					local unscored = newArray()
					for _, o in allowed do
						if not table.find(b.ids, o) then
							table.insert(unscored, o)
						end
					end
					table.insert(self.decisions, { tick = n, t = now, seat = key, receipt = rec, check = b.lastCheck,
						features = shallow(feats), allowed = copyArray(allowed), unscored = unscored })
				end
				pick = if b.current ~= nil and table.find(allowed, b.current) then b.current else nil
			elseif r.kind == "fixed" then
				pick = if table.find(allowed, r.option) then r.option else nil
			elseif r.kind == "random" then
				pick = if #allowed > 0 then allowed[r.rng:randi(#allowed) + 1] else nil
			else
				if #allowed > 0 then
					local keep = r.cur ~= nil and table.find(allowed, r.cur) ~= nil
					if not keep or (n % r.every == 0 and r.rng:randf() < r.switch) then
						r.cur = allowed[r.rng:randi(#allowed) + 1]
					end
					pick = r.cur
				end
			end
			if pick ~= nil then
				local h = self.history[slot]
				if #h == 0 or h[#h] ~= pick then
					if #h > 0 then
						self.switches[slot] += 1
						if #h >= 2 and h[#h - 1] == pick then
							self.reversals[slot] += 1
						end
					end
					table.insert(h, pick)
				end
				self.usage[slot][pick] = (self.usage[slot][pick] or 0) + 1
				if self.exclusive[pick] then
					table.insert(taken, pick)
				end
				choices[key] = pick
			end
			if self.logEvery > 0 and self.turns[slot] % self.logEvery == 0 and pick ~= nil then
				local x = shallow(feats)
				x.bias = 1.0
				table.insert(pending, { slot = slot, key = key, row = { t = m.t, option = pick, x = x, actor = k } })
			end
			self.turns[slot] += 1
		end
	end
	local tChoice = m.t
	local logBefore = #m.log
	local done = m:step(choices)
	local fizz = newArray()
	for e = logBefore + 1, #m.log do
		if m.log[e].fizzled ~= nil then
			table.insert(fizz, m.log[e].fizzled)
		end
	end
	for _, p in pending do
		if not table.find(fizz, p.key) then
			table.insert(self.rows[p.slot], p.row)
		end
	end
	for _, f in fizz do
		local a, b = string.match(f, "^(%d+):(%d+)$")
		local s = tonumber(a) * aps + tonumber(b) + 1
		self.fizzled[s] += 1
	end
	if self.recordOn then
		local state = newArray()
		for i, s in m.side do
			state[i] = shallow(s)
		end
		table.insert(self.ticks, { tick = n, t = tChoice, inputs = inputs, choices = choices, fizzled = fizz,
			state = state, shared = shallow(m.shared) })
	end
	self.n += 1
	if done then
		self.done = true
	end
	return self.done
end

-- The match record (a jac-game-replay/1 table). With logEvery > 0 it holds `training`, the trainer-format record:
-- { match, winner, length, sides = { { team, rows = { { t, option, x, actor? } }, fixed?, fixed_team?, learn? } },
-- tags = { pair } }. A team of one fixed option reports fixed; a team of different fixed options reports fixed_team.
function Runner.record(self)
	local m, spec, aps = self.match, self.spec, self.aps
	local agents = newArray()
	for i = 0, self.nSides - 1 do
		for k = 0, aps - 1 do
			local slot = i * aps + k + 1
			local total = 0
			for _, c in self.usage[slot] do
				total += c
			end
			table.insert(agents, { seat = string.format("%d:%d", i, k), switches = self.switches[slot],
				reversals = self.reversals[slot], usage = shallow(self.usage[slot]), ticks_with_choice = total,
				fizzled = self.fizzled[slot] })
		end
	end
	local out = { format = Sim.REPLAY_FORMAT, game = { id = spec.id, name = spec.name or "" }, seed = self.seed,
		sides = self.nSides, agents_per_side = aps, ticks_played = self.n, result = m:result(), agents = agents,
		log = m.log }
	if self.recordOn then
		out.ticks = self.ticks
		out.decisions = self.decisions
	end
	if self.logEvery > 0 then
		local sides = newArray()
		for i = 0, self.nSides - 1 do
			local teamRows, fixed = newArray(), {}
			for k = 0, aps - 1 do
				local r = self.runners[i + 1][k + 1]
				if r.kind == "fixed" then
					table.insert(fixed, r.option)
				else
					for _, row in self.rows[i * aps + k + 1] do
						table.insert(teamRows, row)
					end
				end
			end
			table.sort(teamRows, function(a, b)
				if a.t ~= b.t then
					return a.t < b.t
				end
				return a.actor < b.actor
			end)
			if aps == 1 then
				for n, row in teamRows do
					teamRows[n] = { t = row.t, option = row.option, x = row.x }
				end
			end
			local s = { team = teamName(i), rows = teamRows }
			if #fixed == aps then
				s.learn = false
				local same = true
				for _, o in fixed do
					if o ~= fixed[1] then
						same = false
					end
				end
				if same then
					s.fixed = fixed[1]
				else
					-- different fixed options: no single fixed plan to report
					table.sort(fixed)
					s.fixed_team = newArray(fixed)
				end
			end
			table.insert(sides, s)
		end
		out.training = {
			match = self.matchId or Sim.defaultMatchId(spec.id, self.seed, self.seats),
			winner = if m.winner ~= nil then teamName(m.winner) else nil,
			length = math.max(m.t, spec.tick or 1.0),
			sides = sides,
			tags = { pair = self.pair or string.format("%s-s%d", spec.id, self.seed) },
		}
	end
	return out
end

-- Plays one match to the end and returns its record (see Runner.record).
function Sim.play(spec: any, seed: number, seats: any, opts: any?)
	local r = Runner.new(spec, seed, seats, opts)
	while not r:step() do
	end
	return r:record()
end
JacGameBrain.play = Sim.play

-- Writers: JSON text you can keep in a StringValue, print in a Studio playtest, or send to your own storage. -------

local function withNull(v: any): any
	if v == nil then
		return NULL
	end
	return v
end

local function trainingView(tr: any): any
	local out = shallow(tr)
	out.winner = withNull(tr.winner)
	return out
end

-- The training record of a match (record.training) as one trainer-format JSON line: the Games screen of Just
-- Another Classifier reads a file of these lines (one per match: every team with its rows, an actor per row when a
-- team has several agents, a unique match id and a pair tag).
function JacGameBrain.trainingJson(record: any): string
	local tr = record.training or record
	if type(tr) ~= "table" or tr.sides == nil then
		error("JacGameBrain: trainingJson needs a record played with logEvery > 0", 2)
	end
	return jsonEncode(trainingView(tr))
end

-- A whole match record as jac-game-replay/1 JSON (nulls written where the format keeps them).
function JacGameBrain.replayJson(record: any): string
	local out = shallow(record)
	local res = shallow(record.result)
	res.winner = withNull(res.winner)
	out.result = res
	if record.decisions ~= nil then
		local ds = newArray()
		for n, d in record.decisions do
			local c = shallow(d)
			c.check = withNull(d.check)
			if d.receipt ~= nil and d.receipt.kind == "no_option" then
				local r = shallow(d.receipt)
				for _, k in { "option", "score", "fallback", "retained", "best_raw" } do
					r[k] = withNull(r[k])
				end
				c.receipt = r
			end
			ds[n] = c
		end
		out.decisions = ds
	end
	if record.training ~= nil then
		out.training = trainingView(record.training)
	end
	return jsonEncode(out)
end

return JacGameBrain
