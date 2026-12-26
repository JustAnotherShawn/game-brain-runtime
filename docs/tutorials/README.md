# Tutorials: a bot that explains its decisions, in your own game

Build a bot that makes decisions in your own game and shows why it chose each move.
With the runtime and free sample model, you can run the example race without installing
Just Another Classifier or creating an account. In the JavaScript tutorial, steps 1 to 9
run offline once you have Node.js, a browser and the runtime files.

To train on your own logs or run an arena tournament, use the Games screen in
[Just Another Classifier](https://apps.microsoft.com/detail/9N4BHV8RNJ9K) for Windows.
You can train and read reports for free. Downloading a trained model requires an active
trial or subscription.

## Pick a tutorial

| Your engine | Tutorial | Example to compare with | Time |
| --- | --- | --- | --- |
| Godot 4 (GDScript) | [godot.md](godot.md) | `godot/examples/tutorial_bot/` | about 20 minutes |
| Roblox (Luau, server Script) | [roblox.md](roblox.md) | `roblox/examples/TutorialBot/` | about 20 minutes |
| Unity 6 (C#) | [unity.md](unity.md) | `unity/examples/TutorialBot/` | about 25 minutes |
| Unreal Engine 5 (C++) | [unreal.md](unreal.md) | `unreal/examples/TutorialBot/` | about 40 minutes, most of it building |
| JavaScript (browser and Node.js) | [javascript.md](javascript.md) | the files printed in the tutorial | about 20 minutes |
| Any engine, for tournaments | [your-own-game-in-tournaments.md](your-own-game-in-tournaments.md) | `godot/examples/tutorial_bot/race_adapter.gd` | about 20 minutes |

Every engine tutorial builds the same small game, so you can switch engines and keep what you learned. Do one engine
tutorial first; the tournament tutorial builds on it.

## The ideas on one page

**Your game does the work; the brain picks the plan.** Your code still moves the cars, units or players. The brain
only chooses which **option** to play from a short list you define, such as `push`, `cruise` and `pit`, and your code
carries it out.

**Features** are numbers that describe what one side can see right now, best kept between 0 and 1. In the tutorial
race they are `gap` (how far ahead you are), `speed`, `tyre`, `wet`, `time` and `leading`. You compute them from your
game's state and pass them by name. A name the model does not know is ignored, and a missing value defaults to 0. An omitted bias defaults to 1.

**A model** holds, for each option, a weight per feature. From the features it estimates the chance of winning if the
bot plays that option from now on. Models are plain JSON (format `jac-game-brain/1`, or the `jac-game-brain/2`
envelope the app saves with extra details). You get a model in one of two ways:

- **A sample model.** Each of the seven starter games in `starters/` comes with one, trained on 2,000 matches. The
  tutorials use `starters/models/racing.json`.
- **Your own model.** Your game writes match logs, you train on them in the Games screen of Just Another Classifier,
  and you download the model for your engine. Training is free; downloading a trained model needs an active trial or
  subscription.

**A receipt** records a choice, including the option, the reason and text you can show in a log.
For example, this receipt explains a switch.

> changes to Defend (rates it 59% against 49% for Push)

The percentages are the model's estimates. The bot can keep its plan without giving you a new
receipt. In the JavaScript example, look at the last check to see why the bot held its plan.

**Allowed options.** The race allows Defend when level or ahead and Overtake when behind.
Pit becomes available when tire condition drops below 0.6. Pass the current legal options on each tick.
If the current plan becomes illegal, the bot has to switch or wait. A forced change produces a receipt.

**A personality** changes how the bot uses the model, never the model's estimates. Six presets come with every
runtime: `aggressor`, `strategist`, `survivor`, `gambler`, `rival` and `general`. A personality leans toward or away
from options through **tags**, your own reading of each option as aggressive or risky, for example
`push: {aggression: 0.8, risk: 0.9}`. The tutorials keep the tags in code, so any model works with them.

**Difficulty** (`easy`, `normal` or `hard`) sets the clocks: how often the bot looks again, how long it keeps a plan
and how sharply it picks. Easy keeps its opener while it is legal. Hard looks again most often. Timings follow the
model's `pace`, the length of a typical match, so a 36-second race looks again about every second while a 20-minute
battle looks every 20 to 40 seconds. Personality and difficulty are separate: change one and the other stays.

**A seed** helps you repeat a match. Keep the model, settings, player memory, observations, legal
actions, timing and call order the same. All five runtimes agree on the reference cases. Near a decision
threshold, small rounding differences across platforms can change an action.

**A match log** is one line of JSON per match: who won, how long it lasted, and rows of what each side saw and played.
Every runtime has a log writer. The Games screen trains on these files and also shows a Balance report (which sides,
openings and tagged groups win more often than they should) without any training.

## The tutorial race

All five engine tutorials build this game in their own language. It is deliberately tiny, so the brain is the only
new idea.

- Two cars race to a progress of 1.0. The **bot** starts at 0.0 and the **rival** a little ahead, at 0.02. Each car has
  a `speed` (starts at 0.5) and `tyre` (the condition of its tires: starts at 1.0 and wears down as it races; the name comes from
  the racing starter), both kept between 0 and 1.
- The race runs in one-second ticks and ends when a car reaches 1.0, or after 36 ticks. It rains from tick 12 to
  tick 19 (`wet` is 1).
- Each tick, the brain picks the bot's option from `cruise` and `push`, plus `defend` when leading or `overtake` when
  behind, plus `pit` when `tyre` is below 0.6. The rival follows simple rules: pit on worn tires, cruise in the rain,
  push when behind, otherwise cruise.
- Options change speed and tire wear: push is fast but wears tires and slides in the rain; cruise settles at a steady
  speed; pit fits new tires at the cost of time.
- Every two seconds the game writes a log row for each car, and at the finish it adds the race to a match log.

The bot uses the racing starter's sample model, because the race shows the same features and options as the racing
starter. Your own game will have its own options and features; the steps are the same.

## What you should see

With the default settings (personality `aggressor`, difficulty `normal`, seed 1) every engine prints exactly:

```text
RECEIPT t=0 opens with Push (rates its chances at 38%)
RECEIPT t=18 changes to Overtake (rates it 35% against 30% for Push)
RECEIPT t=21 changes to Push (rates it 42% against 30% for Overtake)
RESULT seed=1 winner=rival length=27 bot=1.017 rival=1.022
```

With personality `rival` and difficulty `hard`, the bot switches to Defend at t=12, then to Cruise at t=19 and wins.

```text
RECEIPT t=0 opens with Overtake (rates its chances at 56%)
RECEIPT t=4 changes to Push: Overtake is not available now (rates Push at 55%)
RECEIPT t=12 changes to Defend (rates it 59% against 49% for Push)
RECEIPT t=19 changes to Cruise (rates it 58% against 56% for Defend)
RECEIPT t=22 changes to Push (rates it 58% against 47% for Cruise)
RESULT seed=1 winner=bot length=26 bot=1.032 rival=0.943
```

With personality `survivor` (difficulty `normal`) the bot cruises the whole race:

```text
RECEIPT t=0 opens with Cruise (rates its chances at 43%)
RESULT seed=1 winner=rival length=29 bot=0.989 rival=1.009
```

If your output differs, compare your code with the tutorial. In JavaScript, the files are printed in the guide.
Check your feature calculations and confirm that rain starts at tick 12.

## From practice to your own model

1. Play many races and write them to a match log. Each tutorial shows how to play 300 races without a window, with a
   different personality each race (varied play makes better training data).
2. In Just Another Classifier, open **Games**, add the log under **1. Match logs**, then select **Train model**. Read
   how it did. With only 300 practice races, open the advanced settings and lower **Fewest decisions per option** to
   40, or rarely played options (like `pit`) are left out.
3. Under **4. Use it in your game**, download the model for your engine: **Model for Godot (.gd)**, **Model for Roblox
   (.luau)** or **Model (.json)** for Unity, Unreal Engine and JavaScript. In a Games project, the **Engines** tab makes a
   complete package for each engine instead.
4. Replace the sample model with yours. Nothing else in your code changes, as long as your log used the same option
   ids and feature names.

## Formats and further reading

- `docs/FORMAT.md`: the model, match log, personality, roster, starter, replay and adapter formats.
- Each engine folder's `README.md`: the full reference for that runtime (teams and the General, starter games,
  replays, saving and loading, errors).
- `docs/tutorials/VERIFIED.md`: what was run to check these tutorials, and what each run printed.
