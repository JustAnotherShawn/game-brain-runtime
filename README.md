# Game Brain runtimes for Just Another Classifier

Small, explainable game AI that you train on your own matches and ship inside your game. Free to use in your game, with no royalties, subscription or internet connection.

Your AI keeps doing the work: moving, building and fighting. The brain only chooses which **option** to play, such as a plan, a strategy or a stance, and gives a reason for every choice:

> changes to Air power (rates it 86% against 43% for Infantry rush)

Train models in the **Games** screen of [Just Another Classifier](https://apps.microsoft.com/detail/9N4BHV8RNJ9K) for Windows. Training runs on your PC. Anyone can train and read the results there; downloading a trained model needs an active trial or subscription. The runtimes and the sample models here are free.

Version 2.0 (with Just Another Classifier 0.1.11) adds personalities, difficulty set apart from personality, the General (a commander over specialist bots), seven portable starter games, a match runner with training logs and replays, tournaments that can play your own game, and runtimes for Unity, Unreal Engine and JavaScript (browsers and Node.js).

## What's here

| Path | What it is |
| --- | --- |
| `godot/addons/jac_game_brain/` | Godot 4 add-on: brain, memory, personalities, rosters, starters, match runner, logs, replays and a tournament adapter. See `godot/README.md`. |
| `roblox/JacGameBrain.luau` | Roblox ModuleScript (run it on the server), with the same parts. See `roblox/README.md`. |
| `unity/com.neuraframe.jac-game-brain/` | Unity 6 package (plain C# core plus components, a Starter Arena sample and a tournament adapter). See `unity/README.md`. |
| `unreal/JacGameBrain/` | Unreal Engine 5 plugin (C++ core with Blueprint nodes, a brain component, an example actor and a tournament adapter). See `unreal/README.md`. |
| `javascript/` | JavaScript runtime for browsers and Node.js 18 or later: ES modules with no dependencies and no build step, a playable race, team and replay examples and a tournament adapter. See `javascript/README.md`. |
| `starters/` | The seven starter games (strategy, racing, RPG, sports, survival, trading, cards), their sample models and a package per starter: personalities, a tournament with its expected results, a recorded replay and a practice log. |
| `docs/tutorials/` | Step-by-step tutorials for Godot, Roblox, Unity, Unreal Engine and JavaScript: from a blank project to a bot that explains its decisions, then training your own model and playing your own game in tournaments. The [JavaScript tutorial](docs/tutorials/javascript.md) includes the files for a two-car race. The playable Last Lap demo is in `javascript/examples/`. |
| `docs/FORMAT.md` | The model, match log and 2.0 formats, with how receipts and look timing work. |
| `perf/` | Performance: what was measured in each engine, the budgets and limits, and scripts to rerun it. Start with `perf/README.md`. |
| `docs/adapter_example_coin_duel.py` | A complete tournament adapter for a tiny game. |
| `tests/fixtures/` | The reference fixtures. Every runtime replays all five with 0 failures; each runtime's `tests` folder shows how to run them. |

New here? Start with the [tutorials](docs/tutorials/README.md). Run the example race with the free sample model. To train your own bot or run arena tournaments, open Games in Just Another Classifier for Windows.

## Use a model

Godot:

```gdscript
var brain := JacBrain.new(preload("res://ai/game_brain_model.gd").MODEL, "hard", match_id)
var plan: String = brain.open(features, 0.0).option
# then on every AI tick:
var change = brain.think(features, match_time)
if change: plan = change.option   # change.text says why
```

Roblox (a server Script; keep the module and your models in ServerStorage, which clients never receive):

```lua
local ServerStorage = game:GetService("ServerStorage")
local JacGameBrain = require(ServerStorage.JacGameBrain)
local brain = JacGameBrain.Brain.new(require(ServerStorage.GameBrainModel), "hard", matchId)
local plan = brain:open(features, 0).option
local change = brain:think(features, matchTime)
if change then plan = change.option end
```

Unity:

```csharp
var loaded = JacModel.FromJson(modelText);
var brain = new Brain(loaded.Model, "hard", seed: matchSeed, profile: Personality.Preset("aggressor"), tags: loaded.Tags);
Receipt r = brain.Think(features, matchTimeSeconds);
string plan = brain.Current;
```

Unreal Engine: Load Model From File, Create Brain, then Think with a map of features and the match time (Blueprint or C++).

JavaScript works with your model JSON unchanged. To try it with the included Racing model,
open a terminal in the extracted runtime folder and run `node javascript/examples/use-model.mjs`.

For your own game, put `driver.mjs` beside the `javascript` folder. Here is a browser example.
Serve the folder locally and load `driver.mjs` as a module. The file path is relative to that module.

```js
import { createBrain, decide } from './javascript/index.mjs';

const file = new URL('./javascript/starters/models/racing.json', import.meta.url);
const response = await fetch(file);
if (!response.ok) throw new Error('Could not load the Racing model');
const model = await response.json();

// Create the driver once per race.
const driver = createBrain(model, { profile: 'rival', difficulty: 'hard', seed: 7 });

// On each game tick, supply the current features, time in seconds and legal actions.
const features = { gap: 0, speed: 0.5, tyre: 1, wet: 0, time: 0, leading: 1 };
const allowed = ['cruise', 'defend', 'push'];
const turn = decide(driver, features, 0, allowed, true);
if (turn.action !== null) console.log('Move', turn.action);
if (turn.receipt) console.log('Reason', turn.receipt.text);
```

In Node.js, keep the same `file` line. Replace the three lines from `const response` through
`const model` with this code, then run `node driver.mjs`.

```js
import { readFileSync } from 'node:fs';
const model = JSON.parse(readFileSync(file, 'utf8'));
```

For your own Racing model, replace the file path with `./game-brain-model.json`.
Supply the feature and option names used in training. An empty legal list returns a null action
when no fallback is set. A bot can keep a plan without issuing a new receipt.

Anything sent to a browser can be read by the player, including a model. Keep a model you want private on a server running Node.js.

Supply numeric features by name. Missing values default to zero, except for an omitted bias,
which defaults to one. The runtimes make the same choices on the reference cases. To compare a
run, match the model, settings, memory, seed, observations, legal actions, timing and call order.
Near a decision threshold, a small rounding difference across platforms can change a choice.

## Write match logs

Every runtime writes the log format the Games screen trains on (`docs/FORMAT.md`), for example in Godot:

```gdscript
var log := JacMatchLog.new("match-%d" % match_id, ["red", "blue"])
log.row("red", match_time, plan, features)
log.append_to("user://matches.jsonl", winner_team, match_length)
```

Team games add each row's `actor`, so the trainer can tell teammates apart.

## License

MIT. See `LICENSE`, and keep its copyright and permission notices with copies of the runtimes.
