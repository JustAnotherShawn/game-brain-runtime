-- MatchLog writes lines the trainer reads: lune run roblox/tests/match_log <out.jsonl>
local fs = require("@lune/fs")
local serde = require("@lune/serde")
local process = require("@lune/process")
local JacGameBrain = require("../JacGameBrain")

local fails = 0
local function check(ok: boolean, what: string)
	if not ok then
		fails += 1
		print("FAIL " .. what)
	end
end

local lines = {}
for m = 1, 3 do
	local log = JacGameBrain.MatchLog.new("m" .. m, { "red", "blue" })
	log.labels.rush = 'Café "rush"'
	log:setTags("red", { start = "north", faction = "DIR" })
	log.matchTags.map = "islands"
	log:row("red", 0, "rush", { army_share = 0.5, en_air = 0.25 })
	log:row("red", 30, "air_power", { army_share = 0.6, en_air = 1 / 3 })
	if m == 2 then
		log:setFixed("blue", "turtle")
	end
	local line = log:finish(if m == 3 then nil else "red", 61.5)
	local back = serde.decode("json", line)
	check(back.match == "m" .. m and back.length == 61.5, "round trip " .. m)
	check(back.sides[1].tags.start == "north" and back.tags.map == "islands", "tags " .. m)
	check(back.sides[1].rows[2].x.en_air == 1 / 3, "exact numbers " .. m)
	check(type(back.sides[2].rows) == "table" and #back.sides[2].rows == 0, "empty rows stay a list " .. m)
	check(string.find(line, '"rows":[]', 1, true) ~= nil, "empty rows written as [] " .. m)
	check((m == 3) == (string.find(line, '"winner":null', 1, true) ~= nil), "draw written as null " .. m)
	table.insert(lines, line)
end
check(not pcall(function() JacGameBrain.MatchLog.new("x", { "a" }):row("a", 0, "bad id", {}) end), "bad option refused")
check(not pcall(function() JacGameBrain.MatchLog.new("x", { "a" }):row("a", 0, "ok", { f = 0 / 0 }) end), "NaN refused")
check(not pcall(function() JacGameBrain.MatchLog.new("x", { "a" }):finish("Red", 1) end), "unknown winner refused")
check(not pcall(function() JacGameBrain.MatchLog.new("x", { "a" }):row("a", 0 / 0, "ok", {}) end), "NaN time refused")
check(not pcall(function() JacGameBrain.MatchLog.new("x", { "a" }):setTags("A", { s = "n" }) end), "tags for an unknown team refused")
check(not pcall(function() JacGameBrain.MatchLog.new("x", { "a" }):setTags("a", { s = "" }) end), "empty tag refused")
check(JacGameBrain.tagText(1.0) == "1" and JacGameBrain.tagText(2.5) == nil and JacGameBrain.tagText(1e15) == nil, "numeric tags written like Godot")
check(not pcall(function() local l = JacGameBrain.MatchLog.new("x", { "a" }); l:row("a", 5, "ok", {}); l:row("a", 4, "ok", {}) end), "time order refused")
check(not pcall(function() local l = JacGameBrain.MatchLog.new("x", { "a" }); l:row("a", 50, "ok", {}); l:finish("a", 10) end), "short length refused")
if process.args[1] then
	fs.writeFile(process.args[1], table.concat(lines, "\n") .. "\n")
end
print(string.format("MATCHLOG luau: %d failed", fails))
process.exit(if fails > 0 then 1 else 0)
