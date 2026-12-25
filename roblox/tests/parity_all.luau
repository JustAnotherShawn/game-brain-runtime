-- Runs the same five-fixture parity check outside Studio with Lune (for a command-line runner):
--   lune run roblox/tests/parity_all [tests/fixtures]
-- Studio runs it through the test place instead (see roblox/README.md); both use JacGameBrainParity.luau.
local fs = require("@lune/fs")
local process = require("@lune/process")
local JacGameBrain = require("../JacGameBrain")
local Parity = require("./JacGameBrainParity")

local dir = process.args[1] or "tests/fixtures"
local _, failed = Parity.runAll(JacGameBrain, function(name: string): string
	return fs.readFile(dir .. "/" .. name .. ".json")
end)
process.exit(if failed > 0 then 1 else 0)
