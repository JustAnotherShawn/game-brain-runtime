# Tutorial: a bot that explains its decisions, in Godot 4

You will build a tiny two-car race in plain GDScript and give one car a Game Brain from Just Another Classifier.
Every second the brain chooses the car's option (push, cruise, defend, overtake or pit) and shows its receipt on
screen. Then you will switch personality and difficulty, write a match log for training, and swap in a model you
trained yourself.

Read [the tutorials overview](README.md) first if the words option, feature, model, receipt, personality or
difficulty are new to you. It takes about two minutes.

## What you will build

- `res://tutorial_bot/two_car_race.gd`: the game. Plain GDScript, no nodes.
- `res://tutorial_bot/tutorial_bot.gd`: a script on a Node2D that plays the race in real time and draws the track,
  the cars, the bot's plan, why it last held its plan, and every receipt.
- `res://tutorial_bot/tutorial_bot.tscn`: the scene, one Node2D with that script.

The finished files are in `godot/examples/tutorial_bot/` in the
[game-brain-runtime repository](https://github.com/JustAnotherShawn/game-brain-runtime). Compare with them whenever
something does not match.

## Before you start

- Godot 4 (tested with 4.7.2, standard build). Keep the **console** executable at hand for step 9
  (`Godot_v4.7.2-stable_win64_console.exe` on Windows).
- A copy of the repository: download it as a ZIP from GitHub and unzip it, or clone it. You need the folders
  `godot/addons/jac_game_brain` and `godot/examples/tutorial_bot`.
- No account, app or internet connection is needed until step 8.

## 1. Make a blank project and add the runtime

1. In the Project Manager, create a new project, for example `BrainTutorial`. Any renderer works.
2. Close the editor. Copy the folder `godot/addons/jac_game_brain` from the repository into your project, so that
   you have `res://addons/jac_game_brain/jac_brain.gd`.
3. Open the project again. Godot imports the add-on and registers its classes (`JacBrain`, `JacPersonality`,
   `JacMatchLog` and the rest). Optional: enable "Game Brain for Just Another Classifier" in **Project > Project
   Settings > Plugins**; the classes work either way.

## 2. The sample model

The add-on already holds the seven starters' sample models, so there is nothing to copy. The race uses
`res://addons/jac_game_brain/starters/models/racing.json`, trained on 2,000 racing matches. It is a
`jac-game-brain/2` envelope (the model plus how it was made); `JacBrain.load_model` reads it and returns the model
inside.

## 3. Write the race

Create the folder `res://tutorial_bot/`, then a new script `res://tutorial_bot/two_car_race.gd` (**FileSystem >
right-click > Create New > Script...**, inherits `RefCounted`). Copy in the complete file from
`godot/examples/tutorial_bot/`. It is ordinary game code. The parts that matter for the brain are these.

**The features** are what one car can see, by the names the model uses:

```gdscript
func features(me: Dictionary, other: Dictionary) -> Dictionary:
	return {
		"gap": me["progress"] - other["progress"],
		"speed": me["speed"],
		"tyre": me["tyre"],
		"wet": wet(),
		"time": float(t) / LENGTH,
		"leading": 1.0 if me["progress"] >= other["progress"] else 0.0,
	}
```

Write `float(t) / LENGTH`, not `t / LENGTH`: both are whole numbers, and GDScript would divide them as whole
numbers.

**The allowed options** are the ones that make sense right now: defend only while leading, overtake only while
behind, and pit only on worn tires.

```gdscript
func allowed(me: Dictionary, other: Dictionary) -> Array:
	var out := ["cruise", "push"]
	out.append("defend" if me["progress"] >= other["progress"] else "overtake")
	if me["tyre"] < 0.6:
		out.append("pit")
	return out
```

**The tags** are your own reading of each option, from -1 to 1. Personalities lean on them, so an aggressive bot
favors `push` and `overtake` and a careful one favors `cruise`. They are kept in code, so they work with any model,
including one that carries no tags of its own:

```gdscript
const TAGS := {
	"push": {"aggression": 0.8, "risk": 0.9},
	"cruise": {"aggression": -0.3, "risk": -0.7},
	"defend": {"aggression": -0.4, "risk": -0.3},
	"overtake": {"aggression": 1.0, "risk": 0.6},
	"pit": {"aggression": -0.8, "risk": -0.5},
}
```

`step(bot_option, rival_option)` carries out both cars' options and moves them on one tick, and `rival_choice()`
drives the other car with simple rules. Your own game would have its own versions of all of these.

## 4. Add the brain and show its receipts

1. **Scene > New Scene**, choose **2D Scene** (a Node2D root), and rename the root `TutorialBot`.
2. Attach a new script to it, `res://tutorial_bot/tutorial_bot.gd`, and copy in the complete file from
   `godot/examples/tutorial_bot/`.
3. Save the scene as `res://tutorial_bot/tutorial_bot.tscn`.

The script has these settings in the Inspector: **Model Path** (the sample model), **Personality** (`aggressor`),
**Difficulty** (`normal`), **Race Seed** (1), **Tick Seconds** (1) and **Log Path**. The brain part is short.

The brain is made once per race:

```gdscript
brain = JacBrain.create(model, {"difficulty": difficulty, "seed": seed,
	"profile": JacPersonality.preset(profile), "tags": TwoCarRace.TAGS, "fallback": "cruise"})
if not brain.problems.is_empty():
	printerr("TUTORIAL FAILED: ", "; ".join(PackedStringArray(brain.problems)))
```

- `model` comes from `JacBrain.load_model(model_path)`.
- `difficulty` is `"easy"`, `"normal"` or `"hard"`, and the profile is one of the six presets.
- `seed` makes the race repeatable. The same seed gives the same decisions.
- `fallback` is your safe option for a moment when nothing is allowed.
- `brain.problems` is empty when the brain is ready; otherwise it lists every problem by name.

Each tick asks the brain, then plays its choice:

```gdscript
func play_tick() -> void:
	var receipt = brain.think(race.features(race.bot, race.rival), float(race.t), race.allowed(race.bot, race.rival))
	if receipt:
		var line := "RECEIPT t=%d %s" % [race.t, receipt["text"]]
		print(line)
		lines.append(line)
	var bot_option: String = brain.current
	var rival_option: String = race.rival_choice()
	# ... log rows every two seconds (step 7) ...
	race.step(bot_option, rival_option)
	if race.over:
		finish_race()
```

`think` returns a receipt only when the bot opens or changes plan, and null otherwise. You can call it every frame;
it looks again only when its clock allows. `brain.current` is always the plan in play, and `brain.last_check["why"]`
says why the brain kept it (for example `current_is_best`, `margin_not_met` or `commitment_lock`). `_process` runs
one tick every **Tick Seconds** and puts the plan, the last check and the last eight receipts in a Label; `_draw`
draws the track (blue while it rains) and the two cars.

## 5. Run it

Press **Run Current Scene** (F6). The two cars move along the track, the bot's plan and its last check update every
second, and the receipts appear as the bot decides. The race takes 27 seconds. The Output panel and the screen show
exactly:

```text
RECEIPT t=0 opens with Push (rates its chances at 38%)
RECEIPT t=18 changes to Overtake (rates it 35% against 30% for Push)
RECEIPT t=21 changes to Push (rates it 42% against 30% for Overtake)
RESULT seed=1 winner=rival length=27 bot=1.017 rival=1.022
```

Read the receipts: the aggressor opens with Push, holds it through the rain (its last check reads
`current_is_best`), changes to Overtake when it falls behind late in the race, and goes back to Push. It loses by a
whisker. Press Enter to race again with the next seed.

## 6. Switch personality and difficulty

Select the TutorialBot node, change **Personality** and **Difficulty** in the Inspector and run the scene again. The
model does not change; only how the bot uses it.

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

The scene already writes one. Each race gets a `JacMatchLog`; every two seconds the tick adds a row for each car
(its option and features), and the finished race is appended to the file, one JSON line per race:

```gdscript
log = JacMatchLog.new("tutorial-race-s%d" % seed, ["bot", "rival"])
log.set_tags("bot", {"personality": profile, "difficulty": difficulty})
log.labels = TwoCarRace.LABELS            # readable names for the trained model
# every two seconds, in play_tick:
if race.t % 2 == 0:
	log.row("bot", race.t, bot_option, race.features(race.bot, race.rival))
	log.row("rival", race.t, rival_option, race.features(race.rival, race.bot))
# at the finish (winner "bot", "rival", or null for a draw):
log.append_to(log_path, w if w != "" else null, float(race.t))
```

The default file is `user://tutorial_races.jsonl`. **Project > Open User Data Folder** shows where that is (on
Windows, under `%APPDATA%\Godot\app_userdata\<project name>\`).

One race is not enough to train on. Play 300 races without a window, with a different personality each race
(varied play makes better training data). In PowerShell, with your path to the Godot console executable and your
project folder:

```powershell
godot --headless --no-header --path C:\BrainTutorial res://tutorial_bot/tutorial_bot.tscn -- --races 300 --vary --log C:/GameLogs/practice.jsonl
```

It takes a few seconds, prints every receipt and a `RESULT` line per race, and writes `C:\GameLogs\practice.jsonl`
(the folder is made if it is missing). An ordinary folder like this is easier to find and to add in the app than the
user data folder. The first time, run `godot --headless --path C:\BrainTutorial --import` once, or open the project
in the editor, so the add-on's classes are registered.

Optional: if Just Another Classifier is installed, check the file:

```powershell
cd C:\GameLogs
jac games validate --games-dir . --logs practice.jsonl --json
```

It reports `"valid":true` with 300 matches and 8,316 rows. The `personality` tag on the bot's side lets the Balance
report in the Games screen compare how each personality did.

## 8. Use your own trained model

1. Open Just Another Classifier and go to **Games**. Under **1. Match logs**, add `practice.jsonl`.
2. Under **3. Train**, open the advanced settings and set **Fewest decisions per option** to 40 (with only 300
   practice races, `pit` has few rows), then select **Train model**. Read how it did.
3. Under **4. Use it in your game**, select **Model for Godot (.gd)**. Downloading a trained model needs an active
   trial or subscription.
4. Put the downloaded `game_brain_model.gd` in your project, for example `res://ai/game_brain_model.gd`, and set
   **Model Path** to it. Run the scene.

That is the only change. The script's `load_model` reads a `.gd` model (`load(path).MODEL`) as well as a `.json`
model, so **Model (.json)** works too. A model downloaded from the Start screen carries no option tags, which is
why this tutorial keeps the tags in code. Your receipts now come from your model, so they differ from the ones
above. As long as your log used the same option ids and feature names, no other code changes.

## 9. Run it without a window

The same scene checks any setting from the command line, which is handy on a build machine or in a test script:

```powershell
godot --headless --no-header --path C:\BrainTutorial res://tutorial_bot/tutorial_bot.tscn -- --races 1
godot --headless --no-header --path C:\BrainTutorial res://tutorial_bot/tutorial_bot.tscn -- --races 1 --personality rival --difficulty hard
godot --headless --no-header --path C:\BrainTutorial res://tutorial_bot/tutorial_bot.tscn -- --races 1 --model res://ai/game_brain_model.gd
```

Each prints the same `RECEIPT` and `RESULT` lines as steps 5 and 6 and quits with exit code 0 (1 after a
`TUTORIAL FAILED` line that names the problem). Everything after `--` belongs to the scene: `--races`,
`--personality`, `--difficulty`, `--seed` (the first seed), `--vary`, `--model`, `--log`, and `--tick` (seconds per
tick on screen).

## Where next

- Feed the brain from your own game: build the features from your game state, pass the allowed options, and carry
  out `brain.current`. Use one brain per decision a bot makes.
- Teams with a General, the seven starter games, replays, saves and overnight self-play with `jac_autoplay.gd` are in
  `godot/README.md`. `godot/examples/starter_race/race.tscn` is a playable starter race you can take over with the
  keyboard.
- Let the arena in Just Another Classifier play your game: see
  [your-own-game-in-tournaments.md](your-own-game-in-tournaments.md), which turns this race into a tournament game.

## Troubleshooting

| What you see | Fix |
| --- | --- |
| `Identifier "JacBrain" not declared in the current scope` | The project was not imported after copying the add-on. Open it in the editor once, or run `godot --headless --path <project> --import`. |
| `JacBrain: could not read model ...`, then `TUTORIAL FAILED: format is not jac-game-brain/1` | **Model Path** does not point at a model file. Use the sample path from step 2 or the app's download. |
| `JacPersonality: unknown personality ...`, then `TUTORIAL FAILED: profile: ...` | The personality name is misspelled. Use aggressor, strategist, survivor, gambler, rival or general. |
| `JacBrain: feature x is not a finite number` | One of your features divided by zero. Guard the division. |
| Receipts differ from step 5 | Compare your `two_car_race.gd` with the example: `float(t) / LENGTH`, the rain ticks (12 to 19) and the rival's start (0.02) all matter. |
| The headless run prints the engine banner first | Add `--no-header`. The receipts follow it either way. |
| `--races` is ignored | Put the scene's arguments after `--`; Godot reads everything before it. |
