# Game Brain runtimes for Just Another Classifier

Small, explainable game AI that you train on your own matches and ship inside your game. Free to use in your game, with no royalties, subscription or internet connection.

Your AI keeps doing the work: moving, building and fighting. The brain only chooses which **option** to play, such as a plan, a strategy or a stance, and gives a reason for every choice:

> changes to Air power (rates it 86% against 43% for Infantry rush)

Train models in the **Games** screen of [Just Another Classifier](https://apps.microsoft.com/detail/9N4BHV8RNJ9K) for Windows. Training runs on your PC. Anyone can train and read the results there; downloading a trained model needs an active trial or subscription. The runtimes and the sample models here are free.

Version 2.0 (with Just Another Classifier 0.1.11) adds personalities, difficulty set apart from personality, the General (a commander over specialist bots), seven portable starter games, a match runner with training logs and replays, tournaments that can play your own game, and runtimes for Unity and Unreal Engine.

## What's here

| Path | What it is |
| --- | --- |
| `godot/addons/jac_game_brain/` | Godot 4 add-on: brain, memory, personalities, rosters, starters, match runner, logs, replays and a tournament adapter. See `godot/README.md`. |
| `roblox/JacGameBrain.luau` | Roblox ModuleScript (run it on the server), with the same parts. See `roblox/README.md`. |
| `unity/com.neuraframe.jac-game-brain/` | Unity 6 package (plain C# core plus components, a Starter Arena sample and a tournament adapter). See `unity/README.md`. |
| `unreal/JacGameBrain/` | Unreal Engine 5 plugin (C++ core with Blueprint nodes, a brain component, an example actor and a tournament adapter). See `unreal/README.md`. |
| `starters/` | The seven starter games (strategy, racing, RPG, sports, survival, trading, cards), their sample models and a package per starter: personalities, a tournament with its expected results, a recorded replay and a practice log. |
| `docs/tutorials/` | Step-by-step tutorials for Godot, Roblox, Unity and Unreal Engine: from a blank project to a bot that explains its decisions, then training your own model and playing your own game in tournaments. Each engine's finished example is in its `examples` folder. |
| `docs/FORMAT.md` | The model, match log and 2.0 formats. |
| `docs/adapter_example_coin_duel.py` | A complete tournament adapter for a tiny game. |
| `tests/fixtures/` | The reference fixtures. Every runtime replays all five with 0 failures; each runtime's `tests` folder shows how to run them. |

New here? Start with the [tutorials](docs/tutorials/README.md). They use the free sample models, so you need no app or account to finish them.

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

Features are numbers by name, best kept between 0 and 1. A missing name counts as 0. If the option in play leaves the `allowed` list you pass, the brain changes at once and says why. The same model, personality, difficulty, seed and features give the same decisions in every runtime.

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
