# Tutorial: a bot with receipts in Unreal Engine 5

You will build the tutorial race (see [README.md](README.md)) as one C++ actor: two cars, a brain that chooses the
bot's plan every second, and its receipts shown on a text in the level and in the Output Log. Then you will change the
bot's personality and difficulty, write a match log for training, and swap in a model you trained yourself.

The finished code is in `unreal/examples/TutorialBot/`. Compare with it whenever your result differs.

## What you will build

- A **Tutorial Race Actor** you drag into any level. When you press Play, it races two cars in one-second ticks.
- A text in the level shows the race, the last four receipts, such as `t=12 changes to Defend (rates it 59% against
  49% for Push)`, and why the bot kept its plan when it did not change.
- The Output Log shows a `RECEIPT` line for every decision and a `RESULT` line for every race.
- Every finished race is added to a match log, `Saved/GameBrain/tutorial-race.jsonl`.
- A command-line mode plays hundreds of races without a window, for training logs.

## Before you start

- Unreal Engine 5.9 (the plugin was built and checked with 5.9.0; other 5.x versions should work).
- Visual Studio 2022 with the "Game development with C++" workload, so Unreal can build C++ projects.
- This repository, downloaded or cloned from https://github.com/JustAnotherShawn/game-brain-runtime. You need the
  folders `unreal/JacGameBrain/`, `unreal/examples/TutorialBot/` and `starters/models/`.
- No Just Another Classifier app or account until step 8. The first build of the plugin takes a few minutes.

## 1. Make a blank C++ project and add the plugin

1. In the Unreal Project Browser choose **Games**, then **Blank**. Under Project Defaults choose **C++** and no
   starter content. Name it `RaceTutorial` (any name works; this tutorial uses `RaceTutorial` below) and create it.
2. Close the editor and Visual Studio once the project has opened.
3. Create a `Plugins` folder in the project folder, next to `RaceTutorial.uproject`, and copy `unreal/JacGameBrain`
   into it, so that you have `Plugins/JacGameBrain/JacGameBrain.uplugin`.
4. Open `RaceTutorial.uproject` in a text editor and add the plugin to its `Plugins` list (create the list if it is
   not there):

   ```json
   "Plugins": [
       { "Name": "JacGameBrain", "Enabled": true }
   ]
   ```

5. Open `Source/RaceTutorial/RaceTutorial.Build.cs` and add `"JacGameBrain"` and `"Json"` to the module's
   dependencies, for example:

   ```csharp
   PublicDependencyModuleNames.AddRange(new string[] { "Core", "CoreUObject", "Engine", "InputCore", "EnhancedInput", "JacGameBrain", "Json" });
   ```

   `JacGameBrain` is the brain; `Json` is Unreal's own JSON module, which the actor uses to read the model file and
   the brain's "why it held" notes.

## 2. Add the sample model

Create the folder `Content/GameBrain` in your project and copy `starters/models/racing.json` from this repository into
it as `racing.model.json`.

That file is the racing starter's sample model in the `jac-game-brain/2` envelope: the model itself, plus where it
came from and its option tags. Its options are `cruise`, `defend`, `overtake`, `pit` and `push`; its features are
`gap`, `leading`, `speed`, `time`, `tyre` and `wet`.

Model files are plain JSON, not Unreal assets, so tell the packager to include the folder: **Edit > Project Settings >
Packaging > Additional Non-Asset Directories to Package**, add `GameBrain`. (You can also add
`+DirectoriesToAlwaysStageAsUFS=(Path="GameBrain")` under `[/Script/UnrealEd.ProjectPackagingSettings]` in
`Config/DefaultGame.ini`.) Paths such as `Content/GameBrain/racing.model.json` are relative to the project folder and
work in the editor and in a packaged game.

## 3. The race actor

Copy `TutorialRaceActor.h` and `TutorialRaceActor.cpp` from `unreal/examples/TutorialBot/` into
`Source/RaceTutorial/`. (Or use **Tools > New C++ Class > Actor**, name it `TutorialRaceActor`, and replace both
generated files with these. The example class has no `RACETUTORIAL_API` export macro; it does not need one, so the
files compile in any game module unchanged.)

Read the `.cpp` from the top. The race is your game, written as ordinary game code:

- `FCar` holds a car's `Progress`, `Speed`, `Tyre` and the `Option` it plays.
- `StepRace()` runs one second: it asks the brain for the bot's plan, picks the rival's plan by simple rules, writes
  log rows every two seconds, then drives both cars. Push adds speed and wears tires (and slides in the rain), cruise
  settles at a steady speed, defend and overtake trade speed against tire wear, and pit fits new tires at a cost of
  0.06 progress.
- `WetAt(T)` makes it rain from tick 12 to tick 19.
- The race ends when a car reaches 1.0 or after 36 ticks, and `FinishRace()` prints the result.

## 4. The brain and its receipts on screen

These are the parts that use the plugin.

**Load the model** (`LoadModel`). `UJacGameBrainLibrary::LoadModelFromString` reads a plain `jac-game-brain/1` model
or the `jac-game-brain/2` envelope. A model can carry **tags**, your own reading of each option as aggressive or risky,
which personalities lean on. The sample model carries them; a plain model downloaded from the Games screen does not,
so the actor keeps them in code (`OptionTags`) and adds them when the file has none.

**Create a brain for each race** (`StartRace`):

```cpp
Brain = UJacGameBrainLibrary::CreateBrain(Model, Difficulty, RaceSeed, RaceProfile, FString(), TEXT("cruise"), false, Error);
```

The arguments are the model, the difficulty (`easy`, `normal` or `hard`), the seed, the personality (a preset name),
the player's memory (empty here), the fallback option (the safe plan to report when nothing is allowed) and whether to
keep every receipt. A brain is a `UObject`: keep it in a `UPROPERTY` so it stays alive.

**Give it features and the allowed options, then think** (top of `StepRace`):

```cpp
const TMap<FString, double> BotSees = Features(Bot.Progress, Rival.Progress, Bot.Speed, Bot.Tyre, T);
TArray<FString> Allowed = {TEXT("cruise"), TEXT("push")};
Allowed.Add(Bot.Progress >= Rival.Progress ? TEXT("defend") : TEXT("overtake"));
if (Bot.Tyre < 0.6)
{
    Allowed.Add(TEXT("pit"));
}
const FJacReceipt R = Brain->Think(BotSees, T, Allowed, true);
```

`Features` builds the six numbers the model knows by name: `gap` (bot progress minus rival progress), `speed`,
`tyre`, `wet`, `time` (tick / 36) and `leading` (1 when the bot is level or ahead). `Think` takes the features, the
match time in seconds, the allowed options and `true` to keep to that list. Call it as often as you like: it reads
the race again only when its clock says so.

**Read the receipt.** When `R.bValid` is true, the plan changed (or the bot opened): `R.Text` is the sentence,
`R.Option` the new plan and `R.Kind` the kind of decision (`open`, `switch`, `forced`). When it is not valid, the bot
kept its plan, and `Brain->GetLastCheckJson()` says why in its `why` field (`waiting`, `current_is_best`,
`margin_not_met`, `commitment_lock`). `Brain->GetCurrentOption()` is always the plan in play, and your game carries it
out: here, `Bot.Option = Brain->GetCurrentOption()`.

**Show it.** The actor's root is a `UTextRenderComponent` (`Board`). `ShowBoard()` writes the time, both cars, the
last four receipts and the latest "keeps its plan" reason to it after every tick, and `UE_LOG` writes each receipt to
the Output Log under `LogTutorialRace`.

## 5. Run it

1. Double-click `RaceTutorial.uproject`. Unreal asks to rebuild the missing modules; answer **Yes**. (From a terminal:
   `"<UE>\Engine\Build\BatchFiles\Build.bat" RaceTutorialEditor Win64 Development -Project="<path>\RaceTutorial.uproject"`.)
2. In **Place Actors**, search for `Tutorial Race Actor` and drag it into the level in front of the camera. Rotate it
   (yaw) until the text faces you.
3. Press **Play**. The text updates once a second, and the race takes about half a minute.

The Output Log (**Window > Output Log**, filter on `LogTutorialRace`) shows exactly:

```text
LogTutorialRace: Display: RECEIPT t=0 opens with Push (rates its chances at 38%)
LogTutorialRace: Display: RECEIPT t=18 changes to Overtake (rates it 35% against 30% for Push)
LogTutorialRace: Display: RECEIPT t=21 changes to Push (rates it 42% against 30% for Overtake)
LogTutorialRace: Display: RESULT seed=1 winner=rival length=27 bot=1.017 rival=1.022
```

These are the same decisions the race makes in Godot, Roblox and Unity: the same model, personality, difficulty, seed
and features give the same choices in every runtime. Between the receipts, the text shows why the Aggressor kept
pushing, for example `keeps its plan: current_is_best`.

Set **Seconds Per Tick** in the Details panel to 0.25 for a faster race.

## 6. Change the personality and the difficulty

Select the actor and change **Personality** and **Difficulty** in the Details panel (category Tutorial Race), then
press Play again.

Personality `survivor`, difficulty `normal`: the bot plays safe and cruises the whole race.

```text
RECEIPT t=0 opens with Cruise (rates its chances at 43%)
RESULT seed=1 winner=rival length=29 bot=0.989 rival=1.009
```

Personality `rival`, difficulty `hard`: the bot defends through the rain, then pushes for the line, and wins.

```text
RECEIPT t=0 opens with Overtake (rates its chances at 56%)
RECEIPT t=4 changes to Push: Overtake is not available now (rates Push at 55%)
RECEIPT t=12 changes to Defend (rates it 59% against 49% for Push)
RECEIPT t=19 changes to Cruise (rates it 58% against 56% for Defend)
RECEIPT t=22 changes to Push (rates it 58% against 47% for Cruise)
RESULT seed=1 winner=bot length=26 bot=1.032 rival=0.943
```

Note the `t=4` receipt: once the bot is ahead, `overtake` leaves the allowed list, so the brain changes at once and
says why. The model's estimates never change with the personality; the personality only leans on the options through
their tags, and the difficulty sets how often the bot looks again and how long it keeps a plan. Change **Seed** for a
different but repeatable race.

The six presets are `aggressor`, `strategist`, `survivor`, `gambler`, `rival` and `general`. To make your own, get a
preset as JSON with `UJacGameBrainLibrary::GetPersonalityPreset`, edit it (see `unreal/README.md`) and pass the JSON
text as the personality.

## 7. Write a match log for training

The actor already writes one. In `StartRace` it creates a log with the match id `tutorial-race-s<seed>` and tags the
bot's side with its personality and difficulty (for the Balance report):

```cpp
Log = UJacGameBrainLibrary::CreateMatchLog(FString::Printf(TEXT("tutorial-race-s%lld"), RaceSeed), {TEXT("bot"), TEXT("rival")});
Log->SetTeamTags(TEXT("bot"), BotTags, Error);
```

Every two seconds `StepRace` adds a row for each car: the time, the option it plays from now on and the features it
saw (the rival's features are from its own point of view). `FinishRace` appends the race as one line:

```cpp
Log->AppendTo(LogFile, Winner, T, Error);   // Winner: "bot", "rival", or empty for a draw
```

One race is not enough to train on. Play 300 races without a window, with a different personality each race (varied
play makes better training data), using the editor in game mode. Save the level first (for example as
`/Game/Maps/Race`), close the editor, then run:

```powershell
& "<UE>\Engine\Binaries\Win64\UnrealEditor-Cmd.exe" "<path>\RaceTutorial.uproject" /Game/Maps/Race -game -nullrhi -unattended -TutorialRaces=300 -TutorialVary -TutorialLog="C:\Temp\tutorial-300.jsonl" -TutorialQuit
```

It takes a few seconds and writes 300 lines. If you have Just Another Classifier installed, you can check the file
from a terminal before training (the file name is given inside the folder):

```powershell
jac games validate --games-dir C:\Temp --logs tutorial-300.jsonl --json
```

It reports `"valid":true` with 300 matches, 8,316 rows and the five options.

The example's log has no option labels, so a model trained only on these logs names its options by id: `opens with
push` instead of `opens with Push`. The decisions are the same. To record readable names, call
`Log->SetOptionLabel(TEXT("push"), TEXT("Push"))` for each option before the race ends.

## 8. Use your own trained model

1. In Just Another Classifier, open **Games**. Under **1. Match logs**, add `tutorial-300.jsonl`.
2. With only 300 practice races, open the advanced settings and set **Fewest decisions per option** to 40, or the
   rarely played `pit` is left out. Select **Train model** and read how it did.
3. Under **4. Use it in your game**, select **Model (.json)**. (Downloading a trained model needs an active trial or
   subscription; training and the report are free.) In a Games project, the **Engines** tab can instead make a
   complete Unreal package, whose model files are `jac-game-brain/2` envelopes with your project's option tags.
4. Copy the file to `Content/GameBrain/`, for example as `my-race.model.json`, and set the actor's **Model File** to
   `Content/GameBrain/my-race.model.json`.

Nothing else changes: your log used the same option ids and feature names, and the downloaded model has no tags, so
the actor adds the ones in `OptionTags`. A trained model can make quite different choices from the sample. One
trained on 300 tutorial races, with personality `aggressor` and difficulty `normal`, printed:

```text
RECEIPT t=0 opens with overtake (rates its chances at 68%)
RECEIPT t=4 changes to push: overtake is not available now (rates push at 69%)
RECEIPT t=12 changes to defend (rates it 90% against 58% for push)
RECEIPT t=20 changes to push (rates it 71% against 81% for defend)
RESULT seed=1 winner=bot length=25 bot=1.018 rival=0.910
```

The last receipt switches to the option the model rates lower: the Aggressor's lean toward aggressive options
outweighs the gap once the rain stops. The text always shows the model's own estimates, so you can see when the
personality made the call. Your numbers will differ with your own logs.

Before you package, check that `GameBrain` is in Additional Non-Asset Directories to Package (step 2). A model that
was not packaged fails with `cannot read the model ...` in the log.

## 9. Run it without a window

The same flags work in a packaged game, which is how you can check a build on a server or in a test script. Package
the project (**Platforms > Windows > Package Project**), then run the game binary inside the package (not the small
launcher at the top of the package folder):

```powershell
& "<Package>\Windows\RaceTutorial\Binaries\Win64\RaceTutorial.exe" -TutorialRaces=1 -TutorialQuit -nullrhi -unattended -NoSound -abslog="C:\Temp\race.log"
```

It exits with code 0, and `race.log` holds the four `LogTutorialRace` lines from step 5. Add `-TutorialProfile=rival
-TutorialDifficulty=hard` for the lines in step 6, or `-TutorialModel=<path>` for another model. The packaged game
starts the default map, so make the race level the Game Default Map (**Project Settings > Maps & Modes**).

| Flag | What it does |
| --- | --- |
| `-TutorialRaces=N` | Plays N races (seeds Seed to Seed + N - 1) without waiting |
| `-TutorialVary` | A different personality each race, by seed |
| `-TutorialProfile=`, `-TutorialDifficulty=`, `-TutorialSeed=` | Override the Details panel |
| `-TutorialModel=`, `-TutorialLog=` | Another model file, another log file |
| `-TutorialQuit` | Leaves the game when done (exit code 1 if something failed) |

## Where next

- **Your own game.** Replace the race with your game's state, choose your options and features, keep the same three
  calls (`CreateBrain`, `Think`, the match log), and train on your own logs.
- **Blueprint.** Every call used here is also a Blueprint node under **Game Brain**: Load Model From File, Create
  Brain, Think, Create Match Log, Row and Append To. A **Jac Brain Component** on a bot does the same from the Details
  panel.
- **Teams and the General, starter games, replays and saves:** `unreal/README.md`.
- **Tournaments:** [your-own-game-in-tournaments.md](your-own-game-in-tournaments.md) lets the app's arena play your
  game, and the plugin's `-JacAdapter` mode plays any starter for it.

## Troubleshooting

| What you see | Fix |
| --- | --- |
| `Cannot open include file: 'JacGameBrainObjects.h'` | Add `"JacGameBrain"` to the module's `.Build.cs` and check the plugin is enabled in the `.uproject`. |
| `Cannot open include file: 'Dom/JsonObject.h'` | Add `"Json"` to the module's `.Build.cs`. |
| `cannot read the model ...` in the Output Log | The model file is not at the path in **Model File** (relative to the project folder), or it was not packaged. |
| `unusable model: ...` | The file is not a model, or it was damaged. Download it again. |
| `unknown personality 'x'` | Use a preset name in lower case: aggressor, strategist, survivor, gambler, rival or general. |
| `unknown style 'x'` | Difficulty must be easy, normal or hard, in lower case. |
| The text is mirrored or edge-on | Rotate the actor (yaw) so the text faces the camera. |
| Your receipts differ from step 5 | Compare `StepRace` with the example: the order of the steps, rain from tick 12 to 19, and the rival's start at 0.02 all matter. |
| Nothing happens with `-TutorialRaces` | The level you started does not contain the actor. Name the map on the command line, or set it as the Game Default Map. |
