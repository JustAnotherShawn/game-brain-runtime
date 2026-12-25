# Tutorial race for Unreal Engine

The finished example from [docs/tutorials/unreal.md](../../../docs/tutorials/unreal.md): a tiny two-car race in which a
brain from the Game Brain plugin chooses the bot's plan every second and the actor shows each receipt on a text
render in the level.

| File | What it is |
| --- | --- |
| `TutorialRaceActor.h`, `TutorialRaceActor.cpp` | The actor: the race, the brain, the receipts on screen, the match log and a batch mode for runs without a window |

## Use it

1. Copy both files into your game module's source folder, for example `Source/MyGame/`. The class has no export macro,
   so it compiles in any module as it is.
2. Add `"JacGameBrain"` and `"Json"` to the dependency list in `Source/MyGame/MyGame.Build.cs`.
3. Copy `starters/models/racing.json` from this repository to `Content/GameBrain/racing.model.json` in your project.
4. Build, open the editor, drag **Tutorial Race Actor** into the level and press Play.

The Details panel sets the model file, personality, difficulty, seed, seconds per tick and the match log file.

## Command line

In a packaged game, or the editor with `-game`, these flags play races at once and write the log:

| Flag | What it does |
| --- | --- |
| `-TutorialRaces=N` | Plays N races (seeds Seed to Seed + N - 1) without waiting, then stops |
| `-TutorialVary` | Gives each race a different personality (aggressor, strategist, survivor, gambler, rival, general, by seed) |
| `-TutorialProfile=NAME`, `-TutorialDifficulty=NAME`, `-TutorialSeed=N` | Override the Details panel |
| `-TutorialModel=PATH`, `-TutorialLog=PATH` | Another model file, another match log (relative to the project folder, or full paths) |
| `-TutorialQuit` | Leaves the game when the races are done (exit code 0, or 1 when something failed) |

Each decision is written to the log as `RECEIPT t=<t> <text>` and each race as `RESULT seed=... winner=...`, under the
log category `LogTutorialRace`.
