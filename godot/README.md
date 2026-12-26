# Game Brain for Godot 4 (Just Another Classifier, runtime 2.0)

A small decision layer for game AI, written in plain GDScript. Your game keeps doing the work (moving, building,
racing, fighting). The brain only chooses which option to play (a plan, a strategy, a racing line) from a model
trained in Just Another Classifier, and keeps a receipt for every choice so players and developers can see why.

The Godot runtime is a faithful port of the reference runtime. It replays every reference fixture exactly (brain,
personalities, rosters, starter games and the match runner), so one model makes the same decisions in Godot, in the
Just Another Classifier app and in the other engine runtimes. Gameplay never needs the app or any online service.

Tested with Godot 4.7.2 (standard build, GDScript). No GDExtension, no network access, no extra add-ons.

## What is in the add-on

Everything lives in `addons/jac_game_brain/`:

| File | Class | What it does |
| --- | --- | --- |
| `jac_brain.gd` | `JacBrain` | One bot's decisions: opening, thinking, forced changes, holds, receipts. Plain mode (jac-game-brain/1) and personality mode. |
| `jac_personality.gd` | `JacPersonality` | Personalities (jac-game-profile/1): six presets, checks, how traits combine with difficulty. |
| `jac_roster.gd` | `JacRoster` | A team of many bots (jac-game-roster/1): the General and its directives, budgets, resources, saves (jac-game-team-state/1). |
| `jac_starter.gd` | `JacStarter` | The starter game interpreter (jac-game-starter/1), plus the seven starters that ship in `starters/`. |
| `jac_sim.gd` | `JacSim` | The match runner: brains, fixed, random and explorer agents playing a starter; replays and training records. |
| `jac_replay.gd` | `JacReplay` | Replays (jac-game-replay/1): save, load, check, and record a match a scene plays live. |
| `jac_match_log.gd` | `JacMatchLog` | Training logs (one JSON line per match) that Just Another Classifier trains from and reports on. |
| `jac_memory.gd` | `JacMemory` | What a player did in recent matches, for bots that counter habits. |
| `jac_explorer.gd` | `JacExplorer` | A random self-play policy for gathering training data in your own game. |
| `jac_rng.gd` | `JacRng` | The shared random number generator (the same numbers in every runtime). |
| `jac_autoplay.gd` | (script) | Overnight headless self-play with your own runner script. |
| `jac_adapter.gd` | (script) | The tournament adapter (jac-game-adapter/1) for the app's arena and match play. |
| `plugin.cfg`, `plugin.gd` | | Makes the folder an editor plugin. |
| `starters/` | | Racing, strategy, rpg, sports, survival, trading and cards specifications, and `starters/models/` sample models. |

## Setup

1. Copy the folder `addons/jac_game_brain` from this project into your project, so that you have
   `res://addons/jac_game_brain/jac_brain.gd`.
2. Import once, so Godot registers the global class names (`JacBrain`, `JacSim` and the rest). Either open the
   project in the Godot editor, or run:

       godot --headless --path C:\MyGame --import

3. Optional: enable the plugin in Project > Project Settings > Plugins ("Game Brain for Just Another Classifier").
   The classes work whether or not the plugin is enabled; enabling it only confirms the install.

If you export your game, keep JSON files in the export: in the export preset's Resources tab, set "Filters to export
non-resource files" to `*.json` (the example project's `export_presets.cfg` does this).

## Importing models, personalities, rosters and starters

- **Models.** Save or export a model from the Games screen of Just Another Classifier and put the JSON file in your
  project, for example `res://ai/racing_model.json`. `JacBrain.load_model(path)` reads either a plain
  jac-game-brain/1 model or the jac-game-brain/2 file the app saves (the model with its provenance and report); a
  brain can also take that file's Dictionary directly.
- **Personalities.** A jac-game-profile/1 file is a small JSON object; read it with `JSON.parse_string` and pass the
  Dictionary. Or start from a preset with `JacPersonality.preset("survivor")` and edit it.
- **Rosters.** A jac-game-roster/1 file lists the team's slots and groups; read it with `JSON.parse_string` and pass
  it to `JacRoster.new` with one model (and optionally one personality) per slot.
- **Starters.** `JacStarter.load_builtin("racing")` loads a starter that ships with the add-on;
  `JacStarter.load_builtin("res://games/my_game.json")` loads your own jac-game-starter/1 file.
  `JacStarter.sample_model("racing")` gives the sample model and the option tags personalities read.

## Choosing a model and a personality

A **model** says how likely each option is to win from what the bot can see (its features). Train it in Just Another
Classifier from your own match logs (see "Self-play and training logs" below), or start with a starter's sample
model. Use one model per decision a bot makes (one for a racing line, another for a build order).

**Difficulty** (`"easy"`, `"normal"`, `"hard"`) sets the clocks: how often the bot thinks again, how long it keeps a
plan, how sharply it picks, and whether it may use memory. Preset timings scale with the model's `pace` (the length
of a typical match), so a 36-second race rethinks far sooner than a 20-minute battle.

A **personality** changes how the bot uses the model, never the model's estimates. Each option keeps its raw chance
of winning; the personality adds a lean from your option tags (`{"aggression": -1..1, "risk": -1..1}` per option,
default the model's `tags`) and from `prefer` and `avoid` lists. The bot ranks raw chance plus lean (its utility).

| Preset | Plays like |
| --- | --- |
| `aggressor` | Commits early to attacking plans and presses its advantage. |
| `strategist` | Weighs the long game, holds a plan and changes only for a clear gain. |
| `survivor` | Plays safe, protects what it has and avoids risky plans. |
| `gambler` | Takes long shots, varies its openings and switches on a hunch. |
| `rival` | Learns the player's habits (memory the game keeps) and opens with counters. |
| `general` | Balanced commander that sets directives for specialist roles. |

Settings combine in a fixed order: (1) the difficulty preset, scaled by pace; (2) the personality's multipliers
(patience, adaptability, switching, variety); (3) explicit `timing` overrides in seconds (`rethink_every`,
`commit`), never pace-scaled, and `memory_mode` (`"auto"`, `"on"`, `"off"`); (4) bounds. `fallback` names your
game's safe option for moments when nothing is allowed (the bot reports it and keeps its plan for later).

Without a personality a brain plays in plain jac-game-brain/1 mode, as in 1.x, and a style Dictionary still works
there. One timing rule is new in 2.0 and applies to every brain: a better plan held only by its commitment is looked at
again when the commitment ends, where 1.x waited for its next scheduled look, and times are compared with a one-
billionth-second tolerance. A 1.x bot can therefore change plan up to one look earlier.

## Usage examples

### One bot in your own game

```gdscript
var model := JacBrain.load_model("res://ai/racing_model.json")
var profile := JacPersonality.preset("survivor")
profile["avoid"] = {"push": 0.5}
var brain := JacBrain.create(model, {"difficulty": "normal", "seed": match_id, "profile": profile,
	"tags": {"push": {"aggression": 0.8, "risk": 0.9}, "cruise": {"aggression": -0.3, "risk": -0.7}},
	"fallback": "cruise"})
assert(brain.problems.is_empty())

func ai_tick(now: float) -> void:
	var features := {"gap": my_progress - their_progress, "speed": speed, "tyre": tyre, "wet": wet}
	var allowed := ["cruise", "push"] if tyre > 0.6 else ["cruise", "push", "pit"]
	var receipt = brain.think(features, now, allowed)   # null unless the plan changes
	if receipt:
		print(receipt["text"])          # "changes to Pit stop (rates it 61% against 44% for Push)"
	drive(brain.current)
```

Call `think` as often as you like (every frame is fine); it re-reads only when its clock allows. Pass
`can_switch = false` while a change would be wasteful (mid-overtake).

### Reading receipts and checks

In personality mode every receipt carries `kind` (`open`, `counter`, `switch`, `forced`, `no_option`), `option`,
`text`, `why`, `raw` (the model's chances), `utility` (raw plus lean), `adjust` (where each lean comes from),
`alternatives` (the next three options), `best_raw`, `profile` and `difficulty`. When `think` returns null,
`brain.last_check` says why: `waiting` (with `next_think`), `current_is_best`, `margin_not_met`,
`commitment_lock`, `game_blocked_switch` or `never_rethinks`. `brain.story` keeps the last 64 receipts; create the
brain with `"trace": true` to keep every receipt in `brain.trace`.

### A team with a General

```gdscript
var roster: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://ai/red_team.roster.json"))
var team := JacRoster.new(roster, {"red-general": general_model, "red-economy": eco_model, "red-squad-1": squad_model},
	{"red-general": JacPersonality.preset("general"), "red-squad-1": JacPersonality.preset("gambler")})
var out := team.step(now, {
	"red-general": {"features": {"army_share": 0.6, "threat": 0.4}},
	"red-economy": {"features": {"income": 0.5}},
	"red-squad-1": {"features": {"threat": 0.4}, "allowed": ["hold", "retreat"]},
}, [{"slot": "red-economy", "resource": "gold", "amount": 150, "priority": 2}])
for d in out["decisions"]:
	if d["receipt"]:
		apply_plan(d["slot"], d["current"])   # d["directive"] names the order it followed, or why it expired
for g in out["grants"]:
	spend(g["slot"], g["resource"], g["amount"])
```

The commander's current option is a directive: the roster maps it to bounded leans for each member. A directive
holds only while its commander is observed this step and its option is still allowed. The order of work never
depends on the order slots were listed; at most `budget` optional decisions run per step and the rest are reported
as overdue. Resource amounts are counted in millionths, so 0.1 and 0.2 fit in 0.3 exactly.

### Playing a starter game in a scene

```gdscript
var spec := JacStarter.load_builtin("racing")
var sample := JacStarter.sample_model("racing")
var game := JacStarter.new(spec, seed)
var bot := JacBrain.create(sample["model"], {"difficulty": "normal", "seed": seed, "tags": sample["tags"],
	"profile": JacPersonality.preset("gambler")})

func _on_tick() -> void:
	if game.over:
		return
	var choices := {}
	for i in game.acting():
		var allowed := game.allowed(i)
		if i == 0:
			bot.think(game.observe(i), game.t, allowed)
			if bot.current in allowed:
				choices["0:0"] = bot.current
		elif player_choice in allowed:
			choices["1:0"] = player_choice
	game.step(choices)
	if game.over:
		print(game.result())     # {"winner": 0, "length": 31.0, "scores": [...], ...}
```

`examples/starter_race/race.tscn` is a complete, playable version of this: two cars on a track, a bot with a
personality, a rival bot you can take over with the buttons or keys 1 to 5, the bots' receipts on screen, and a
replay and training log saved at the finish.

### Team starters in your own loop

In a team starter (`agents_per_side` above 1, such as sports) each agent sees more than its side's features: with
`team_features` on, it also sees `mate_<option>` for every option, the number of its teammates holding that option.
`game.observe(i)` gives only the side's features; give each agent `game.observe_agent(i, k, choices)` instead. It
applies the match runner's rule (JacSim and the app play by the same rule): a teammate that acts earlier in the tick
(lower agent index) counts with the choice it made this tick, from the `choices` you are building; a teammate that
acts later counts with the option the game accepted at its last turn (before any fizzle). So observe agents 0, 1, ...
in order and add each agent's choice before observing the next. Exclusive options a teammate took this tick are
passed to `allowed` as `taken`:

```gdscript
var choices := {}
for i in game.acting():
	var taken := []
	for k in game.agents_per_side:
		var feats := game.observe_agent(i, k, choices)   # side features + mate_<option>
		var allowed := game.allowed(i, k, taken)
		var b: JacBrain = brains[i][k]
		if b.current == null:
			b.open(feats, game.t, allowed)
		else:
			b.think(feats, game.t, allowed)
		if b.current in allowed:
			choices["%d:%d" % [i, k]] = b.current
			if spec["options"][b.current].get("exclusive", false):
				taken.append(b.current)
game.step(choices)
```

A loop written this way plays exactly the match JacSim.play gives for the same seats and seed;
`examples/starter_team_loop.gd` plays one and checks it (`-- --seed 4`), and `tests/team_loop_test.gd` replays the
reference sports matches through this loop with every feature, choice and receipt compared.

### Self-play and training logs

```gdscript
var bot := {"kind": "brain", "model": sample["model"], "tags": sample["tags"], "difficulty": "hard", "seed": 7,
	"profile": JacPersonality.preset("aggressor")}
var explorer := {"kind": "explorer", "seed": 8, "switch": 0.25, "every": 3}
var rec := JacSim.play(spec, seed, [[bot], [explorer]], {"record": true, "log_every": 2})
JacReplay.save("user://replays/racing-%d.json" % seed, rec)          # jac-game-replay/1
JacMatchLog.append_training("user://racing_selfplay.jsonl", rec["training"])
```

Each training record has a match id unique to the game, seed and seats (built from a label of everything that
shapes each agent's play: difficulty, seed, fallback, personality, model, explorer settings), a `pair` tag shared by
matches played from the same seed (use it for seat-swapped pairs), and, for team starters, the `actor` of each row.
A side played only by fixed agents is marked `"learn": false`, with `"fixed": option` when they all play one option
or `"fixed_team": [options]` when they play different ones. The example script
plays a whole session:

    godot --headless --path godot -s res://examples/starter_selfplay.gd -- --starter racing --matches 200 ^
        --personality aggressor --difficulty hard --out user://selfplay_racing.jsonl --replay user://first.replay.json

For your own game (not a starter), write a runner for the overnight script; `examples/skirmish_runner.gd` and
`examples/starter_runner.gd` are runners:

    godot --headless --path C:\MyGame -s res://addons/jac_game_brain/jac_autoplay.gd -- ^
        --runner res://ai/my_runner.gd --matches 2000 --out user://autoplay.jsonl --seed 1 --shard 0/4

Open the JSONL file on the Games screen of Just Another Classifier to train a model and see the balance report.

### Tournaments with the app (the adapter)

The adapter plays a starter with this add-on's interpreter and speaks jac-game-adapter/1 on stdin and stdout, so the
app's match play and arena can use the Godot build as a game. The app runs a program with no arguments, so use a
small `.cmd` wrapper (see `examples/adapter/racing_adapter.cmd`):

    @echo off
    "C:\Godot\Godot_v4.7.2-stable_win64_console.exe" --headless --no-header --path "C:\MyGame" ^
        -s res://addons/jac_game_brain/jac_adapter.gd -- --starter racing

Keep `--no-header`: without it the engine's banner reaches stdout and the app refuses the line. Use the console
executable. Import the project once before the first match (see Setup), so the first run prints nothing extra, and
turn on Project Settings > Application > Run > Flush Stdout On Print (`application/run/flush_stdout_on_print`, as
this example project does) so every line leaves at once. Then:

    jac games match play --args match.json --games-dir C:\Games --runner godot-racing=C:\MyGame\racing_adapter.cmd

with `match.json` holding `{"game": {"runner": "godot-racing"}, "seats": [{"fixed": "cruise"}, {"random": 1}],
"seed": 3}`. An arena job uses `{"runner": "godot-racing"}` as a game and needs `--grant run` with the same
`--runner`. Add `--log C:\temp\adapter.txt` after `--starter racing` to record every line in and out.

## Saving and loading

- **A bot mid-match:** `var save := brain.state()` (current plan, clocks, random state, story) and later
  `brain.restore(save)` on a brain made with the same model and settings. Store the Dictionary with
  `JSON.stringify(save, "", false, true)` so numbers round-trip exactly.
- **A team:** `team.state()` gives a jac-game-team-state/1 Dictionary. `team.restore(save)` returns `""` when it
  worked, or the reason it refused a save from a different team (other slots, or another `binding`). Set
  `team.binding` to the versions of the models, personalities and memories the team was built from, and saves from
  other versions are refused too.
- **Player memory:** `JacMemory.to_dict()` in your save file; `JacMemory.new(dict)` when loading.
- **Replays:** `JacReplay.save(path, rec)` and `JacReplay.load_file(path)`.
- **Training logs:** `JacMatchLog.append_to(path, winner, length)` for your own game's log, or
  `JacMatchLog.append_training(path, rec["training"])` for a starter match. Both append one line per match and create
  missing folders.

## Upgrades from 1.x

What changed in 2.0:

- `JacBrain.new` takes four more optional arguments after the 1.x ones: `profile`, `tags`, `fallback`, `trace`.
  `JacBrain.create(model, options)` is a shorter way to pass them. With no profile a brain is the 1.x brain: the
  same openings, forced changes, holds, receipts and saves, with the one timing rule described under "Choosing a
  model and a personality" (the 1.x parity fixture, regenerated with that rule, passes).
- New brain properties: `profile`, `difficulty`, `tags`, `fallback`, `trace`, `last_check` (null in plain mode),
  `set_extra()` for outside leans, and `JacBrain.VERSION` (`"2.0.0"`).
- `JacBrain.load_model` also reads the jac-game-brain/2 files the app saves (it returns the model inside).
- New classes: `JacPersonality`, `JacRoster`, `JacStarter`, `JacSim`, `JacReplay`, `JacRng`; new scripts
  `jac_adapter.gd` and `plugin.cfg`/`plugin.gd`; the `starters/` folder.
- `JacMatchLog`: `row()` takes an optional `actor`, plus `set_pair()`, `unique_id()`, `training_line()` and
  `append_training()`. Numbers are now written with full precision (they read back as the same double); lines still
  have sorted keys, and missing folders are created.

Compatibility:

- 1.x models (jac-game-brain/1) work unchanged, in plain mode or with a personality.
- 1.x logs keep their format; 2.0 only adds optional fields (`actor` on rows, a `pair` tag), which older readers
  ignore. Logs from 1.x and 2.0 can be trained together.
- 1.x brain saves (`state()`) restore into 2.0 brains.
- `jac_autoplay.gd` and existing runners work as before.

## Errors

Problems never crash the game: each one is reported with `push_error` (or `push_warning`) and the object refuses to
act. Check `brain.problems`, `team.problems` or `game.problems` (empty when ready).

| Message | Cause | Fix |
| --- | --- | --- |
| `Identifier "JacBrain" not declared in the current scope` | The project was not imported after copying the add-on. | Open the project in the editor once, or run `godot --headless --path <project> --import`. |
| `JacBrain: format is not jac-game-brain/1` | The file is not a model (or is a different file). | Load the model file the app saved; `load_model` unwraps jac-game-brain/2 files. |
| `JacBrain: option X needs N finite weights` | The model file is damaged or edited by hand. | Save the model again from the app. |
| `JacBrain: profile: unknown trait X`, `... must be a number from 0 to 1` | A personality value is misspelled or out of range. | Traits are aggression, risk, patience, adaptability, switching, variety, memory, counter_strength, each 0 to 1. |
| `JacBrain: profile: prefer names X, which the model does not have` | `prefer` or `avoid` names an option the model lacks. | Use the model's option ids. |
| `JacBrain: with a profile, style is the difficulty: easy, normal or hard` | A style Dictionary was passed with a personality. | Pass a difficulty name; use `timing` in the profile for exact seconds. |
| `JacBrain: feature X is not a finite number` | A feature divided by zero (NaN or infinity). | Guard the division; the brain refuses the features and keeps its clock. |
| `JacBrain: no decision (no options allowed ...)` | Plain mode was given an empty `allowed` list for its opening. | Use a personality (it reports `no_option` and your `fallback`), or wait for options. |
| `JacRoster: unusable roster: ...` | The roster has a duplicate slot, a missing member, a command cycle or a bad budget. | The message names the slot or group to fix. |
| `JacRoster: budget must be a whole number from 0 to 1000000000 (0 means no limit)` | `JacRoster.new` was given a negative, fractional or too large budget (the team is not built; the text is in `team.problems`). | Pass a whole number from 0 to 1000000000; 0 means no limit. |
| `JacRoster: incompatible save: ...` | The save is from another team (other slots or binding). | Start the team fresh, or load the save made for this roster. |
| `JacStarter: ...` (for example `var "x" is not in state`) | The starter specification has an undeclared name or a bad expression. | Fix the named option, effect or observation. |
| `JacSim: seat 0:0: the model's option X is not an option of Y` | The model was trained for another game. | Use a model trained on this starter. |
| `JacMatchLog: option X: use letters, digits and _` | An option id the trainer cannot read. | Rename the option (letters, digits and _ only). |
| `jac_adapter: give --starter ID ...` (exit code 2) | The adapter was started without a starter, or with a protocol error. | Check the wrapper's command line; see `--log`. |
| App: "the adapter wrote something that is not JSON" | The engine banner or a first-run import line reached stdout. | Add `--no-header`, and import the project once before running matches. |

## The example project in this folder

| Path | What it is |
| --- | --- |
| `examples/starter_race/race.tscn` | The playable race (also the project's main scene, through `examples/boot.tscn`). |
| `examples/starter_team_loop.gd` | A team starter (sports) in your own tick-by-tick loop with `observe_agent`, checked against JacSim. |
| `examples/starter_selfplay.gd` | Self-play session: training log plus replay. |
| `examples/starter_runner.gd`, `examples/skirmish_runner.gd` | Runners for `jac_autoplay.gd`. |
| `examples/adapter/racing_adapter.cmd` | Adapter wrapper (set `GODOT` or edit the path). |
| `tests/parity_all.gd`, `tests/parity_runner.gd` | Replays all five reference fixtures (prints `PARITY <fixture>: <n> checked, <failed> failed`). |
| `tests/parity_test.gd`, `tests/match_log_test.gd`, `tests/team_log_test.gd` | The 1.x parity check and the log writer checks. |
| `tests/team_save_test.gd`, `tests/team_loop_test.gd` | Team saves (bad saves refused, nothing changed) and a team starter in a tick-by-tick loop against the reference matches. |
| `export_presets.cfg` | A Windows export preset (export templates must be installed first). |

Replay the reference fixtures from the repository root:

    godot --headless --path godot -s res://tests/parity_all.gd -- C:\full\path\to\tests\fixtures

Give the fixtures folder as a full path; a relative path is read from inside the Godot project.

An exported build of this project runs the same replays with `JacGameBrain.exe -- --parity <fixtures folder> --out
results.txt`.

## Clean-project smoke test

These exact steps check an install in an empty project (about one minute).

1. Create a folder `C:\temp\brain-smoke` with a file `project.godot` holding:

       config_version=5

       [application]

       config/name="Brain Smoke Test"

2. Copy `addons\jac_game_brain` from this project into `C:\temp\brain-smoke\addons\jac_game_brain`.
3. Create `C:\temp\brain-smoke\smoke_test.gd`:

   ```gdscript
   extends SceneTree

   func _initialize() -> void:
   	var spec := JacStarter.load_builtin("racing")
   	var sample := JacStarter.sample_model("racing")
   	var bot := {"kind": "brain", "model": sample["model"], "tags": sample["tags"], "difficulty": "normal",
   		"seed": 1, "profile": JacPersonality.preset("survivor")}
   	var rec := JacSim.play(spec, 3, [[bot], [{"kind": "random", "seed": 2}]], {"record": true, "log_every": 2})
   	print("SMOKE winner=%s ticks=%d decisions=%d" % [str(rec["result"]["winner"]), rec["ticks_played"], rec["decisions"].size()])
   	print("SMOKE first receipt: ", rec["decisions"][0]["receipt"]["text"])
   	print("SMOKE replay ", error_string(JacReplay.save("user://smoke.replay.json", rec)))
   	print("SMOKE log ", error_string(JacMatchLog.append_training("user://smoke.jsonl", rec["training"])))
   	quit()
   ```

4. Import, then run it (use your path to the Godot console executable):

       godot --headless --path C:\temp\brain-smoke --import
       godot --headless --no-header --path C:\temp\brain-smoke -s res://smoke_test.gd

5. The output must be exactly:

       SMOKE winner=0 ticks=30 decisions=1
       SMOKE first receipt: opens with Cruise (rates its chances at 54%)
       SMOKE replay OK
       SMOKE log OK

6. Optional, the adapter, in PowerShell:

       '{"type":"hello","protocol":"jac-game-adapter/1"}' | godot --headless --no-header --path C:\temp\brain-smoke -s res://addons/jac_game_brain/jac_adapter.gd -- --starter racing

   It prints exactly one line, starting `{"type":"game","id":"racing","name":"Racing",`, and exits with code 0 when
   the input ends.
7. Optional, the plugin: open the project in the editor, enable "Game Brain for Just Another Classifier" in Project
   Settings > Plugins; no errors appear.

## Uninstall

1. If the plugin is enabled, disable it in Project > Project Settings > Plugins.
2. Remove every use of the `Jac` classes from your scripts (search for `Jac` and for `jac_adapter.gd` in any
   wrappers), then delete the folder `res://addons/jac_game_brain`.
3. Optional: delete files the add-on wrote under `user://` (replays and training logs you chose to save) and any
   adapter wrapper `.cmd` files.
4. Reopen the project (or run `--import`) so Godot forgets the class names.
