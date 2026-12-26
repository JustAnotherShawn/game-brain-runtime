-- The developer's own tick loop (JacGameBrainTickLoop.luau) from a command line with Lune:
--   lune run roblox/tests/tick_loop [tests/fixtures]
local fs = require("@lune/fs")
local process = require("@lune/process")
local JacGameBrain = require("../JacGameBrain")
local TickLoop = require("./JacGameBrainTickLoop")

local dir = process.args[1] or "tests/fixtures"
local ctx = TickLoop.run(JacGameBrain, JacGameBrain.jsonDecode(fs.readFile(dir .. "/sims.json")))
for _, f in ctx.failures do
	print("FAIL tickloop: " .. f)
end
print(string.format("TICKLOOP sims: %d checked, %d failed", ctx.checked, ctx.failed))
process.exit(if ctx.failed > 0 then 1 else 0)
