# What was checked

Every tutorial was followed from a blank project in a scratch folder on 25 December 2026, on Windows 11, and its
example was run without a window (Godot headless, a Unity batch mode player, an Unreal Engine game run with no
rendering, Roblox Studio's command bar). This page lists what was run and what it printed.

## The expected lines

The reference runtime played the same race with the same settings and gave the expected output for each case:

| Case | Settings | Expected |
| --- | --- | --- |
| a | personality `aggressor`, difficulty `normal`, seed 1 | the four lines in [README.md](README.md#what-you-should-see) |
| b | `survivor`, `normal`, seed 1 | two lines, `opens with Cruise`, `RESULT seed=1 winner=rival length=29 bot=0.989 rival=1.009` |
| c | `rival`, `hard`, seed 1 | six lines, ending `RESULT seed=1 winner=bot length=26 bot=1.032 rival=0.943` |
| d | 6 races, seeds 1 to 6, a different personality each race | 21 lines and a 6-match log |
| e | 300 races the same way | 1,122 lines and a 300-match log |
| f1 | a trained model, `aggressor`, `normal`, seed 1 | five lines, starting `opens with Overtake (rates its chances at 68%)` |
| f2 | the same model, `rival`, `hard`, seed 1 | ten lines, ending `RESULT seed=1 winner=rival length=28 bot=0.999 rival=1.006` |

The trained model for f1 and f2 is a plain `jac-game-brain/1` model, with no option tags, trained with
**Fewest decisions per option** 40 on the 300-race log of case e, using the same trainer as the Games screen. It
stands in for the app's downloads: the steps "use your own trained model" were not run through the app's Games
screen (training and downloading need the app, and downloading needs a subscription).

Logs were compared as parsed JSON, with numbers equal within 1e-12. Every 300-race log was also checked with
`jac games validate --games-dir <folder> --logs <file> --json` (Just Another Classifier 0.1.11 command line), which
reported `"valid":true`, 300 matches, 8,316 rows, the options cruise, defend, overtake, pit and push, 7 features and
0 duplicate matches.

## Godot

Godot 4.7.2 (standard build, console executable).

1. A blank project (`project.godot` with only `config_version=5` and a name), the add-on folder copied in, the three
   example files copied into `res://tutorial_bot/`, then `godot --headless --path <project> --import` (exit 0).
2. `godot --headless --no-header --path <project> res://tutorial_bot/tutorial_bot.tscn -- --races 1 [flags]`:

| Case | Flags | Result |
| --- | --- | --- |
| a | (none) | exit 0, identical lines, no warnings |
| b | `--personality survivor` | identical |
| c | `--personality rival --difficulty hard` | identical |
| d | `--races 6 --vary --log <file>` | identical lines; log equal to the reference |
| e | `--races 300 --vary --log <folder>/practice.jsonl` (the tutorial's command) | identical 1,122 lines; log equal; `jac games validate` valid |
| f1, f2 | `--model res://ai/game_brain_model.gd`, and again with `--model res://ai/game-brain-model.json` | identical for both file types |
| errors | `--model res://ai/missing.json`; `--personality agressor` | exit 1 with the messages in the tutorial's Troubleshooting table |

- The 300-race log written by the scene, trained with the same trainer, gave weights identical to the model used for
  f1 and f2.
- The real-time path: the scene run with a window (`--fixed-fps 10 --write-movie <frames> -- --tick 0.1`) printed the
  same four lines, appended the same match to its log, and its frames show the track (blue during rain), both cars,
  the plan with `(last check: current_is_best)`, the receipts and the result line.
- The finished example also ran unchanged inside a copy of the repository's `godot` project
  (`res://examples/tutorial_bot/tutorial_bot.tscn`, case c identical).

Tournament tutorial (Godot adapter):

- By hand, in PowerShell, the tutorial's `hello` command printed one `game` line starting
  `{"type":"game","id":"tutorial-race","name":"Tutorial race",` and exited 0 about 9 seconds after the input ended.
  A `hello` with another protocol exited 2 with a message on standard error.
- A scripted client played whole matches through the tutorial's runner `.cmd` (and through the repository's
  `race_adapter.cmd` with `GODOT` set): `observe` and `end` messages as documented; a choice that was not allowed
  appeared in the end log as `{"t": 0, "refused": "0:0", "option": "pit"}` and a missing one as
  `{"t": 0, "missed_turn": "1:0"}`.
- `jac games match play --args match.json --games-dir . --runner tutorial-race=<runner> --json` with seats
  `[{"fixed": "push"}, {"random": 1}]` and seed 3: a result with `"winner": 1`, `"length": 27.0`, 27 ticks played.
- `jac games project create`, then `jac games arena start` with the tutorial's `arena.json` (`--grant run` and the
  same `--runner`): 48 matches, status `done`, 0 failed. The report: `rival-hard` won 23 of 24, `aggressor` 12 of
  24, `always-cruise` 9 of 24 and `random` 4 of 24.

## Roblox

Roblox Studio (the version installed on 25 December 2026), with a local place file only. Nothing was published or
uploaded, and no other place was opened or changed.

1. `python roblox/tools/build_tutorial_place.py <scratch>/TutorialBot.rbxlx` built the place the tutorial builds by
   hand (runtime, `RacingModel` as a ModuleScript returning the JSON text, `TwoCarRace`, `TutorialBot`,
   `TutorialBotServer`, a baseplate and a spawn). It was opened in Studio from the file.
2. In Edit mode (code run as from the command bar):
   - cases a, b and c with `TutorialBot.newRace`: identical lines;
   - `playMany({ races = 300, vary = true })`: the 1,122 receipt and result lines identical (compared by a checksum
     of the joined text), and `PracticeLog` held `Part001` to `Part007` (183,127 to 187,928 characters each). The
     place was saved to its local file and the parts read back: joined, they equal the reference 300-match log; each
     part is valid on its own, and `jac games validate` with all seven files reported 300 matches and 8,316 rows;
   - `playMany({ races = 6, vary = true })`: log equal to the reference;
   - a `GameBrainModel` ModuleScript holding the trained model as a Luau table (the form of **Model for Roblox
     (.luau)**): cases f1 and f2 identical.
3. Play: the `TutorialBotServer` Script printed case a's four lines in the Output, then started the next race with
   seed 2; `ServerStorage.JacGameBrainOutput.TutorialLog` held the race's log line. A capture of the player's view
   showed the track, both cars and the sign with the tick, the plan, `(last check: current_is_best)` and the receipts.
4. The saved place's scripts were compared with the repository files: identical.

Found while testing: Studio refuses a script source or StringValue of 200,000 characters or more, which is why
`playMany` stores the log in parts.

Not verified: a live server on Roblox (nothing was published); building the place by hand in the Studio interface
(the place file had the same instances); the command bar itself (the same code ran through Studio's script runner in
Edit mode).

## Unity

Unity 6000.7.1f1, Windows x64 player (Mono), the package from this repository.

1. `Unity.exe -batchmode -nographics -createProject <scratch>/TutorialProject -quit` (exit 0), the package added to
   `Packages/manifest.json` by file path (what **Install package from disk** writes), the example's `.cs` files and
   `racing.json` copied into `Assets/TutorialBot/`.
2. A test-only editor script did what step 4 of the tutorial describes (a new scene, an empty GameObject with the
   Tutorial Bot component, `racing.json` in Model, the default settings, saved as `TutorialRace.unity`) and built the
   Windows player: 0 errors.
3. `TutorialRace.exe -batchmode -nographics -logFile <log> -tutorialRaces 1 [flags]`:

| Case | Flags | Result |
| --- | --- | --- |
| a | (none) | exit 0, identical |
| b | `-tutorialProfile survivor` | identical |
| c | `-tutorialProfile rival -tutorialDifficulty hard` | identical |
| d | `-tutorialRaces 6 -tutorialVary -tutorialLog vary6.jsonl` | identical; log equal |
| e | `-tutorialRaces 300 -tutorialVary -tutorialLog tutorial-races.jsonl` | identical; log equal; `jac games validate` valid |
| f1, f2 | `-tutorialModel game-brain-model.json`, plus the rival and hard flags | identical |
| error | `-tutorialModel` naming a missing file | exit 1 with `TUTORIAL FAILED: Could not find file ...` |

- The real-time path: a player with Tick Seconds 0.15, run with a window at 1280 by 720, took a screenshot after the
  race. It shows the tick and weather, both cars and their options, `Bot plays Push (last check: current_is_best)`,
  the three receipts, the result and the Race again button; the line it appended to its log equals the reference's
  seed 1 match.

Not verified: installing the package from the git URL, pressing Play in the editor (the scene ran in a built
player), IL2CPP, Mac and Linux.

## Unreal Engine

Unreal Engine 5.9 (Win64 Development), the plugin from this repository.

1. A scratch C++ project with a minimal game module and the plugin in `Plugins/JacGameBrain`; `racing.json` copied
   to `Content/GameBrain/racing.model.json` with `GameBrain` packaged as a non-asset folder; `TutorialRaceActor.h`
   and `.cpp` copied unchanged into the project's module, with `"JacGameBrain"` and `"Json"` in its `.Build.cs`; a
   map holding one Tutorial Race Actor.
2. Build: the editor target, `Result: Succeeded` with no warnings. Packaging (build, cook, stage, pak, archive):
   `BUILD SUCCESSFUL`.
3. Each case ran twice, as `UnrealEditor-Cmd.exe <project> <map> -game -nullrhi -unattended -NoSound
   -TutorialRaces=N [flags] -TutorialLog=<file> -TutorialQuit` and as the packaged game with the same flags. Every
   run exited 0.

| Case | Flags | Editor `-game` | Packaged game |
| --- | --- | --- | --- |
| a | `-TutorialRaces=1` | identical | identical |
| b | `-TutorialProfile=survivor` | identical | identical |
| c | `-TutorialProfile=rival -TutorialDifficulty=hard` | identical | identical |
| d | `-TutorialRaces=6 -TutorialVary` | identical | identical |
| e | `-TutorialRaces=300 -TutorialVary` | identical | identical |
| f1, f2 | `-TutorialModel=<file>`, plus the rival and hard flags | identical | identical |

- The 6-race and 300-race logs equal the reference in every match, side, tag, row, feature, winner and length. The
  one difference is the `labels` key, which the Unreal Engine log writer cannot add (see the tutorial). The packaged
  game's 300-race log is byte for byte the editor's, and `jac games validate` reported it valid.
- The real-time path: a run without `-TutorialRaces` took the Tick path, printed case a's four lines and appended the
  race to its log.

Not verified: pressing Play in the editor (the on-screen text, the Details panel, the Place Actors search), the
Project Browser's Blank template itself, Build.bat from a terminal, other engine versions, Mac and Linux.

## Same decisions in every engine

Godot, Roblox, Unity and Unreal Engine each printed the same lines as the reference for all seven cases, so the
four engines make the same decisions as each other for this race.
