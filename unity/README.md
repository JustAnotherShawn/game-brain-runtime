# Just Another Classifier Game Brain for Unity

`com.neuraframe.jac-game-brain` is the Unity runtime of the Game Brain from Just Another Classifier: a small,
explainable decision layer for game AI. Your game keeps doing the work (moving units, steering cars, playing cards);
the brain only picks which plan to follow and keeps a receipt for every choice, so you can always see why a bot did
what it did.

The package is a faithful port of the reference runtime. It replays the five reference fixtures (brain, personalities,
rosters, starter games and the match runner) with no differences, so a model trained in Just Another Classifier makes
the same decisions in Unity as everywhere else. Gameplay never needs the Windows app or any online service.

Package version 2.0.0 (Game Brain 2.0), shipped with Just Another Classifier 0.1.11. Tested with Unity 6000.7.1f1;
the code targets Unity 2021.3 or later.

## Contents

| Folder | What it holds |
| --- | --- |
| `Runtime/Core` | Plain C# with no engine dependency (it also runs in a dedicated server or a console tool): `Rng`, `Memory`, model loading (`JacModel`), `Brain` (plain and personality mode, receipts), `Personality` (presets, checks), `Team` (rosters and the General), `StarterMatch` (portable starter games), `Sim` (match runner), `SelfPlay`, `JacMatchLog` (training logs), `JacReplay` (replays), `JacAdapter` (tournament protocol), `Parity` (fixture runner) and `Json` (reader and writer). |
| `Runtime/Unity` | `JacBrainAgent` (a component that runs one brain), `JacAssets` (loading from TextAssets, StreamingAssets or Resources, saves) and `JacCommandLine` (headless player modes). |
| `Editor` | Menu items: **Tools > Just Another Classifier > Run Parity Fixtures...** and **Assets > Just Another Classifier > Check Game Brain File**. |
| `Tests/Editor` | EditMode tests: the five parity fixtures plus JSON, brain, roster, starter, adapter and self-play checks. |
| `Samples~/StarterArena` | A playable scene: the racing starter (or any of the seven starters) with bots, receipts, human control of seat 0, and self-play that writes a training log and a replay. |
| `Tools~` | `jac-unity-adapter.ps1` and `adapter-runner.cmd`, for running a player build as a tournament adapter. |

## Setup

### Install from disk

1. Copy the `com.neuraframe.jac-game-brain` folder somewhere stable (or keep it where it is).
2. In Unity, open **Window > Package Manager**, click **+**, choose **Install package from disk...** and pick
   `com.neuraframe.jac-game-brain/package.json`.

Or add it to `Packages/manifest.json` yourself:

```json
"com.neuraframe.jac-game-brain": "file:C:/path/to/com.neuraframe.jac-game-brain"
```

### Install from a git URL

If the package lives in a git repository, use **+ > Install package from git URL...** with the folder as the path, for
example `https://example.com/your/repo.git?path=/unity/com.neuraframe.jac-game-brain`.

### Packages exported by Just Another Classifier

A Unity package exported from the Games screen holds this runtime plus your data under
`Assets/StreamingAssets/JacGameBrain/` (`models/`, `profiles/`, `rosters/`, `games/`). Install the runtime as above
and copy `Assets/` into your project. `JacAssets.TryLoadStarter` and the paths below read that layout directly.

The package depends only on two built-in modules (IMGUI and ScreenCapture, used by the sample). It uses no
third-party code: the JSON reader and writer are part of the package.

## Import the sample

In the Package Manager, select **Just Another Classifier Game Brain**, open **Samples** and click **Import** next to
**Starter Arena**. Open `Assets/Samples/Just Another Classifier Game Brain/2.0.0/Starter Arena/StarterArena.unity`
and press Play.

- Pick a starter with the buttons at the top (racing, strategy, rpg, sports, survival, trading, cards).
- Tick **You drive seat 0** to play against the bots; your choice stays until you change it.
- The **Receipts** panel shows every decision a bot made and why.
- **Self-play 20 bot matches** writes `selfplay/<game>-selfplay.jsonl` (training log) and
  `selfplay/<game>-s<seed>.replay.json` (replay) under `Application.persistentDataPath/JacGameBrain/`. Replays this runtime writes open in Just Another Classifier for reading and notes (`replay.import`). To compare or replay that match in the app, play it there with the same game, seed and seats.
- Every match you watch or play is also appended to `arena-matches.jsonl` in the same folder.

The starters and their sample models are in the sample's `Resources/JacGameBrain/` folder.

## Choosing a model and a personality

A model is a `jac-game-brain/1` JSON file, or the `jac-game-brain/2` file the app writes (`{format, model,
provenance}`; the option tags in `provenance.tags` are picked up). Import it as a TextAsset (any `.json` file) or keep
it under StreamingAssets.

A personality changes how a bot uses the model, never the model's estimates. Six presets come with the package:

| Preset | Plays like |
| --- | --- |
| `aggressor` | Commits early to attacking plans and presses its advantage. |
| `strategist` | Weighs the long game, holds a plan and changes only for a clear gain. |
| `survivor` | Plays safe, protects what it has and avoids risky plans. |
| `gambler` | Takes long shots, varies its openings and switches on a hunch. |
| `rival` | Learns the player's habits (memory the game keeps) and opens with counters. |
| `general` | Balanced commander that sets directives for specialist roles. |

Difficulty (`easy`, `normal`, `hard`) sets how often the bot re-reads the game, how long it commits and whether it may
use memory. A personality's leans come from your option tags: `{"rush": {"aggression": 1, "risk": 0.6}}`. You can
also load a `jac-game-profile/1` file exported from the app.

In the Inspector, add **Just Another Classifier > Game Brain Agent** to a GameObject, assign the model TextAsset,
pick a personality and difficulty, and add a component that implements `IJacFeatureSource` to feed it features.

## Usage examples

### One bot

```csharp
using NeuraFrame.JacGameBrain;

var loaded = JacModel.FromJson(modelText);                // throws JacModelException listing every problem
var brain = new Brain(loaded.Model, "hard", seed: 7, profile: Personality.Preset("aggressor"), tags: loaded.Tags);

// every frame (it re-reads only on its own clock)
var features = new Dictionary<string, double> { { "army_share", 0.62 }, { "en_air", 0.1 } };
Receipt r = brain.Think(features, matchTimeSeconds, allowed: new[] { "rush", "armor", "turtle" });
if (r != null) Debug.Log(r.Text);                         // "changes to Armor (rates it 64% against 51% for Rush)"
string plan = brain.Current;                              // the option your game should play now
```

Receipts in personality mode also carry `why`, `raw` (the model's estimates), `utility`, `adjust` (each lean and
where it came from) and the top three `alternatives`. `brain.LastCheck` says why the bot held its plan when it did
not change (for example `commitment_lock` or `margin_not_met`). When a better plan is held only by the commitment,
the bot looks again the moment the commitment ends (if that is before its next scheduled look), so how often you call
`Think` does not delay the change. Times are compared with a tolerance of one billionth of a second.

### The component

```csharp
public class TankFeatures : MonoBehaviour, IJacFeatureSource
{
    public void GetFeatures(IDictionary<string, double> f) { f["army_share"] = Army.Share; f["en_air"] = Enemy.AirShare; }
    public bool GetAllowed(IList<string> allowed) { if (Gold < 100) allowed.Add("turtle"); return allowed.Count > 0; }
}

// elsewhere
agent.Decided += r => Debug.Log(r.Text);
```

### A team with a General

```csharp
var team = new Team(rosterJson, models, profiles);        // models and profiles: slot id to JsonObject
JsonObject step = team.Step(now, observations, requests); // decisions, overdue, skipped, grants, refused
```

The commander's current option is a directive that leans its members toward or away from options (at most 0.25 of
chance). Resource requests are granted in a fixed order and counted in millionths, so nothing is spent twice. An
amount is counted as `Team.Counted(v)` = floor(v * 1000000 + 0.5) / 1000000, and a grant reports that counted
amount (what was taken from the budget). An amount that is not a whole number of millionths, allowing one step of
floating-point noise (`Team.WholeUnits`: |v - Counted(v)| <= |v| * 2.5e-16, so 0.1 + 0.2 counts as 0.3), is refused
(`invalid_amount`); a roster's `per_step` must be a whole number of millionths too. A budget of 0, given to the `Team`
constructor or read from a save, means no limit. Budgets and `per_step` are at most 1000000000 (`Team.Limit`); the
constructor's `budget` must be a whole number from 0 to 1000000000, or it throws `JacModelException` and no team is
made.

### A starter game and self-play

```csharp
var spec = Json.ParseObject(racingSpecText);
var seats = new List<IList<Agent>> {
    new List<Agent> { Agent.Bot(loaded.Model, "normal", 11, Personality.Preset("gambler"), loaded.Tags) },
    new List<Agent> { Agent.Random(5) } };
JsonObject record = Sim.Play(spec, seed: 3, seats, record: true, logEvery: 2);
JacMatchLog.AppendTraining(Path.Combine(dir, "racing.jsonl"), (JsonObject)record["training"]);
JacReplay.Write(Path.Combine(dir, "racing-s3.replay.json"), record);

SelfPlayResult batch = SelfPlay.Run(spec, loaded.Model, loaded.Tags, matches: 200, seed: 1, outDir: dir);
```

### Your own tick loop over a starter

`Sim.Play` runs a whole match. To drive a starter tick by tick from your own game loop and get the same decisions
as the app, give each agent `StarterMatch.ObserveAgent(i, k, choices)`, not `Observe(i)`:

```csharp
var match = new StarterMatch(spec, seed: 3);
while (!match.Over)
{
    var choices = new Dictionary<KeyValuePair<int, int>, string>();
    foreach (int i in match.Acting())
    {
        var taken = new List<string>();                         // exclusive options teammates took this tick
        for (int k = 0; k < match.AgentsPerSide; k++)           // agents choose in order k = 0, 1, ...
        {
            var allowed = match.Allowed(i, k, taken);
            var features = match.ObserveAgent(i, k, choices);   // the side's observations + mate_<option>
            var brain = brains[i * match.AgentsPerSide + k];
            if (brain.Current == null) brain.Open(features, match.T, allowed); else brain.Think(features, match.T, allowed, true);
            string pick = brain.Current != null && allowed.Contains(brain.Current) ? brain.Current : null;
            if (pick == null) continue;
            choices[new KeyValuePair<int, int>(i, k)] = pick;
            if (Json.Truthy(((JsonObject)spec.GetObject("options")[pick]).Get("exclusive", false))) taken.Add(pick);
        }
    }
    match.Step(choices);
}
```

The rule for team starters (`team_features` with more than one agent per side, such as sports): each agent also
sees one `mate_<option>` feature per option, counting the teammates on that option. A teammate that acts earlier in
the same tick (j < k) counts with its choice this tick, which `ObserveAgent` reads from the `choices` you are
collecting. A teammate that acts later (j > k) counts with the option it submitted the last time its side acted;
`Step` remembers that, and before the first tick it is none. In other starters `ObserveAgent` returns the same as
`Observe(i)`. The Starter Arena sample and `Sim.Play` both use it.

### Logging your own game for training

```csharp
var log = new JacMatchLog(JacMatchLog.UniqueId("skirmish", seed, labels), new[] { "red", "blue" });
log.Row("red", t, brain.Current, features);   // returns why a row was refused, or null
log.AppendTo(path, winner: "red", length: matchSeconds);
```

Train on the log in Just Another Classifier (Games screen), then load the new model.

## Saving and loading

- **Player memory** (what the player did in recent matches, used by Rival and Hard): `JacAssets.LoadMemory(key)`
  and `JacAssets.SaveMemory(key, memory)`, or `agent.RememberPlayer(traits)` at the end of a match. Stored as
  `persistentDataPath/JacGameBrain/memory-<key>.json` (`{"matches", "traits"}`).
- **A bot mid-match**: `brain.State()` returns a JsonObject (current plan, clocks, generator, last receipts);
  `brain.Restore(state)` continues exactly where it stopped. A save naming an option the model no longer has opens
  afresh at the next think.
- **A team**: `JacAssets.SaveTeam(key, team)` and `JacAssets.LoadTeam(key, team)` (format `jac-game-team-state/1`).
  Set `team.Binding` to the versions of the models, personalities and memories you built the team from; a save made
  with other versions, or for other slots, is refused. A save always records `budget` (0 means no limit) and every
  slot's clocks, generator and receipts; a save with a missing or malformed field is refused whole, with the reason,
  and the team is left exactly as it was.

## Upgrades from 1.x

- Model files in `jac-game-brain/1` load unchanged; `jac-game-brain/2` files from the app load too.
- A brain without a personality plays as in 1.x, including custom style tables
  (`new Brain(model, styleJsonObject, seed)`) and the 1.x receipt texts.
  One timing rule is new in 2.0 and applies to every brain: a better plan held only by its commitment is looked at
  again when the commitment ends, where 1.x waited for its next scheduled look, and times are compared with a one-
  billionth-second tolerance. A 1.x bot can therefore change plan up to one look earlier.
- To opt into personalities, pass a profile: `new Brain(model, "normal", seed, profile: Personality.Preset("rival"))`.
  With a profile, the style argument must be a difficulty name.
- Memory files keep the same shape (`{"matches", "traits"}`).
- New in 2.0: rosters and the General, starter games, the match runner, replays, self-play and the tournament adapter.

## Errors and what they mean

| Error | Meaning and fix |
| --- | --- |
| `JacModelException: unusable model: ...` | The model cannot be used; `Problems` lists every reason (for example `option pit needs 7 finite weights`, `format is not jac-game-brain/1`). Re-export the model. |
| `JacModelException: unusable profile: ...` | A personality value is out of range, names an option the model lacks, or is both preferred and avoided. |
| `unknown style 'Hard': use easy, normal, hard or a style dict` | Difficulty names are lower case. |
| `with a profile, style is the difficulty: easy, normal or hard` | Custom style tables work only without a personality. |
| `feature x is not a finite number (check for a division by zero)` | A feature was NaN or infinite. |
| `features: 5 values for 7 names` | A feature list must follow the model's feature order and length; pass a dictionary to go by name. |
| `no options allowed` (plain brain only) | Nothing was allowed at the opening. With a personality the brain returns a `no_option` receipt instead and keeps its plan for when options return. |
| `JacModelException: unusable roster: ...` | Duplicate slots, unknown members, command cycles, bad budgets or resources. |
| `incompatible save: ...` | The team save was made for other slots or another binding. |
| `JacModelException: unusable starter: ...` | A starter specification has an unknown name, a bad expression or random numbers where they are not allowed. |
| `JsonException: JSON: ... at line L, column C` | The file is not valid JSON. |
| Player exit code 1 after `-jacParity` | At least one fixture value differed; the out file lists the first differences. Exit code 2 means wrong arguments. |
| Adapter exit code 2 or 3 | The caller spoke another protocol (2) or sent something that is not JSON (3). |

## Headless player modes

A Windows player built with the package understands these flags (see `JacCommandLine`):

```text
Game.exe -batchmode -nographics -logFile run.log -jacParity <fixtures dir> <out file>
Game.exe -batchmode -nographics -logFile run.log -jacSelfPlay <starter id> <out dir> [matches]
Game.exe -batchmode -nographics -jacAdapter <starter id>            (use the bridge below)
```

### Tournament adapter

In adapter mode the player plays a starter with its own rules and dice and Just Another Classifier only sends
choices (protocol `jac-game-adapter/1`, one JSON object per line). A Windows player always prints its memory setup to
stdout at startup, and with `-logFile` it re-opens stdout onto the log file, so the player is run behind a small
bridge, `Tools~/jac-unity-adapter.ps1` (Windows PowerShell 5.1, part of Windows 10 and 11). The bridge passes only
protocol lines back and writes everything else the player prints to a log file.

1. Copy `Tools~/adapter-runner.cmd` and `Tools~/jac-unity-adapter.ps1` next to each other and set `PLAYER` and
   `STARTER` in the `.cmd`.
2. Approve the runner when you start a command or the server, for example
   `jac games match play --args args.json --runner unity-racing=C:\path\adapter-runner.cmd` with
   `{"game": {"runner": "unity-racing"}, "seats": [{"fixed": "push"}, {"random": 1}], "seed": 3}`.
3. Arena jobs use the same runner: `{"games": [{"runner": "unity-racing"}], ...}` with `--grant run`.

Bots run by the app need a model from a project for an adapter game; fixed and random seats need nothing else.

## Clean-project smoke test

1. In Unity Hub, create a new project with Unity 6000.7.1f1 (any 3D template).
2. **Window > Package Manager > + > Install package from disk...**, pick `com.neuraframe.jac-game-brain/package.json`.
3. Wait for compilation; the Console should show no errors.
4. In the Package Manager, import the **Starter Arena** sample, open `StarterArena.unity` and press Play. Bots race,
   receipts appear on the right, and **Self-play 20 bot matches** prints the log and replay paths.
5. Optional, with the repository's fixtures: **Tools > Just Another Classifier > Run Parity Fixtures...**, pick
   `tests/fixtures`. Five lines read `PARITY <fixture>: n checked, 0 failed`.
6. Optional tests: add `"testables": ["com.neuraframe.jac-game-brain"]` and `"com.unity.test-framework": "1.9.0"` to
   `Packages/manifest.json`, then run **Window > General > Test Runner > EditMode > Run All**. The fixture tests find
   the fixtures next to the package in the repository, or in the folder named by the `JAC_FIXTURES_DIR` environment
   variable.
7. **File > Build Profiles**, Windows, add `StarterArena.unity`, build, and run
   `Game.exe -batchmode -nographics -logFile p.log -jacParity <repo>\tests\fixtures parity.txt`. It exits 0 and
   `parity.txt` ends with `PARITY ALL PASSED`.


## Uninstall

1. **Window > Package Manager**, select **Just Another Classifier Game Brain**, click **Remove** (or delete its
   line from `Packages/manifest.json`).
2. Delete `Assets/Samples/Just Another Classifier Game Brain` if you imported the sample, and any
   `Assets/StreamingAssets/JacGameBrain` data you copied in.
3. Saved memory, team saves and logs are in `Application.persistentDataPath/JacGameBrain/`; delete that folder to
   remove them.
