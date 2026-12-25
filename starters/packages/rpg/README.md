# RPG duel starter

A hero and a rival trade blows: attack, defend, heal (costs mana, has a cooldown), retreat when low, or negotiate. Blows land together at the end of each turn, so neither seat strikes first.

**The question it answers:** Does it respect resources and cooldowns?

## The game

- Seats: 2. Each tick lasts 1.0 seconds; a match lasts up to 40.0 seconds.
- Options: attack (Attack), defend (Defend), heal (Heal), negotiate (Negotiate), retreat (Retreat).
- Observations the bot reads: hp, foe_hp, mp, foe_defended, foe_attacked, time.
- Initiative: simultaneous.

The whole game is in `game.json` (format jac-game-starter/1). Every runtime plays it the same way from the same seed.

## What is in this folder

| File | What it is |
| --- | --- |
| `game.json` | the game; edit it and save it as your own with `starter.create` (spec) |
| `model.json` | the sample model, trained on 2,000 self-play matches |
| `sample-log.jsonl` | 100 self-play matches in the trainer's format, for practice training |
| `profiles/` | the six personalities and `careful.json`, an editable variation of the Strategist (lower risk, more patience, a lean away from negotiate) |
| `tournament.json` | the experiment, a round robin: the six personalities, the careful variation and a random baseline each play every other entrant over 12 seeds with both seat orders. |
| `expected.json` | what that tournament produced when it was played |
| `replay.json` | one match recorded by the app (a hard Rival against the careful variation), with its full recipe: every input, choice and receipt, the game digest and each agent's model, personality, difficulty and seed |
| `replay-args.json` | the exact `match.play` arguments that recorded `replay.json` |

## Run the tournament

In the app: Games, Arena, then build the tournament from `tournament.json`. From PowerShell, in a folder you chose as
the Games folder (`--games-dir`):

```powershell
jac games project create --args project.json --grant write --json
jac games arena start --args tournament-args.json --grant run --json
jac games arena status --args job.json --json
jac games arena report --args job.json --json
```

`project.json` is `{"project": "starters"}`, `tournament-args.json` is
`{"project": "starters", "job": "rpg-test", "spec": <the contents of tournament.json>}` and `job.json` is
`{"project": "starters", "job": "rpg-test"}`. Through an MCP client the same arguments go to `games_project_create`,
`games_arena_start`, `games_arena_status` and `games_arena_report`. Every bot entrant uses the starter's sample model; the baseline plays at random.

## Play and import the replay

- Play the same match again: `jac games match play --args replay-args.json --json`. It gives the same result and
  choices as `replay.json`.
- Import the recorded file into a project so you can page through it, compare a change on the same moments, resimulate
  it and make regression cases: copy `replay.json` into the Games folder, then run `jac games replay import` with
  `{"project": "starters", "if_revision": <the project's revision>, "replay": "rpg-sample", "file": "replay.json"}`
  (`--grant write`). In the app: Games, Replay, then open it from the project.

## Practice training

`sample-log.jsonl` is for practice, not for reproducing `model.json`. With 100 matches some options have too few rows
at the default minimum of 300 rows per option, so fewer options are fitted (or none). For practice, train with
`minRows` 40 and `holdoutPercent` at its default of 20. On this log that fits attack, defend, heal, negotiate; the sample model scores attack, defend, heal, negotiate. The
weights will differ from the sample model's, which came from 2,000 matches. Use `data.add` and `train.save` in a project, or Games, Start in the app. The sample model has no estimate for retreat, so a bot never prefers it by score; it is listed as unscored in each decision.

## Expected results (672 matches, round robin)

| Entrant | Matches | Wins | Losses | Draws | Win share (95% interval) | Score share |
| --- | --- | --- | --- | --- | --- | --- |
| aggressor | 168 | 88 | 18 | 62 | 52% (45% to 60%) | 0.71 |
| strategist | 168 | 81 | 24 | 63 | 48% (41% to 56%) | 0.67 |
| rival | 168 | 77 | 32 | 59 | 46% (38% to 53%) | 0.63 |
| careful | 168 | 81 | 37 | 50 | 48% (41% to 56%) | 0.63 |
| general | 168 | 75 | 36 | 57 | 45% (37% to 52%) | 0.62 |
| gambler | 168 | 69 | 37 | 62 | 41% (34% to 49%) | 0.60 |
| baseline | 168 | 21 | 143 | 4 | 12% (8% to 18%) | 0.14 |
| survivor | 168 | 0 | 165 | 3 | 0% (0% to 2%) | 0.01 |

Baseline: two seats: an even contest gives each side half the wins. Best score share: **aggressor**.

Findings from that run:
- survivor reverses a decision 13.6 times per match (A to B and straight back)
- baseline reverses a decision 2.6 times per match (A to B and straight back)
- aggressor has the best win rate but uses attack 100% of the time: predictable play a person may find dull or exploit

## Change it

- Make your own personality from `profiles/careful.json` (traits, prefer, avoid, timing) and add it to the tournament.
- Train a model from your own game's logs (`data.add`, `train.save`).
- Edit `game.json` (numbers in effects, new options, new observations) and save it in a project with `starter.create`.
  An edited game has no sample model of its own, so name one in every bot seat: `"model": {"starter": "rpg"}` while the
  options and observations still match, or `"model": {"model": "<your model>"}` once you train your own.
- Export it for your engine with `export.plan`, a person's approval, then `export.apply`.
