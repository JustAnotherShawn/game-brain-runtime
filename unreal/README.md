# Just Another Classifier Game Brain for Unreal Engine

A plugin that gives your bots a small, explainable decision layer. Your game keeps doing the work (moving units, steering, fighting). The brain only chooses which **option** to play (a plan, a strategy, a stance) from a model trained in Just Another Classifier, and keeps a receipt for every choice:

> changes to Air power (rates it 86% against 43% for Infantry rush)

This runtime is a faithful port of the reference runtime shipped with Just Another Classifier 0.1.11 (Game Brain 2.0). The same model, personality, difficulty, seed and features give the same decisions as every other runtime: the plugin replays the reference fixtures exactly.

What is in the plugin:

| Part | What it does |
| --- | --- |
| Brains | Model scoring, openings, re-reads, forced changes, holds and receipts (format `jac-game-brain/1`, and the `jac-game-brain/2` envelope the Games screen exports) |
| Personalities | The six presets (aggressor, strategist, survivor, gambler, rival, general) and your own `jac-game-profile/1` profiles, with difficulty easy, normal or hard |
| Memory | What a player did in recent matches (rolling traits), so a bot can open with a counter |
| Rosters and the General | Many brains in one team (`jac-game-roster/1`): commanders, directives, a decision budget, shared resources and bound saves (`jac-game-team-state/1`) |
| Starter games | The seven built-in sample games (strategy, racing, rpg, sports, survival, trading, cards) and your own `jac-game-starter/1` specifications, each with a sample model |
| Self-play | A match runner with brain, fixed, random and explorer agents, training logs in the trainer's format and replays (`jac-game-replay/1`) |
| Tournament adapter | A game build launched with `-JacAdapter` plays tournament matches for Just Another Classifier over stdin and stdout (`jac-game-adapter/1`) |
| Example | `AJacStarterExampleActor`: a starter played live by two bots with personalities, then self-play that writes a training log and a replay |

Gameplay never needs the Windows app or any online service: models, personalities and starters are plain JSON, and the seven sample starters and their models are compiled into the plugin.

## Requirements

- Unreal Engine 5.9.0 (tested). The code uses only long-standing engine APIs, so other 5.x versions should work, but only 5.9.0 was checked.
- A C++ project. The plugin ships as source; Unreal builds it with your project. A Blueprint-only project becomes a C++ project when you add any C++ class (Tools > New C++ Class), or build the plugin once in a C++ project and copy its `Binaries` folder along.
- Windows 64-bit was built, packaged and checked. The code is portable C++ (Mac and Linux are allowed in the plugin descriptor) but was not built there.

## Setup

1. Close the editor.
2. Copy the `JacGameBrain` folder into your project's `Plugins` folder, so that you have `<YourProject>/Plugins/JacGameBrain/JacGameBrain.uplugin`. Create `Plugins` if it does not exist.
3. Enable it. Either open the project and turn on **Just Another Classifier Game Brain** under Edit > Plugins (category AI), or add it to your `.uproject`:

   ```json
   "Plugins": [
       { "Name": "JacGameBrain", "Enabled": true }
   ]
   ```

4. Open the `.uproject`. Unreal asks to build the missing module; answer Yes. (From a terminal, build your editor target as usual, for example with `Build.bat <YourProject>Editor Win64 Development -Project="<path>\<YourProject>.uproject"`.)
5. To call the plugin from your own C++ module, add `"JacGameBrain"` to that module's `PublicDependencyModuleNames` or `PrivateDependencyModuleNames` in its `.Build.cs`.

The Blueprint nodes are under **Game Brain** in the node menu.

## Import a model

Train in the Games screen of Just Another Classifier and export the model. Either file works:

- `jac-game-brain/2`: the envelope the Games screen saves (`{"format": "jac-game-brain/2", "model": {...}, "provenance": {...}}`). The plugin reads the model inside it and takes the option tags from its provenance.
- `jac-game-brain/1`: a model object on its own (the 1.x format).

Put model and profile files in a folder under `Content`, for example `Content/GameBrain/`. These are not Unreal assets, so tell the packager to include the folder: Project Settings > Packaging > **Additional Non-Asset Directories to Package**, add `GameBrain` (or add `+DirectoriesToAlwaysStageAsUFS=(Path="GameBrain")` under `[/Script/UnrealEd.ProjectPackagingSettings]` in `Config/DefaultGame.ini`). Load with a path relative to the project folder, such as `Content/GameBrain/racing.model.json`; that path works in the editor and in a packaged game.

You can also load from a string (**Load Model From String**), for example text you keep in a data table, or use a starter's sample model (**Load Builtin Model**).

A model that cannot be used is refused with the reasons, for example `unusable model: option rush needs 7 finite weights`. **Check Model** lists the problems without loading.

## Choose a model, a personality and a difficulty

- **The model** decides what each option is worth from the features the bot can see (its chance of winning from here). Use the model trained on your game. Features are numbers, best kept between 0 and 1, named as in the model's `features` list; a missing name counts as 0 and `bias` as 1.
- **Difficulty** sets the clocks: `easy` opens with any option that holds its own and never changes; `normal` re-reads every 40 s and holds a plan for 150 s; `hard` re-reads every 20 s, switches more readily and may use memory. These timings follow the model's `pace` (a 36-second race re-reads far sooner than a 20-minute battle).
- **Personality** changes how the brain uses the model, never the model's estimates. Every receipt shows the raw estimate, the personality's lean and the result.

| Preset | Plays like |
| --- | --- |
| aggressor | Commits early to attacking plans and presses its advantage |
| strategist | Weighs the long game, holds a plan and changes only for a clear gain |
| survivor | Plays safe, protects what it has and avoids risky plans |
| gambler | Takes long shots, varies its openings and switches on a hunch |
| rival | Learns the player's habits (memory the game keeps) and opens with counters |
| general | Balanced commander that sets directives for specialist roles |

Leave the personality empty for the 1.x behavior (no personality). To edit a preset, get it as JSON with **Get Personality Preset**, change it and pass the JSON to **Create Brain**:

```json
{
  "format": "jac-game-profile/1", "id": "my-raider", "base": "aggressor",
  "traits": {"aggression": 0.9, "risk": 0.7, "patience": 0.3, "adaptability": 0.5, "switching": 0.6, "variety": 0.4, "memory": 0.0, "counter_strength": 0.5},
  "prefer": {"rush": 0.6}, "avoid": {"turtle": 1.0},
  "timing": {"commit": 45},
  "memory_mode": "auto"
}
```

Traits are 0 to 1 (0.5 is neutral, `memory` 0 is off). `prefer` and `avoid` take strengths from 0 to 1 for the model's options. `timing` overrides the clocks in seconds. `memory_mode` is `auto` (hard, or a memory trait above 0, may use memory), `on` or `off`. The personality leans on options through the tags the developer gave each option (`{"rush": {"aggression": 1, "risk": 0.6}}`); the Games screen stores them in the exported model.

## Use it from Blueprint

1. **Load Builtin Model** (StarterId `racing`) or **Load Model From File**. Keep the result in a variable.
2. **Create Brain**: Model, Difficulty `hard`, Seed (any whole number; use the match id for variety between matches), Personality `aggressor`. Keep the brain in a variable.
3. Whenever the bot should consider its plan (every frame is fine), call **Think** with a map of feature names to values, the match time in seconds and, when some options are not possible right now, the allowed list with **Restrict To Allowed** checked.
4. If the returned receipt is **Valid**, the plan changed: read **Option** and show **Text** if you like. **Get Current Option** always returns the plan in play.

Or add a **Jac Brain Component** to the bot, set its model, personality, difficulty and seed in the Details panel, call its **Think** node and bind **On Decision**.

## Use it from C++

```cpp
#include "JacGameBrainLibrary.h"

FString Error;
UJacModel* Model = UJacGameBrainLibrary::LoadModelFromFile(TEXT("Content/GameBrain/racing.model.json"), Error);
UJacBrain* Brain = Model ? UJacGameBrainLibrary::CreateBrain(Model, TEXT("hard"), MatchSeed, TEXT("aggressor"),
    FString(), FString(), /*bTrace*/ false, Error) : nullptr;
if (!Brain)
{
    UE_LOG(LogTemp, Error, TEXT("Game Brain: %s"), *Error);
    return;
}

TMap<FString, double> Features;
Features.Add(TEXT("gap"), Gap / 10.0);
Features.Add(TEXT("tyre"), TyreWear);
FJacReceipt Receipt = Brain->Think(Features, GetWorld()->GetTimeSeconds(), AllowedOptions, /*bRestrictToAllowed*/ true);
if (Receipt.bValid)
{
    UE_LOG(LogTemp, Display, TEXT("%s"), *Receipt.Text);  // "changes to Pit stop (rates it 61% against 48% for Push)"
}
const FString Plan = Brain->GetCurrentOption();
```

`UJacBrain`, `UJacStarterMatch`, `UJacTeam` and `UJacMatchLog` are ordinary UObjects: hold them in a `UPROPERTY` so they stay alive. The engine-free core (`Public/JacCore/JacCore.h`, namespace `jacgb`) is exported from the plugin module, so another module that lists `JacGameBrain` in its dependencies can use its plain types directly.

**Option tags.** A model that has no tags of its own (the Games screen's plain model file) can be given them when the brain is made, so personalities can lean on its options: `CreateBrainWithTags(Model, Difficulty, Seed, Personality, TEXT("{\"push\": {\"aggression\": 0.8, \"risk\": 0.9}}"), ...)`. `CreateBrain` uses the model's own tags.

**Option labels in logs.** `MatchLog->SetOptionLabel(TEXT("push"), TEXT("Push"))` records an option's readable name in the log, so a model trained on it says "opens with Push" rather than "opens with push".

## Starters, self-play, training logs and replays

```cpp
UJacStarterGame* Game = UJacGameBrainLibrary::LoadStarter(TEXT("racing"), Error);  // or a file path, or JSON
FString Record;
UJacGameBrainLibrary::PlayMatch(Game, nullptr /*sample model*/, 7,
    TEXT("[[{\"kind\":\"explorer\",\"seed\":7}],[{\"kind\":\"brain\",\"difficulty\":\"hard\",\"seed\":11,\"profile\":\"strategist\"}]]"),
    /*bRecord*/ true, /*LogEvery*/ 2, Record, Error);
UJacGameBrainLibrary::AppendTrainingLog(Record, TEXT("Saved/GameBrain/racing-selfplay.jsonl"), Error);
UJacGameBrainLibrary::WriteReplay(Record, FString(), TEXT("Saved/GameBrain/racing-s7.replay.json"), Error);  // keeps the seats
UJacGameBrainLibrary::CheckReplay(TEXT("Saved/GameBrain/racing-s7.replay.json"), Game, nullptr, Error);  // plays it again
```

Agents are `{"kind": "brain", "difficulty", "seed", "profile"}` (profile: a preset name or a profile object), `{"kind": "fixed", "option"}`, `{"kind": "random", "seed"}` or `{"kind": "explorer", "seed", "switch", "every"}` (varied plans, the best training data). The training log is one JSON line per match in the trainer's format; add the file to a project in the Games screen to train or to read the Balance report. The replay holds every tick's inputs, choices, fizzles and state, and every decision with its receipt.

To drive a starter yourself, a tick at a time (as the example actor does): **Create Starter Match**, then each tick, for each side in **Get Acting Sides** and each of its agents in order (agent 0 first), read **Observe Agent** (side, agent, the choices made so far this tick), then **Get Allowed**, let that agent's brain think, and add its pick to the choices map; when every acting side is done, call **Step** with that map of `"side:agent"` to option.

**Observe Agent** gives each agent exactly what the match runner and the app give it. In a team starter (`team_features` true and more than one agent per side, such as sports) that includes `mate_<option>` for every option: how many teammates hold it, counting this tick's choice for teammates that act before this agent and the choice submitted last tick for teammates that act after it (the match remembers each seat's last submitted choice in **Step**). In other starters it returns the same as **Observe**, which still gives the side's observations only. Use **Observe Agent** for team starters: with **Observe** alone a team's brains miss their teammates' plans and play differently from the app.

For a game with its own loop, **Create Match Log** writes the same trainer format: call **Row** whenever a team decides (team, time, option, features), then **Append To** with the winner (empty for a draw) and the match length.

## Rosters and the General

**Create Team** takes a roster (`jac-game-roster/1`), a JSON object of slot to model, and one of slot to personality (preset name or profile). Each step, pass every slot's observation (`{"slot": {"features": {...}, "allowed": [...], "can_switch": true}}`) and the resource requests; the result lists each decision with its receipt, the directive it followed (or why an order expired), overdue and skipped slots, grants and refusals. Resource amounts are counted in millionths, so 0.1 + 0.2 fits in 0.3.

## Saving and loading

- A brain: **Save State** returns JSON (plan, timers, random stream, the last 64 receipts); **Restore State** continues the match exactly where it was. Save it with your game (a `USaveGame` string property works).
- A player's memory: pass `{"matches": n, "traits": {...}}` to **Create Brain**; after a match call **Remember Match** with what the player did (each trait 0 to 1) and keep **Get Memory Json** with the player's save.
- A team: **Save State** (`jac-game-team-state/1`) is bound to its roster. Call **Set Binding** with the versions the team was built from (models, personalities, memories); a save made with other versions, or for other slots, is refused with the reason instead of loading into the wrong team.

## Tournaments (the adapter)

A packaged game can play tournament matches for Just Another Classifier. Launched with `-JacAdapter=<starter id, file or JSON>`, it plays one match of that starter: it reads one JSON object per line on stdin, answers one per line (`jac-game-adapter/1`), then exits.

The engine writes some log lines to stdout while it starts, before any plugin is loaded, and that would break a protocol of JSON lines. So pass `-JacAdapterOut=stderr`: the game then answers on stderr, and the runner sends stdout to NUL and stderr to the app with `2>&1 1>NUL` (in that order). From the moment the plugin loads, the process's own stdout and stderr also point at NUL, so later engine output cannot reach the protocol either. Keep a log file with `-abslog=<file>`.

Give the app a runner: a `.cmd` file that starts the game binary with its flags (the app starts runners with no arguments). Point it at the real binary in `<Package>/<Project>/Binaries/Win64/`, not the small launcher at the top of the package:

```bat
@echo off
"C:\Games\MyGame\Windows\MyGame\Binaries\Win64\MyGame.exe" -JacAdapter=racing -JacAdapterOut=stderr -nullrhi -unattended -NoSound -NoSplash -abslog="%TEMP%\mygame-adapter-%RANDOM%.log" 2>&1 1>NUL
```

Then, for example:

```powershell
jac games match play --args match.json --games-dir C:\GamesProjects --runner my-racing=C:\Games\my-racing.cmd
```

with `match.json` as `{"game": {"runner": "my-racing"}, "seats": [{"fixed": "push"}, {"random": 1}], "seed": 3}`. Tournament jobs (`jac games arena start`, with `--grant run` and the same `--runner`) take `{"runner": "my-racing"}` as a game in the same way; read progress with `jac games arena status` and results with `jac games arena report`. See `tools/adapter_runner_example.cmd`. A packaged game starts and answers in about one second with `-nullrhi`.

Replays the plugin writes for a built-in starter, with fixed, random or bot seats (the sample model with a preset or no personality), carry the app's replay recipe (`run`), so the Games screen can import, replay, compare and resimulate them.

## Check it: parity

The plugin replays the reference fixtures (`tests/fixtures` in the Game Brain folder: `parity.json`, `profiles.json`, `rosters.json`, `starters.json`, `sims.json`) and prints one line per fixture:

```
PARITY parity.json: 10447 checked, 0 failed
```

- In the editor: `UnrealEditor-Cmd.exe <YourProject>.uproject -run=JacParity -Fixtures="<fixtures folder>" -JacOut="<file>" -unattended -nullrhi` (exit code 0 when all passed, 1 otherwise).
- In a packaged game: `<Game>.exe -JacParity="<fixtures folder>" -JacOut="<file>" -nullrhi -unattended` writes the lines to the file and exits 0 or 1.
- From Blueprint: **Run Parity**.

## Upgrades from 1.x

- `jac-game-brain/1` model files load unchanged. Without a personality, a brain plays as in 1.x: same openings, forced changes, holds and receipt texts (the 1.x fixture `parity.json`, regenerated with the rule below, replays with 0 failures). One timing rule is new in 2.0 and applies to every brain: a better plan held only by its commitment is looked at again when the commitment ends, where 1.x waited for its next scheduled look, and times are compared with a one-billionth-second tolerance. A 1.x bot can therefore change plan up to one look earlier.
- A legacy style table (`rethink_every`, `commit`, `margin`, `opening`, `wildcard`, `temperature`, ...) still works through **Create Brain With Style**; it takes no personality.
- Brain saves from 1.x (`current`, `last_switch`, `next_think`, `rng`, `story`) restore as before. A save that names an option the new model lacks opens afresh at the next think.
- To opt in to 2.0, pass a personality (a preset is enough). Receipts then also carry `why`, `raw`, `utility`, `adjust`, `alternatives`, `profile` and `difficulty`, and **Get Last Check Json** says why the brain held.

## Errors

Every function that can fail returns null or false and an **Error** string; nothing crashes the game. Common messages:

| Message | What to do |
| --- | --- |
| `unusable model: format is not jac-game-brain/1` | The file is not a model (or a damaged export). Export it again from the Games screen. |
| `unusable model: option X needs N finite weights` | The model is incomplete. Export it again. |
| `unusable profile: prefer names X, which the model does not have` | The personality was made for another model; remove or rename that option. |
| `unknown personality 'x': use aggressor, strategist, survivor, gambler, rival, general` | Check the preset name. |
| `unknown style 'x': use easy, normal, hard or a style dict` | Difficulty must be easy, normal or hard. |
| `feature X is not a finite number (check for a division by zero)` | A feature was NaN or infinite; guard the division that produced it. Think then returns no decision and logs a warning. |
| `no options allowed` | Without a personality, an opening needs at least one allowed option. With a personality the receipt is `no_option` instead, and the game's fallback (if set) is reported. |
| `unusable roster: ...`, `incompatible save: ...` | The roster has a structural problem (named in the message), or the save belongs to another roster or binding. |
| `unusable starter: ...` | The starter specification has the named problem (unknown variable, a random draw in an observation, and so on). |
| `cannot read <path>` | The file is missing, or it was not packaged (see Import a model). |

## Clean-project smoke test

1. Create a new project from the Blank template, **C++**, no starter content, for example `C:\Temp\BrainSmoke`. Close the editor.
2. Copy `JacGameBrain` into `C:\Temp\BrainSmoke\Plugins\`.
3. Add `{ "Name": "JacGameBrain", "Enabled": true }` to the `Plugins` list in `BrainSmoke.uproject` (create the list if needed).
4. Build: `"<UE>\Engine\Build\BatchFiles\Build.bat" BrainSmokeEditor Win64 Development -Project="C:\Temp\BrainSmoke\BrainSmoke.uproject"`. It should end with `Result: Succeeded`.
5. Run the parity check: `"<UE>\Engine\Binaries\Win64\UnrealEditor-Cmd.exe" "C:\Temp\BrainSmoke\BrainSmoke.uproject" -run=JacParity -Fixtures="<Game Brain folder>\tests\fixtures" -JacOut="C:\Temp\BrainSmoke\parity.txt" -unattended -nullrhi`. The exit code is 0 and `parity.txt` shows five `PARITY` lines with `0 failed`, then `PARITY ALL PASSED`.
6. Open the project in the editor, drag **Jac Starter Example Actor** (Place Actors, search "Jac") into the level in front of the camera and press Play. The text shows the racing match tick by tick with the bots' plans; the Output Log shows each receipt under `LogJacGameBrain`. When the match ends, self-play writes `Saved/JacGameBrain/racing-selfplay.jsonl`, `racing-replay.json` and `example-summary.txt`, and the summary ends with `EXAMPLE DONE`.

## Uninstall

1. Remove the plugin's nodes, components and actors from your Blueprints and levels, and `"JacGameBrain"` from any `.Build.cs` dependency lists and C++ includes.
2. Close the editor and delete `<YourProject>/Plugins/JacGameBrain`.
3. Remove the `JacGameBrain` entry from the `Plugins` list in your `.uproject`.
4. Optionally delete `Saved/JacGameBrain` (example output) and your model and profile files under `Content`.
5. Rebuild the project.
