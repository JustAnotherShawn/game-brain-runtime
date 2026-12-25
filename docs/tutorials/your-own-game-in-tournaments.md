# Tutorial: your own game in tournaments

The arena in Just Another Classifier plays many matches between bots and reports who wins, how often and how they
play. Out of the box it plays the seven starter games. This tutorial lets it play **your** game, with your game's
own rules, by turning the tutorial race into a small program that speaks the adapter protocol,
`jac-game-adapter/1`. The worked example is in Godot; the same protocol works from any engine or language.

Do the [Godot tutorial](godot.md) first (or at least steps 1 to 3), so you have a project with the add-on and
`res://tutorial_bot/two_car_race.gd`.

## What you will build

- `res://tutorial_bot/race_adapter.gd`: the race as a tournament game. It keeps the race's rules and lets the app
  choose both cars' options.
- `race_adapter.cmd`: a runner, the one-line program the app starts for each match.
- One match played by the app, then a small round robin between two personalities, a fixed plan and random play.

The finished files are `godot/examples/tutorial_bot/race_adapter.gd` and `race_adapter.cmd` in the
[game-brain-runtime repository](https://github.com/JustAnotherShawn/game-brain-runtime).

## Before you start

- The project from the Godot tutorial, and the Godot 4 **console** executable.
- Just Another Classifier for Windows (0.1.11 or later), for its `jac` command line. Matches and tournaments run on
  your PC and need no account. Bots in a tournament can use a starter's sample model; using your own trained model
  needs it saved in a Games project.

## How the protocol works

The app starts your program once per match and talks to it with one JSON object per line: the app writes to your
program's standard input, and your program answers on standard output.

```text
app  -> {"type":"hello","protocol":"jac-game-adapter/1"}
game -> {"type":"game","id":"tutorial-race","name":"Tutorial race","sides":2,"agents_per_side":1,
         "options":["cruise","defend","overtake","pit","push"],
         "features":["gap","leading","speed","time","tyre","wet"],"tick":1,"length":36}
app  -> {"type":"start","seed":3}
game -> {"type":"observe","t":0,"acting":[0,1],"seats":{
           "0:0":{"features":{"gap":-0.02,"speed":0.5,...},"allowed":["cruise","overtake","push"]},
           "1:0":{"features":{"gap":0.02,"speed":0.5,...},"allowed":["cruise","defend","push"]}}}
app  -> {"type":"act","choices":{"0:0":"push","1:0":"cruise"}}
        ... observe and act repeat, one pair per tick ...
game -> {"type":"end","t":27,"winner":1,"scores":[0.94,1.007],"log":[]}
```

- **game** describes your game: its id and name, how many sides and agents per side, every option id, every
  feature name, the length of a tick and of a match in seconds.
- **observe** says who acts this tick and, for each seat (`"side:agent"`, counting from 0), what it can see and
  which options it may choose. The app's bots read exactly these features, so name them as your models expect.
- **act** carries the choices. Your game carries them out with its own rules and random numbers; the app never
  simulates your game.
- **end** gives the winner (a side number, or `null` for a draw), a score per side and a `log` of anything worth
  reporting, such as a choice your game refused.

Rules your program must follow:

- Standard output carries protocol lines only. Send anything else (debug text, warnings) to standard error.
- Answer every message within 10 seconds. The app ends a match that goes quiet.
- Each match runs in a fresh process. Exit when the match ends, or when standard input closes.
- The app records your program's SHA-256 in the game's digest, so a tournament or replay made with one version
  refuses a changed program. Rebuild, then start a new tournament.
- Team games (several agents per side) may add `"exclusive": [...]` (options only one teammate may hold) and
  `"team_features": true` to the game message. See `docs/FORMAT.md`.

## Two ways to provide a game

1. **Describe your game as a starter** (a `jac-game-starter/1` JSON file: state, options with effects, observations)
   and run the adapter that comes with each runtime. Godot:
   `-s res://addons/jac_game_brain/jac_adapter.gd -- --starter res://games/my_game.json`. Unity and Unreal Engine
   play starters the same way (see "Other engines" below). This suits games whose rules fit in effects and
   formulas.
2. **Write a small adapter around your own game code**, as this tutorial does. Your real rules run unchanged; the
   adapter only translates between them and the protocol. This suits any game.

## 1. Write the adapter

Create `res://tutorial_bot/race_adapter.gd` and copy in the complete file from `godot/examples/tutorial_bot/`. It is
a script that runs instead of a scene (`extends SceneTree`), so it starts fast and opens no window. The important
parts:

The game message, sent after `hello`:

```gdscript
_send({"type": "game", "id": "tutorial-race", "name": "Tutorial race", "sides": 2, "agents_per_side": 1,
	"options": OPTIONS, "features": FEATURES, "tick": 1, "length": TwoCarRace.LENGTH})
```

A new race on `start`, then one observation per tick. Both cars act every tick; seat `0:0` drives the car that starts
at 0.0 and seat `1:0` the car that starts at 0.02. The features and allowed options come from the same
`two_car_race.gd` functions the brain used in the Godot tutorial:

```gdscript
func _observe() -> void:
	_send({"type": "observe", "t": race.t, "acting": [0, 1], "seats": {
		"0:0": {"features": race.features(race.bot, race.rival), "allowed": _sorted(race.allowed(race.bot, race.rival))},
		"1:0": {"features": race.features(race.rival, race.bot), "allowed": _sorted(race.allowed(race.rival, race.bot))},
	}})
```

On `act`, the game checks each choice against its own rules. A choice it cannot play is refused and noted for the
end message's log, and the car keeps its last option (or cruises):

```gdscript
func _choice(choices: Dictionary, seat: String, me: Dictionary, other: Dictionary) -> String:
	var ok: Array = race.allowed(me, other)
	var c = choices.get(seat)
	if c is String and c in ok:
		return c
	if c == null:
		events.append({"t": race.t, "missed_turn": seat})
	else:
		events.append({"t": race.t, "refused": seat, "option": str(c)})
	return me["option"] if me["option"] in ok else "cruise"
```

When the race is over, the end message reports the winner by side and the progress as scores, then the script quits.

Reading standard input needs one detail on Windows: a pipe read can come back empty while the app is still
connected. The example's `_recv` waits a little and reads again, and takes the input as closed only after several
seconds of nothing. Keep that part as it is.

## 2. Flush every line at once

Open **Project > Project Settings**, turn on **Advanced Settings**, and under **Application > Run** turn on **Flush
Stdout On Print**. Without it, a line can sit in a buffer while the app waits for it. (In `project.godot` this is
`run/flush_stdout_on_print=true` under `[application]`.)

Import the project once more if you added files outside the editor, so the first run prints nothing extra:

```powershell
godot --headless --path C:\BrainTutorial --import
```

## 3. Try it by hand

In PowerShell, send a `hello` and read the answer:

```powershell
'{"type":"hello","protocol":"jac-game-adapter/1"}' | godot --headless --no-header --path C:\BrainTutorial -s res://tutorial_bot/race_adapter.gd
```

It prints one line starting `{"type":"game","id":"tutorial-race","name":"Tutorial race",` and exits with code 0 a
few seconds after the input ends. Keep `--no-header`: without it the engine's banner reaches standard output and the
app refuses the line. A `hello` with another protocol name prints a message on standard error and exits with code 2.

## 4. Make a runner

The app starts a runner with no arguments, so the runner holds the whole command line. Create
`C:\BrainTutorial\race_adapter.cmd`, with your path to the Godot console executable:

```bat
@echo off
"C:\Godot\Godot_v4.7.2-stable_win64_console.exe" --headless --no-header --path "%~dp0." -s res://tutorial_bot/race_adapter.gd
```

`%~dp0.` is the folder the runner is in, which is the project folder here. (The repository's
`godot/examples/tutorial_bot/race_adapter.cmd` reads the paths from the `GODOT`, `GAME` and `SCRIPT` variables
instead.)

## 5. Play one match

Make a folder for Games data, for example `C:\GamesData`, and in it a file `match.json`:

```json
{"game": {"runner": "tutorial-race"}, "seats": [{"fixed": "push"}, {"random": 1}], "seed": 3}
```

Seat 0 always pushes; seat 1 plays at random. Then, in that folder:

```powershell
jac games match play --args match.json --games-dir . --runner tutorial-race=C:\BrainTutorial\race_adapter.cmd --json
```

`--runner NAME=PATH` approves the program for this command only; nothing is run unless you name it here. The
answer holds the result (`"winner"`, `"length"`, `"scores"`), each seat's option use and a replay of every tick.

## 6. Run a tournament

The race shows the same options and features as the racing starter, so the starter's sample model can drive bots in
your game. In `C:\GamesData`, create a project once:

```powershell
'{"project": "tutorial"}' | jac games project create --args - --games-dir . --grant write --json
```

Then `arena.json`, a round robin between two personalities, a fixed plan and random play:

```json
{"project": "tutorial", "job": "tutorial-race-rr", "spec": {
  "games": [{"runner": "tutorial-race"}],
  "entrants": [
    {"id": "aggressor", "agent": {"profile": "aggressor", "model": {"starter": "racing"}}},
    {"id": "rival-hard", "agent": {"profile": "rival", "difficulty": "hard", "model": {"starter": "racing"}}},
    {"id": "always-cruise", "agent": {"fixed": "cruise"}},
    {"id": "random", "agent": {"random": 1}}],
  "format": "round_robin", "seeds": {"from": 1, "count": 4}, "rotate_seats": true, "workers": 2}}
```

Start it, then read its progress and report (`job.json` holds `{"project": "tutorial", "job": "tutorial-race-rr"}`):

```powershell
jac games arena start --args arena.json --games-dir . --grant run --runner tutorial-race=C:\BrainTutorial\race_adapter.cmd --json
jac games arena status --args job.json --games-dir . --runner tutorial-race=C:\BrainTutorial\race_adapter.cmd --json
jac games arena report --args job.json --games-dir . --runner tutorial-race=C:\BrainTutorial\race_adapter.cmd --json
```

The plan has 48 matches (every pair, 4 seeds, both seat orders) and takes a few seconds. When it is done, the report
lists each entrant's wins with a 95% range, how often it beat each other entrant, how it played (plan diversity,
switches and reversals per match) and wins by seat. In the run recorded in `VERIFIED.md`, the hard Rival won 23 of
its 24 matches and random play won 4.

To enter your own model, save it in the project (see the Games projects help in the app) and name it in the
entrant's `model` instead of the starter. `jac games describe arena.start` shows every field.

Agents can run the same operations: start `jac mcp --games-dir C:\GamesData --games-runner
tutorial-race=C:\BrainTutorial\race_adapter.cmd` and they appear as `games_match_play`, `games_arena_start` and so
on.

## Other engines

- **Unity:** a Windows player built with the package plays a starter as an adapter with `-jacAdapter <starter id>`
  (add `-jacStarterDir <folder>` for your own starter files). A Unity player always prints its own log lines, so it
  runs behind a small bridge: copy `Tools~/adapter-runner.cmd` and `Tools~/jac-unity-adapter.ps1` from the package,
  set the player and starter in the `.cmd`, and use the `.cmd` as the runner. For your own game code, write a loop
  like `race_adapter.gd` in C#; `JacAdapter.Serve` in the package's `Adapter.cs` shows a complete one for starters.
  See "Tournament adapter" in `unity/README.md`.
- **Unreal Engine:** a packaged game plays one match with `-JacAdapter=<starter id, file or JSON>`. The engine
  writes log lines to standard output before plugins load, so add `-JacAdapterOut=stderr` and let the runner swap
  the streams (`2>&1 1>NUL`). `unreal/adapter_runner_example.cmd` is a complete runner; see "Tournaments (the
  adapter)" in `unreal/README.md`.
- **Anything else:** `docs/adapter_example_coin_duel.py` is a complete adapter for a tiny dice game in about 70
  lines of Python.

## Troubleshooting

| What you see | Fix |
| --- | --- |
| "the adapter wrote something that is not JSON" | Something other than a protocol line reached standard output: add `--no-header`, import the project once, and send debug text with `printerr`. |
| "the adapter did not answer within 10 seconds" | Turn on Flush Stdout On Print (step 2), and check the runner's path by running it by hand (step 3). |
| A runner path with spaces fails | Quote the paths inside the `.cmd`, and keep `%~dp0.` with the trailing dot inside quotes. |
| A tournament refuses the game after you changed the adapter | The program's digest changed. Start a new tournament job. |
| Bots fail with a model or option error | A bot's model must use your game's option ids and feature names. The racing sample works here only because the race uses the racing starter's options and features. |
