# Tutorial: a bot that explains its decisions, in Unity

You will build a tiny two-car race in plain C# and give one car a Game Brain from Just Another Classifier. Every
second the brain chooses the car's option (push, cruise, defend, overtake or pit) and shows its receipt on screen.
Then you will switch personality and difficulty, write a match log for training, and swap in a model you trained
yourself.

Read [the tutorials overview](README.md) first if the words option, feature, model, receipt, personality or
difficulty are new to you. It takes about two minutes.

## What you will build

- `Assets/TutorialBot/TwoCarRace.cs`: the game. Plain C#, no scene needed.
- `Assets/TutorialBot/TutorialBot.cs`: a component that plays the race in real time and draws the cars, the bot's
  plan, why it last held its plan, and every receipt.
- `Assets/TutorialBot/racing.json`: the racing starter's free sample model.
- A scene with one GameObject that holds the component.

The finished files are in `unity/examples/TutorialBot/` in the
[game-brain-runtime repository](https://github.com/JustAnotherShawn/game-brain-runtime). Compare with them whenever
something does not match.

## Before you start

- Unity 6 (tested with 6000.7.1f1; the package targets 2021.3 or later).
- A copy of the repository: download it as a ZIP from GitHub and unzip it, or clone it. You need the folders
  `unity/com.neuraframe.jac-game-brain`, `unity/examples/TutorialBot` and `starters/models`.
- No account, app or internet connection is needed until step 8.

## 1. Make a blank project and install the package

1. In Unity Hub, create a new project with any 3D template, for example `BrainTutorial`.
2. Open **Window > Package Manager**, click **+**, choose **Install package from disk...** and pick
   `unity/com.neuraframe.jac-game-brain/package.json` from your copy of the repository.

   Or choose **Install package from git URL...** and enter:

   ```text
   https://github.com/JustAnotherShawn/game-brain-runtime.git?path=/unity/com.neuraframe.jac-game-brain
   ```

3. Wait for compilation. The Console shows no errors, and the Package Manager lists **Just Another Classifier Game
   Brain** 2.0.0.

Your scripts can now use `using NeuraFrame.JacGameBrain;`. The package's assemblies are referenced automatically.

## 2. Add the sample model

1. In the Project window, create the folder `Assets/TutorialBot`.
2. Copy `starters/models/racing.json` from the repository into it.

Unity imports any `.json` file as a TextAsset. This file is a `jac-game-brain/2` envelope: the model itself, plus
where it came from. It was trained on 2,000 matches of the racing starter, whose features and options are the same as
the race you are about to write: `gap`, `speed`, `tyre`, `wet`, `time` and `leading`, and `push`, `cruise`, `defend`,
`overtake` and `pit`.

## 3. Write the race

Create `Assets/TutorialBot/TwoCarRace.cs` and copy in the complete file from `unity/examples/TutorialBot/`. It is
ordinary game code. The parts that matter for the brain are these.

**The features** are what one car can see, by the names the model uses:

```csharp
public static Dictionary<string, double> Features(Car me, Car other, int t)
{
    return new Dictionary<string, double>
    {
        { "gap", me.Progress - other.Progress },
        { "speed", me.Speed },
        { "tyre", me.Tyre },
        { "wet", WetAt(t) },
        { "time", t / (double)Length },
        { "leading", me.Progress >= other.Progress ? 1.0 : 0.0 },
    };
}
```

**The allowed options** are the ones that make sense right now: defend only while leading, overtake only while
behind, and pit only on worn tires.

```csharp
public static List<string> Allowed(Car me, Car other)
{
    var allowed = new List<string> { "cruise", "push" };
    allowed.Add(me.Progress >= other.Progress ? "defend" : "overtake");
    if (me.Tyre < 0.6) allowed.Add("pit");
    return allowed;
}
```

**The tags** are your own reading of each option, from -1 to 1. Personalities lean on them, so an aggressive bot
favors `push` and `overtake` and a careful one favors `cruise`. They are kept in code, so they work with any model,
including one that carries no tags of its own:

```csharp
tags["push"] = Tag(0.8, 0.9);        // aggression, risk
tags["cruise"] = Tag(-0.3, -0.7);
tags["defend"] = Tag(-0.4, -0.3);
tags["overtake"] = Tag(1.0, 0.6);
tags["pit"] = Tag(-0.8, -0.5);
```

`Drive` carries out an option (speed, tire wear, progress), and `RivalChoice` drives the other car with simple rules.
Your own game would have its own versions of all of these.

## 4. Add the brain and show its receipts

The brain is made once per race, in the `TwoCarRace` constructor:

```csharp
Brain = new Brain(model, difficulty, seed, profile: NeuraFrame.JacGameBrain.Personality.Preset(personality),
    tags: Tags(), fallback: "cruise");
```

- `model` is the model object loaded from the file (`JacModel.FromJson(text).Model`).
- `difficulty` is `"easy"`, `"normal"` or `"hard"`, and `personality` is one of the six preset names.
- `seed` makes the race repeatable. The same seed gives the same decisions.
- `fallback` is your safe option for a moment when nothing is allowed.

Each tick asks the brain, then plays its choice:

```csharp
public Receipt Tick()
{
    Receipt receipt = Brain.Think(Features(Bot, Rival, T), T, Allowed(Bot, Rival));
    Bot.Option = Brain.Current;
    Rival.Option = RivalChoice(Rival, Bot, T, Seed);
    // ... log rows, Drive both cars, move the clock on ...
    return receipt;
}
```

`Think` returns a receipt only when the bot opens or changes plan, and null otherwise. You can call it every frame;
it looks again only when its clock allows. `Brain.Current` is always the plan in play, and `Brain.LastCheck` says why
the brain kept it (for example `current_is_best`, `margin_not_met` or `commitment_lock`).

Now create `Assets/TutorialBot/TutorialBot.cs` and copy in the complete file from `unity/examples/TutorialBot/`. It
has Inspector fields for the model, personality, difficulty and seed, plays one tick per `tickSeconds`, and draws the
race with OnGUI. The receipt part is short:

```csharp
Receipt r = race.Tick();
if (r != null)
{
    receipts.Add(TwoCarRace.ReceiptLine(r));   // "RECEIPT t=12 changes to Defend (...)"
    Debug.Log(TwoCarRace.ReceiptLine(r));
}
```

and `OnGUI` lists the last eight receipts, plus `race.Brain.LastCheck.GetString("why", "")`.

Then make the scene:

1. **File > New Scene** (pick a basic template), and save it as `Assets/TutorialBot/TutorialRace.unity`.
2. **GameObject > Create Empty**, and name it `Tutorial Bot`.
3. In the Inspector, **Add Component > Tutorial Bot**.
4. Drag `Assets/TutorialBot/racing.json` into the **Model** field. Leave Personality `aggressor`, Difficulty
   `normal`, Seed `1` and Tick Seconds `1`.

## 5. Run it

Press Play. The two cars move across the screen, the bot's plan and its last check update every second, and the
receipts appear as the bot decides. The race takes 27 seconds. The Console and the screen show exactly:

```text
RECEIPT t=0 opens with Push (rates its chances at 38%)
RECEIPT t=18 changes to Overtake (rates it 35% against 30% for Push)
RECEIPT t=21 changes to Push (rates it 42% against 30% for Overtake)
RESULT seed=1 winner=rival length=27 bot=1.017 rival=1.022
```

Read the receipts: the aggressor opens with Push, holds it through the rain (its last check reads
`current_is_best`), changes to Overtake when it falls behind late in the race, and goes back to Push. It loses by a
whisker. **Race again** plays the next seed.

## 6. Switch personality and difficulty

Stop the game, change the fields on the Tutorial Bot component and press Play again. The model does not change; only
how the bot uses it.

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

The race already writes one. Every two seconds `Tick` adds a row for each car (its option and features), and the
finished race is appended to a file, one JSON line per race:

```csharp
log = new JacMatchLog("tutorial-race-s" + seed, new[] { "bot", "rival" });
log.SetTags("bot", new Dictionary<string, object> { { "personality", personality }, { "difficulty", difficulty } });
log.Labels["pit"] = "Pit stop";                       // readable names for the trained model
// every two seconds:
log.Row("bot", T, Bot.Option, Features(Bot, Rival, T));
log.Row("rival", T, Rival.Option, Features(Rival, Bot, T));
// at the finish (winner is "bot", "rival", or null for a draw):
log.AppendTo(path, Winner, T);
```

The component writes to `Application.persistentDataPath/TutorialBot/tutorial-races.jsonl` and prints the full path
in the Console. On Windows that is under `%USERPROFILE%\AppData\LocalLow\<company>\<product>\`.

One race is not enough to train on. Play 300 races without a window, with a different personality each race
(varied play makes better training data):

1. **File > Build Profiles**, choose **Windows**, click **Add Open Scenes** with `TutorialRace.unity` open, and
   build to a folder, for example `Build/TutorialRace.exe`.
2. In PowerShell, in the build folder, run:

   ```powershell
   .\TutorialRace.exe -batchmode -nographics -logFile races.log -tutorialRaces 300 -tutorialVary -tutorialLog tutorial-races.jsonl
   ```

It takes a few seconds and writes `tutorial-races.jsonl` next to the player (a relative path is read from the
folder you run it in). `races.log` holds every receipt and a `RESULT` line per race.

Optional: if Just Another Classifier is installed, check the file from the same folder:

```powershell
jac games validate --games-dir . --logs tutorial-races.jsonl --json
```

It reports `"valid":true` with 300 matches and 8,316 rows. The `personality` tag on the bot's side lets the Balance
report in the Games screen compare how each personality did.

## 8. Use your own trained model

1. Open Just Another Classifier and go to **Games**. Under **1. Match logs**, add `tutorial-races.jsonl`.
2. Under **3. Train**, open the advanced settings and set **Fewest decisions per option** to 40 (with only 300
   practice races, `pit` has few rows), then select **Train model**. Read how it did.
3. Under **4. Use it in your game**, select **Model (.json)**. Downloading a trained model needs an active trial or
   subscription.
4. Copy the downloaded `game-brain-model.json` into `Assets/TutorialBot/` and drag it into the **Model** field
   instead of `racing.json`. Press Play.

That is the only change. The file is a plain `jac-game-brain/1` model, which `JacModel.FromJson` reads just like the
sample's `jac-game-brain/2` envelope (a package made in the **Engines** tab of a Games project holds the envelope
form). It carries no option tags, which is why this tutorial keeps the tags in code. Your receipts now come from
your model, so they differ from the ones above. As long as your log used the same option ids and feature names, no
other code changes.

## 9. Run it without a window

The player from step 7 also checks any setting without opening a window, which is handy on a build machine:

```powershell
.\TutorialRace.exe -batchmode -nographics -logFile check.log -tutorialRaces 1
.\TutorialRace.exe -batchmode -nographics -logFile check.log -tutorialRaces 1 -tutorialProfile rival -tutorialDifficulty hard
.\TutorialRace.exe -batchmode -nographics -logFile check.log -tutorialRaces 1 -tutorialModel game-brain-model.json
```

`check.log` contains the same `RECEIPT` and `RESULT` lines as steps 5 and 6. Other flags: `-tutorialSeed <n>` sets
the first seed and `-tutorialDifficulty <name>` the difficulty. The player exits with code 0, or 1 after a
`TUTORIAL FAILED` line that names the problem.

## Where next

- Feed the brain from your own game: build the features from your game state, pass the allowed options, and carry
  out `brain.Current`. Use one brain per decision a bot makes.
- The **Game Brain Agent** component (`JacBrainAgent`) runs a brain from the Inspector with an `IJacFeatureSource`
  you write. See `unity/README.md`.
- Teams with a General, the seven starter games, self-play, replays and saves are in `unity/README.md`. The **Starter
  Arena** sample (Package Manager, Samples) plays all seven starters.
- Let the arena in Just Another Classifier play your game: see
  [your-own-game-in-tournaments.md](your-own-game-in-tournaments.md).

## Troubleshooting

| What you see | Fix |
| --- | --- |
| `The type or namespace name 'NeuraFrame' could not be found` | The package is not installed. Repeat step 1 and wait for compilation. |
| `assign a model file to the Model field of the Tutorial Bot component` | Drag `racing.json` (or your model) into **Model**. |
| `unusable model: format is not jac-game-brain/1` | The file is not a model. Use `starters/models/racing.json` or the app's **Model (.json)**. |
| `unknown style 'Normal': use easy, normal, hard or a style dict` | Difficulty names are lower case. |
| `unknown personality ...` | Use aggressor, strategist, survivor, gambler, rival or general. |
| `feature x is not a finite number (check for a division by zero)` | One of your features divided by zero. Guard the division. |
| Receipts differ from step 5 | Compare your `TwoCarRace.cs` with the example: the order of the features, the rain ticks (12 to 19) and the rival's start (0.02) all matter. |
| The batch player prints nothing | Run it from PowerShell with `-logFile` and read the log file; the receipts are in the log, not the console. |
