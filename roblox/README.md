# Game Brain 2.0 for Roblox

The Roblox runtime of Game Brain, the game AI layer from Just Another Classifier. It is one ModuleScript, `JacGameBrain.luau`, written in Luau. Your game keeps doing the work (moving, building, racing). The brain only chooses which **option** to play, such as a plan, a stance or a racing line, and writes a receipt for every choice:

> changes to Push (rates it 62% against 54% for Cruise)

Version 2.0 adds personalities, the General (a commander over specialist bots), the portable starter games, a match runner with training logs and replays, and per-player memory. It makes exactly the same decisions as the other runtimes: all five reference fixtures replay with 0 failures in Roblox Studio.

## What is in this folder

| Path | What it is |
| --- | --- |
| `JacGameBrain.luau` | The runtime (one ModuleScript): Brain, Personality, Memory, Roster and Team, Starter, Runner, MatchLog, JSON reading and writing |
| `examples/RacingBotsSample.luau` | Sample ModuleScript: bots race the Racing starter on the server, with per-player memory, a training log and a replay |
| `examples/RacingBotsServer.server.luau` | The sample's server Script |
| `tests/JacGameBrainParity.luau` | Parity tests: replays the five fixtures and prints one `PARITY` line each |
| `tests/parity_all.luau` | The same tests from a command line with Lune (`lune run roblox/tests/parity_all`) |
| `tests/JacGameBrainTickLoop.luau`, `tests/tick_loop.luau` | A game's own tick loop on the public starter-match API (`Match.observeAgent`), replaying every reference match; in Studio through RunParity, from a command line with `lune run roblox/tests/tick_loop` |
| `tests/parity.luau`, `tests/match_log.luau` | The 1.x Lune tests, unchanged (their checks also run inside the Studio parity run) |
| `tools/build_test_place.py` | Builds the complete test place (runtime, tests, fixtures, sample) as an `.rbxlx` file |

## Decisions are server-owned

The brain runs on the server only. Clients never run it, never receive models or memories, and never decide for a bot. They see only what your server chooses to replicate, such as an option id or a receipt's text in a StringValue or attribute. Keep the module in **ServerStorage**, which is never sent to clients. If the module is required on a client during a running game, it stops with the error `JacGameBrain runs on the server only`.

## Setup

1. In Roblox Studio, select **ServerStorage** in the Explorer and insert a **ModuleScript**. Rename it `JacGameBrain`.
2. Open it and replace its contents with the contents of `JacGameBrain.luau`.
3. Put your game's data next to it, for example a Folder `ServerStorage.JacGameBrainData` holding StringValues of JSON text (see the next section).
4. Use it from a **Script** in **ServerScriptService** (not a LocalScript):

```lua
local ServerStorage = game:GetService("ServerStorage")
local JacGameBrain = require(ServerStorage.JacGameBrain)
```

Nothing else is needed: no plugins, no HttpService, no DataStores and no online service. Gameplay never needs the Just Another Classifier app.

## Choosing a model and a personality

A **model** (format `jac-game-brain/1`) comes from the Games screen of Just Another Classifier, which trains it on your own matches. A **profile** (format `jac-game-profile/1`) is a personality. Both are JSON. Keep them in either form:

- **A StringValue** holding the JSON text, read with `JacGameBrain.jsonDecode(value.Value)`. Paste the text into the StringValue's Value property, or set it from the command bar. Keep each StringValue under 200,000 characters.
- **A ModuleScript** that returns the JSON text in a long string (`return [==[ ...json... ]==]`), read with `JacGameBrain.jsonDecode(require(module))`. Use this for large files; split very large ones into parts and join them with `table.concat`.

`jsonDecode` is part of the runtime and needs no online service.

```lua
local data = ServerStorage.JacGameBrainData
local model = JacGameBrain.jsonDecode(data.Model.Value)
local profile = JacGameBrain.jsonDecode(data.Profile.Value)   -- or a preset, below
```

**Difficulty** (`"easy"`, `"normal"`, `"hard"`) sets how often a brain re-reads the game and how sharply it picks. Preset timings follow the model's `pace`, so a 36-second race re-reads far sooner than a 20-minute battle.

**Personality** changes how the brain uses the model, never the model's estimates. The six presets:

| Preset | Plays like |
| --- | --- |
| `aggressor` | Commits early to attacking plans and presses its advantage |
| `strategist` | Holds a plan and changes only for a clear gain |
| `survivor` | Plays safe and avoids risky plans |
| `gambler` | Takes long shots, varies openings, switches on a hunch |
| `rival` | Learns a player's habits (memory) and opens with counters |
| `general` | Balanced commander that sets directives for specialist roles |

```lua
local profile = JacGameBrain.Personality.preset("rival")
profile.prefer = { defend = 0.5 }        -- optional: lean toward an option (0 to 1)
profile.timing = { commit = 20 }         -- optional: seconds, applied after the multipliers
profile.memory_mode = "auto"             -- "auto", "on" or "off"
local problems = JacGameBrain.Personality.check(profile)   -- a list of sentences; empty means fine
```

Leans need **tags**: your reading of each option, `{ [option] = { aggression = -1..1, risk = -1..1 } }`. Pass them as `tags`, or keep them in the model as `model.tags`.

The order of precedence is fixed: the difficulty preset (pace-scaled), then the personality's multipliers, then explicit `timing` overrides and `memory_mode`, then bounds.

## Usage examples

### One bot

```lua
local brain = JacGameBrain.Brain.new(model, "hard", {
	seed = matchId,                -- a whole number: the same seed and inputs give the same choices
	profile = JacGameBrain.Personality.preset("aggressor"),
	tags = tags,
	fallback = "cruise",           -- the game's safe option when nothing is allowed
})
local rec = brain:open(features, 0, allowed)       -- features: { gap = 0.1, speed = 0.5, ... }
local plan = rec.option
-- every AI tick (every Heartbeat is fine; it re-reads only when due):
local change = brain:think(features, matchTime, allowed, canSwitch)
if change then
	plan = change.option            -- change.text says why; change.raw, .utility, .adjust, .alternatives show the math
end
-- brain.lastCheck says why it held: { why = "waiting" | "commitment_lock" | "margin_not_met" | ... }
```

With nothing allowed, a personality brain returns a `no_option` receipt: `option` is nil, `fallback` is your safe option and `retained` is the plan it keeps for when options return.

### Per-player memory (the Rival)

```lua
local memories = {}   -- UserId -> Memory, kept on the server
local function memoryFor(player)
	memories[player.UserId] = memories[player.UserId] or JacGameBrain.Memory.new()
	return memories[player.UserId]
end
local counters = { { trait = "pushed", above = 0.4, options = { "defend" }, note = "pushed hard in recent races" } }
local rival = JacGameBrain.Brain.new(model, "hard", { seed = matchId, memory = memoryFor(player), counters = counters,
	profile = JacGameBrain.Personality.preset("rival") })
-- after the match, what the player did (0..1 per trait, your own words):
memoryFor(player):remember({ pushed = 0.7 })
```

A memory needs two matches before counters start.

### Many bots and the General

```lua
local roster = JacGameBrain.jsonDecode(data.Roster.Value)        -- format jac-game-roster/1
local team = JacGameBrain.Team.new(roster, modelsBySlot, profilesBySlot)
local out = team:step(now, {
	["red-general"] = { features = generalFeatures },
	["red-squad-1"] = { features = squadFeatures, allowed = { "hold", "retreat" } },
}, { { slot = "red-squad-1", resource = "supply", amount = 5, priority = 4 } })
for _, d in out.decisions do
	print(d.slot, d.current, d.directive and (d.directive.directive or d.directive.expired))
end
-- out.grants and out.refused: resources, counted in millionths, never spent twice
```

### Bots playing a starter game, with a training log and a replay

```lua
local spec = JacGameBrain.jsonDecode(data.RacingSpec.Value)               -- starters/racing.json
local modelFile = JacGameBrain.jsonDecode(data.RacingModel.Value)         -- starters/models/racing.json
local seats = {
	{ { kind = "brain", model = modelFile.model, tags = modelFile.provenance.tags, difficulty = "hard", seed = 1,
		profile = JacGameBrain.Personality.preset("aggressor") } },
	{ { kind = "random", seed = 2 } },        -- or { kind = "fixed", option = "cruise" }, or kind = "explorer"
}
local record = JacGameBrain.play(spec, 1, seats, { record = true, logEvery = 2 })
local line = JacGameBrain.trainingJson(record)     -- one trainer-format line for the Games screen
local replay = JacGameBrain.replayJson(record)     -- jac-game-replay/1
```

Replays this runtime writes open in Just Another Classifier for reading and notes (`replay.import`). To compare or replay that match in the app, play it there with the same game, seed and seats.

To run a match tick by tick (one game tick per server step), use `JacGameBrain.Runner.new(spec, seed, seats, opts)`, call `runner:step()` until it returns true, then `runner:record()`. Seats and sides count from 0 in records and logs, as in every other runtime (`"0:0"` is side 0, agent 0).

### Your own tick loop

When your game decides for some agents itself (a player, your own AI) and asks brains for the rest, drive the starter match directly. `Match.observeAgent(i, k, choices)` gives agent `k` of side `i` exactly the features the match runner and the app give it:

```lua
local m = JacGameBrain.Match.new(spec, seed)
repeat
	local choices = {}                                   -- "<side>:<agent>" -> option, filled in as agents choose
	for _, i in m:acting() do
		local taken = {}                                 -- exclusive options a teammate already took this tick
		for k = 0, m.agentsPerSide - 1 do
			local allowed = m:allowed(i, k, taken)
			local features = m:observeAgent(i, k, choices)
			local pick = chooseFor(i, k, features, allowed, m.t)   -- your player, your AI or a brain's open/think
			if pick ~= nil then
				choices[string.format("%d:%d", i, k)] = pick
				if spec.options[pick].exclusive then
					table.insert(taken, pick)
				end
			end
		end
	end
until m:step(choices)
local result = m:result()
```

In a team starter (`team_features`, several agents per side, such as Sports) the features include one `mate_<option>` count per option: how many teammates hold that option. A teammate that acts earlier in the tick (a lower agent number) counts with the option it chose this tick, which is why you pass `choices`; a teammate that acts later counts with the option it submitted the last time its side acted; a teammate with no option counts for none. Ask for agents in order, `k = 0, 1, ...`. `m:observe(i)` gives only the side's observations, without the `mate_` counts. `tests/JacGameBrainTickLoop.luau` is a complete loop of this kind: it replays every reference match, including Sports, with the same features, choices and receipts.

The training line holds every team with its rows, an actor per row when a team has several agents, a unique match id and a pair tag. The default match id is `<game>-s<seed>-<hash>`, where the hash covers a portable label of every agent (`JacGameBrain.Sim.label`: difficulty, seed, fallback, the personality's traits, leans and timing, and a signature of the model's weights), so a revised personality or model gets a new id. A team whose agents all play one fixed option reports `"fixed"`; a team of different fixed options reports `"fixed_team"` (sorted); both are marked `"learn": false`. Pass `matchId` or `pair` in the options to set your own. Collect lines into a text file, one per line, and open it in the Games screen.

## Saving and loading

Everything saves as plain data you can turn into JSON text with `JacGameBrain.jsonEncode` and read back with `JacGameBrain.jsonDecode`. Keep that text wherever your game keeps its own saves; the runtime itself never uses an online service.

- **A match in progress:** `brain:state()` and `brain:restore(saved)`.
- **A team:** `team:state()` gives a `jac-game-team-state/1` save: every slot's brain, timers and memory. `team:restore(saved)` refuses a save from a different team (other slots), and if you set `team.binding` (for example `{ model = "v3" }`) it also refuses a save made with other versions. The error names the reason, such as `incompatible save: the save has different slots (missing: none; not in this roster: red-squad-2)`; check first with `team:restoreProblem(saved)`. A save always holds the team's decision budget as a whole number (`0` means no limit), and a save missing a field a restore needs (the time, a slot's timers, a brain's dice or story) is refused whole, leaving the team as it was.
- **Memory:** `memory:toTable()` and `JacGameBrain.Memory.new(saved)`.
- **Logs and replays:** `trainingJson` and `replayJson` return text. A server cannot write files, so keep the text in a StringValue (the sample does), print it during a Studio playtest and copy it from the Output window, or send it to your own storage.

## Upgrading from 1.x

- **Move the module to ServerStorage.** 1.x suggested ReplicatedStorage. 2.0 is server-only and refuses to load on a client during a running game.
- **Existing code keeps working.** `Brain.new(model, style, seed, memory, counters)`, `open`, `think`, `state`, `restore`, `Memory`, `MatchLog`, `jsonEncode` and `tagText` behave as before, and 1.x brains open, hold and are forced to change exactly as they did (the 1.x fixture, regenerated with the rule below, replays with 0 failures). One timing rule is new in 2.0 and applies to every brain: a better plan held only by its commitment is looked at again when the commitment ends, where 1.x waited for its next scheduled look, and times are compared with a one-billionth-second tolerance. A 1.x bot can therefore change plan up to one look earlier.
- **New options form.** `Brain.new(model, difficulty, { seed, memory, counters, profile, tags, fallback, trace })`. With a profile, the second argument must be `"easy"`, `"normal"` or `"hard"`.
- **MatchLog** now accepts option ids with `-`, and `row(team, t, option, features, actor)` takes an optional actor for teams of several agents.
- **Models** can now be loaded from JSON text with `jsonDecode` instead of a module that returns a table. A module that returns a table still works.
- The file header changed from `--!strict` to `--!nonstrict`, which affects only Studio's type checker.

## Errors

Every error names the problem. The common ones:

| Message starts with | Meaning |
| --- | --- |
| `JacGameBrain: unusable model:` | The model failed its check (format, features, weights, pace) |
| `JacGameBrain: unusable profile:` | The profile failed `Personality.check` (trait ranges, unknown options, both preferred and avoided) |
| `JacGameBrain: with a profile, style is the difficulty` | A style table was passed together with a profile |
| `JacGameBrain: unknown style` | The difficulty is not easy, normal or hard |
| `JacGameBrain: feature ... is not a finite number` | A feature was NaN or infinite (often a division by zero) |
| `JacGameBrain: no options allowed` | A 1.x brain (no profile) was asked to open with nothing allowed; personality brains return `no_option` instead |
| `JacGameBrain: unusable roster:` | The roster failed `Roster.check` (duplicate slots, missing members, command cycles, budgets) |
| `incompatible save:` | `team:restore` was given a save from another team or other versions |
| `JacGameBrain: bad JSON at character N` | `jsonDecode` could not read the text |
| `JacGameBrain: seat i:k: the model's option ... is not an option of` | A brain's model has an option the starter does not |
| `JacGameBrain runs on the server only` | The module was required from a client |

Check before you build: `JacGameBrain.checkModel(model)`, `JacGameBrain.Personality.check(profile)`, `JacGameBrain.Roster.check(roster)` and `JacGameBrain.Starter.check(spec)` each return a list of sentences (empty means fine).

## Smoke test in a clean place

1. In Roblox Studio choose **File > New** (or the Baseplate template).
2. In the Explorer, right-click **ServerStorage**, choose **Insert Object > ModuleScript**, rename it `JacGameBrain` and paste in the contents of `JacGameBrain.luau`.
3. Open **View > Output** and **View > Command Bar**, then run this in the command bar:

```lua
local J = require(game:GetService("ServerStorage").JacGameBrain)
local model = { format = "jac-game-brain/1", features = { "bias", "x" }, options = { a = { 0.2, 1 }, b = { 0.1, -1 } },
	tags = { a = { aggression = 1 }, b = { aggression = -1 } } }
local brain = J.Brain.new(model, "hard", { seed = 1, profile = J.Personality.preset("aggressor") })
local r = brain:open({ x = 0.5 }, 0)
print("SMOKE", J.VERSION, r.option, r.why, r.text)
```

4. The Output shows exactly: `SMOKE 2.0.0 a best_utility opens with a (rates its chances at 66%)`.

To run the full parity tests and the sample instead:

1. Run `python roblox/tools/build_test_place.py` from the repository root. It writes `JacGameBrainTest.rbxlx` (pass another path as an argument if you like).
2. Open that file in Roblox Studio (double-click it, or **File > Open from File**).
3. In the command bar run `require(game:GetService("ServerStorage").JacGameBrainTests.RunParity)()`.
4. The Output shows `PARITY parity`, `profiles`, `rosters`, `starters` and `sims` lines, each with `0 failed`, then `PARITY DONE: 0 failed`, then `TICKLOOP sims: ... 0 failed` (a game's own tick loop, see "Your own tick loop") and `ALL DONE: 0 failed`.
5. Press **Play**. The RacingBotsServer Script races bots on the server and prints `RACE DONE` lines and `SAMPLE DONE`; look in ServerStorage.JacGameBrainOutput (switch the Explorer to the Server view) for TrainingLog, LastReplay and Memory_<id>.

The test place's layout, which is also the recommended layout for a game:

| Where | What |
| --- | --- |
| ServerStorage.JacGameBrain | The runtime ModuleScript |
| ServerStorage.JacGameBrainData | StringValues of JSON: RacingSpec, RacingModel (your models, profiles and rosters go here) |
| ServerStorage.JacGameBrainExamples.RacingBotsSample | The sample ModuleScript |
| ServerStorage.JacGameBrainTests | JacGameBrainParity and RunParity (tests only) |
| ServerStorage.JacGameBrainFixtures | The five fixtures as ModuleScripts that return JSON text in parts (tests only) |
| ServerScriptService.RacingBotsServer | The sample's server Script |
| ReplicatedStorage.JacGameBrainStatus | A StringValue the server writes with the latest decision text (made at run time; clients only read it) |

## Uninstall

Delete what you added: the `JacGameBrain` ModuleScript, the `JacGameBrainData`, `JacGameBrainExamples`, `JacGameBrainTests` and `JacGameBrainFixtures` folders in ServerStorage, the `RacingBotsServer` Script, and, if they were saved into the place, `ServerStorage.JacGameBrainOutput` and `ReplicatedStorage.JacGameBrainStatus`. The runtime stores nothing anywhere else: no DataStores, no settings, no plugins and no online services.
