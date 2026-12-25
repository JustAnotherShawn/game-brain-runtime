# Tutorial bot (Unity)

The finished example for [docs/tutorials/unity.md](../../../docs/tutorials/unity.md): a tiny two-car race in plain C#,
with a Game Brain from Just Another Classifier choosing the bot car's option every tick and the receipts shown on
screen.

| File | What it is |
| --- | --- |
| `TwoCarRace.cs` | The game: two cars, rain from tick 12 to tick 19, the features, the allowed options, the rival's rules and the match log. Plain C#, so it also runs with no scene. |
| `TutorialBot.cs` | A MonoBehaviour that plays the race in real time and draws the cars, the plan, the last check and the receipts with OnGUI. In batch mode it plays races without a window. |

## Use it

1. Install the package `com.neuraframe.jac-game-brain` (see `unity/README.md`).
2. Copy this folder into your project's `Assets/`, and copy `starters/models/racing.json` next to the scripts.
3. Create an empty GameObject, add the **Tutorial Bot** component, drag `racing.json` into **Model** and press Play.

Change **Personality** (aggressor, strategist, survivor, gambler, rival, general), **Difficulty** (easy, normal,
hard) and **Seed** in the Inspector. Each finished race is added to
`Application.persistentDataPath/TutorialBot/tutorial-races.jsonl`.

## Batch mode

A Windows player built with the scene understands:

```text
TutorialRace.exe -batchmode -nographics -logFile races.log -tutorialRaces <n> [-tutorialSeed <first seed>]
    [-tutorialProfile <personality>] [-tutorialDifficulty <difficulty>] [-tutorialVary]
    [-tutorialLog <match log .jsonl>] [-tutorialModel <model .json>]
```

`-tutorialVary` gives each race a different personality (the six presets in turn, by seed), which makes better
training data. The player prints one `RECEIPT t=<t> <text>` line per decision and one `RESULT` line per race to the
log file, then quits (exit code 0, or 1 with a `TUTORIAL FAILED` line).
