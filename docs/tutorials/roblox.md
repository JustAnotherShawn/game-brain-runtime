# Tutorial: a bot that explains its decisions, in Roblox

You will build a tiny two-car race in Luau and give one car a Game Brain from Just Another Classifier. Every second
the brain chooses the car's option (push, cruise, defend, overtake or pit) on the server and shows its receipt on a
sign in the world. Then you will switch personality and difficulty, write a match log for training, and swap in a
model you trained yourself.

Read [the tutorials overview](README.md) first if the words option, feature, model, receipt, personality or
difficulty are new to you. It takes about two minutes.

## What you will build

Everything lives on the server:

| Where | What |
| --- | --- |
| ServerStorage.JacGameBrain | The runtime (ModuleScript) |
| ServerStorage.JacGameBrainData.RacingModel | The racing starter's free sample model (ModuleScript that returns JSON text) |
| ServerStorage.TwoCarRace | The game: plain Luau, no parts (ModuleScript) |
| ServerStorage.TutorialBot | The bot: a brain and a match log per race (ModuleScript) |
| ServerScriptService.TutorialBotServer | Builds a small track and a sign, and races one tick per second (Script) |

The finished files are in `roblox/examples/TutorialBot/` in the
[game-brain-runtime repository](https://github.com/JustAnotherShawn/game-brain-runtime). Compare with them whenever
something does not match. `python roblox/tools/build_tutorial_place.py` builds the finished place as a local file
(`TutorialBot.rbxlx`) if you would rather start from the end.

## Before you start

- Roblox Studio.
- A copy of the repository: download it as a ZIP from GitHub and unzip it, or clone it. You need
  `roblox/JacGameBrain.luau`, the files in `roblox/examples/TutorialBot/` and `starters/models/racing.json`.
- No HttpService, DataStore, plugin or online service is used. Nothing is published. Just Another Classifier is
  needed only for step 8.

## 1. Make a blank place and add the runtime

1. In Roblox Studio choose **New**, then the **Baseplate** template.
2. Open **View > Explorer**, **View > Properties** and **View > Output**.
3. In the Explorer, right-click **ServerStorage**, choose **Insert Object > ModuleScript** and rename it
   `JacGameBrain`. Open it and replace its contents with the contents of `roblox/JacGameBrain.luau`.

The runtime belongs in ServerStorage, which is never sent to players. Decisions are made on the server only; a client
that requires the module during a running game gets the error `JacGameBrain runs on the server only`.

## 2. Add the sample model

1. Right-click **ServerStorage**, **Insert Object > Folder**, and name it `JacGameBrainData`.
2. Inside it, insert a **ModuleScript** named `RacingModel`.
3. Open it and replace its contents with `return [==[`, then the whole contents of `starters/models/racing.json`,
   then `]==]`:

   ```lua
   return [==[
   {
    "format": "jac-game-brain/2",
    "model": {
     ...the rest of racing.json...
   }
   ]==]
   ```

A ModuleScript holds long JSON text more comfortably than a StringValue, and `JacGameBrain.jsonDecode` reads it with
no online service. The file is a `jac-game-brain/2` envelope (the model plus how it was made); the bot takes the
model inside.

## 3. Write the race

Insert a ModuleScript in **ServerStorage** named `TwoCarRace` and replace its contents with
`roblox/examples/TutorialBot/TwoCarRace.luau`. It is ordinary game code. The parts that matter for the brain are
these.

**The features** are what one car can see, by the names the model uses:

```lua
function TwoCarRace:features(me, other)
	return {
		gap = me.progress - other.progress,
		speed = me.speed,
		tyre = me.tyre,
		wet = self:wet(),
		time = self.t / TwoCarRace.LENGTH,
		leading = if me.progress >= other.progress then 1.0 else 0.0,
	}
end
```

**The allowed options** are the ones that make sense right now: defend only while leading, overtake only while
behind, and pit only on worn tires.

```lua
function TwoCarRace:allowed(me, other): { string }
	local out = { "cruise", "push" }
	table.insert(out, if me.progress >= other.progress then "defend" else "overtake")
	if me.tyre < 0.6 then
		table.insert(out, "pit")
	end
	return out
end
```

**The tags** are your own reading of each option, from -1 to 1. Personalities lean on them, so an aggressive bot
favors `push` and `overtake` and a careful one favors `cruise`. They are kept in code, so they work with any model,
including one that carries no tags of its own:

```lua
TwoCarRace.TAGS = {
	push = { aggression = 0.8, risk = 0.9 },
	cruise = { aggression = -0.3, risk = -0.7 },
	defend = { aggression = -0.4, risk = -0.3 },
	overtake = { aggression = 1.0, risk = 0.6 },
	pit = { aggression = -0.8, risk = -0.5 },
}
```

`race:step(botOption, rivalOption)` carries out both cars' options and moves them on one tick, and
`race:rivalChoice()` drives the other car with simple rules. Your own game would have its own versions of all of
these.

## 4. Add the brain and show its receipts

Insert a ModuleScript in **ServerStorage** named `TutorialBot` and replace its contents with
`roblox/examples/TutorialBot/TutorialBot.luau`. The brain is made once per race:

```lua
self.brain = JacGameBrain.Brain.new(settings.model, settings.difficulty, {
	seed = settings.seed,
	profile = JacGameBrain.Personality.preset(settings.personality),
	tags = TwoCarRace.TAGS,
	fallback = "cruise",
})
```

- `settings.model` comes from `TutorialBot.loadModel()`, which reads `JacGameBrainData.RacingModel`.
- The difficulty is `"easy"`, `"normal"` or `"hard"`, and the personality one of the six preset names.
- `seed` makes the race repeatable. The same seed gives the same decisions.
- `fallback` is your safe option for a moment when nothing is allowed.

Each tick asks the brain, then plays its choice:

```lua
function self.tick()
	local race = self.race
	local receipt = self.brain:think(race:features(race.bot, race.rival), race.t, race:allowed(race.bot, race.rival))
	if receipt then
		local line = string.format("RECEIPT t=%d %s", race.t, receipt.text)
		print(line)
		table.insert(self.lines, line)
	end
	local botOption = self.brain.current
	local rivalOption = race:rivalChoice()
	-- ... log rows every two seconds (step 7) ...
	race:step(botOption, rivalOption)
	-- ... at the finish, a RESULT line and the match log line ...
end
```

`think` returns a receipt only when the bot opens or changes plan, and nil otherwise. You can call it every
Heartbeat; it looks again only when its clock allows. `brain.current` is always the plan in play, and
`brain.lastCheck.why` says why the brain kept it (for example `current_is_best`, `margin_not_met` or
`commitment_lock`).

Now the screen: right-click **ServerScriptService**, **Insert Object > Script**, name it `TutorialBotServer` and
replace its contents with `roblox/examples/TutorialBot/TutorialBotServer.server.luau`. When the server starts, it
builds a track with two cars in front of the spawn point and a sign behind it, then races one tick per second. The
sign shows the tick, the bot's plan, its last check and the last eight receipts. The track turns blue while it
rains. Players see only the parts and the sign text; the brain never leaves the server.

## 5. Run it

Press **Play**. The red car is the bot and the blue car the rival. The race takes 27 seconds. The Output window and
the sign show exactly:

```text
RECEIPT t=0 opens with Push (rates its chances at 38%)
RECEIPT t=18 changes to Overtake (rates it 35% against 30% for Push)
RECEIPT t=21 changes to Push (rates it 42% against 30% for Overtake)
RESULT seed=1 winner=rival length=27 bot=1.017 rival=1.022
```

Read the receipts: the aggressor opens with Push, holds it through the rain (its last check reads
`current_is_best`), changes to Overtake when it falls behind late in the race, and goes back to Push. It loses by a
whisker. A few seconds later the next race starts with the next seed.

## 6. Switch personality and difficulty

Stop the game, change the settings at the top of the `TutorialBotServer` Script and press Play again. The model does
not change; only how the bot uses it.

```lua
local PERSONALITY = "aggressor" -- aggressor, strategist, survivor, gambler, rival or general
local DIFFICULTY = "normal" -- easy, normal or hard
local SEED = 1
local TICK_SECONDS = 1
```

Personality `survivor`, difficulty `normal`: it plays safe and cruises the whole race.

```text
RECEIPT t=0 opens with Cruise (rates its chances at 43%)
RESULT seed=1 winner=rival length=29 bot=0.989 rival=1.009
```

Personality `rival`, difficulty `hard`: it looks again more often, defends its lead through the rain and wins.

```text
RECEIPT t=0 opens with Overtake (rates its chances at 56%)
RECEIPT t=4 changes to Push: Overtake is not available now (rates Push at 55%)
RECEIPT t=12 changes to Defend (rates it 59% against 49% for Push)
RECEIPT t=19 changes to Cruise (rates it 58% against 56% for Defend)
RECEIPT t=22 changes to Push (rates it 58% against 47% for Cruise)
RESULT seed=1 winner=bot length=26 bot=1.032 rival=0.943
```

The receipt at t=4 is a forced change: the bot passed the rival, so Overtake left the allowed list and the brain
changed at once. Try `easy` too: an easy bot keeps its opening plan for the whole race.

## 7. Write a match log for training

The bot already writes one. Each race gets a `MatchLog`; every two seconds the tick adds a row for each car (its
option and features), and the finished race becomes one JSON line:

```lua
self.log = JacGameBrain.MatchLog.new("tutorial-race-s" .. settings.seed, { "bot", "rival" })
self.log:setTags("bot", { personality = settings.personality, difficulty = settings.difficulty })
self.log.labels = TwoCarRace.LABELS -- readable names for the trained model
-- every two seconds:
self.log:row("bot", race.t, botOption, race:features(race.bot, race.rival))
self.log:row("rival", race.t, rivalOption, race:features(race.rival, race.bot))
-- at the finish (winner "bot", "rival", or nil for a draw):
self.logLine = self.log:finish(race:winner(), race.t)
```

A Roblox server cannot write files, so the Script keeps each race's line in
`ServerStorage.JacGameBrainOutput.TutorialLog`, a StringValue (switch the Explorer to the **Server** view during Play
to see it). In your own game, send the lines to your own storage.

One race is not enough to train on. Play 300 races at once, with a different personality each race (varied play
makes better training data):

1. Stop the game, so Studio is in Edit mode. Open **View > Command Bar**.
2. Run:

   ```lua
   require(game.ServerStorage.TutorialBot).playMany({ races = 300, vary = true })
   ```

   It takes a few seconds, prints every receipt and a `RESULT` line per race, and ends with
   `TUTORIAL LOG 300 races in 7 part(s): ServerStorage.JacGameBrainOutput.PracticeLog`.
3. Studio keeps a script's text under 200,000 characters, so the log is split into ModuleScripts `Part001` to
   `Part007` in that folder. Each part holds whole matches, so each one is a complete log file. Open `Part001`,
   select all (Ctrl+A), copy, and paste it into a new text file saved as `practice-1.jsonl`; do the same for the
   other parts. Do not require these ModuleScripts: they hold JSON, not code.

Run `playMany` in Edit mode only. During Play, a running game may not write a script's text, so the log is returned
but not stored.

Optional: if Just Another Classifier is installed, check the files from their folder:

```powershell
jac games validate --games-dir . --logs practice-1.jsonl --logs practice-2.jsonl --logs practice-3.jsonl --logs practice-4.jsonl --logs practice-5.jsonl --logs practice-6.jsonl --logs practice-7.jsonl --json
```

It reports `"valid":true` with 300 matches and 8,316 rows. The `personality` tag on the bot's side lets the Balance
report in the Games screen compare how each personality did.

## 8. Use your own trained model

1. Open Just Another Classifier and go to **Games**. Under **1. Match logs**, add all seven `practice-*.jsonl`
   files.
2. Under **3. Train**, open the advanced settings and set **Fewest decisions per option** to 40 (with only 300
   practice races, `pit` has few rows), then select **Train model**. Read how it did.
3. Under **4. Use it in your game**, select **Model for Roblox (.luau)**. Downloading a trained model needs an active
   trial or subscription.
4. In Studio, insert a ModuleScript in **ServerStorage** named `GameBrainModel` and replace its contents with the
   downloaded `GameBrainModel.luau`. Press Play.

That is the only change: `TutorialBot.loadModel()` uses `ServerStorage.GameBrainModel` whenever it exists (delete
it to go back to the sample). The downloaded module returns the model as a Luau table and carries no option tags,
which is why this tutorial keeps the tags in code. Your receipts now come from your model, so they differ from the
ones above. As long as your log used the same option ids and feature names, no other code changes.

## 9. Check it without pressing Play

The command bar plays races in Edit mode, which is a quick way to check a change:

```lua
require(game.ServerStorage.TutorialBot).playMany({ races = 1 })
require(game.ServerStorage.TutorialBot).playMany({ races = 1, personality = "rival", difficulty = "hard" })
require(game.ServerStorage.TutorialBot).playMany({ races = 1, seed = 5, personality = "survivor" })
```

Each prints the `RECEIPT` and `RESULT` lines (the first two match steps 5 and 6) and replaces `PracticeLog` with that
race's log. If you edit `TwoCarRace` or `TutorialBot` and the command bar still runs the old code, reopen the
place: the command bar can keep a module it has already required.

## Where next

- Feed the brain from your own game: build the features from your game state on the server, pass the allowed
  options, and carry out `brain.current`. Use one brain per decision a bot makes.
- Per-player memory for the Rival, teams with a General, the seven starter games, replays and saves are in
  `roblox/README.md`. `roblox/examples/RacingBotsSample.luau` races bots on the starter racing game for each player
  who joins.
- Let the arena in Just Another Classifier play your game: see
  [your-own-game-in-tournaments.md](your-own-game-in-tournaments.md). A Roblox server cannot run as a tournament
  program, so the usual route is to describe your game as a starter or keep a copy of its rules in Godot, Unity or
  Unreal Engine.

## Troubleshooting

| What you see | Fix |
| --- | --- |
| `Infinite yield possible on 'ServerStorage:WaitForChild("TutorialBot")'` | A ModuleScript is misnamed or in the wrong place. Check the names in "What you will build". |
| `JacGameBrain: bad JSON at character N` | The `RacingModel` text is incomplete. Paste the whole `racing.json` between `[==[` and `]==]`. |
| `JacGameBrain: unusable model: ...` | The module does not hold a model. Use `racing.json` or the app's **Model for Roblox (.luau)**. |
| `JacGameBrain: unknown personality ...` | The personality name is misspelled. Use aggressor, strategist, survivor, gambler, rival or general. |
| `JacGameBrain runs on the server only` | The runtime was required from a LocalScript. Keep every brain call in server code. |
| `TUTORIAL LOG ... (not stored: ...)` | `playMany` ran during Play. Stop the game and run it again from the command bar. |
| Receipts differ from step 5 | Compare your `TwoCarRace` with the example: the order of the features, the rain ticks (12 to 19) and the rival's start (0.02) all matter. |
