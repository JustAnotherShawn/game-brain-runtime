# Survival starter

Two survivors share a valley. Gather food, build shelter, craft tools or retreat to rest. Storms hurt anyone outside without shelter.

**The question it answers:** Does the bot trade risk for resources differently under pressure?

## The game

- Seats: 2. Each tick lasts 1.0 seconds; a match lasts up to 60.0 seconds.
- Options: craft (Craft tools), gather (Gather), retreat (Retreat and rest), shelter (Build shelter).
- Observations the bot reads: food, shelter, health, storm, tools, time.
- Initiative: simultaneous.

The whole game is in `game.json` (format jac-game-starter/1). Every runtime plays it the same way from the same seed.

## What is in this folder

| File | What it is |
| --- | --- |
| `game.json` | the game; edit it and save it as your own with `starter.create` (spec) |
| `model.json` | the sample model, trained on 2,000 self-play matches |
| `sample-log.jsonl` | 100 self-play matches in the trainer's format, for practice training |
| `profiles/` | the six personalities and `careful.json`, an editable variation of the Strategist (lower risk, more patience, a lean away from gather) |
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
`{"project": "starters", "job": "survival-test", "spec": <the contents of tournament.json>}` and `job.json` is
`{"project": "starters", "job": "survival-test"}`. Through an MCP client the same arguments go to `games_project_create`,
`games_arena_start`, `games_arena_status` and `games_arena_report`. Every bot entrant uses the starter's sample model; the baseline plays at random.

## Play and import the replay

- Play the same match again: `jac games match play --args replay-args.json --json`. It gives the same result and
  choices as `replay.json`.
- Import the recorded file into a project so you can page through it, compare a change on the same moments, resimulate
  it and make regression cases: copy `replay.json` into the Games folder, then run `jac games replay import` with
  `{"project": "starters", "if_revision": <the project's revision>, "replay": "survival-sample", "file": "replay.json"}`
  (`--grant write`). In the app: Games, Replay, then open it from the project.

## Practice training

`sample-log.jsonl` is for practice, not for reproducing `model.json`. With 100 matches some options have too few rows
at the default minimum of 300 rows per option, so fewer options are fitted (or none). For practice, train with
`minRows` 40 and `holdoutPercent` at its default of 20. On this log that fits craft, gather, retreat, shelter; the sample model scores craft, gather, retreat, shelter. The
weights will differ from the sample model's, which came from 2,000 matches. Use `data.add` and `train.save` in a project, or Games, Start in the app.

## Expected results (672 matches, round robin)

| Entrant | Matches | Wins | Losses | Draws | Win share (95% interval) | Score share |
| --- | --- | --- | --- | --- | --- | --- |
| strategist | 168 | 148 | 20 | 0 | 88% (82% to 92%) | 0.88 |
| general | 168 | 141 | 23 | 4 | 84% (78% to 89%) | 0.85 |
| rival | 168 | 127 | 37 | 4 | 76% (69% to 81%) | 0.77 |
| baseline | 168 | 89 | 79 | 0 | 53% (45% to 60%) | 0.53 |
| aggressor | 168 | 49 | 101 | 18 | 29% (23% to 36%) | 0.35 |
| gambler | 168 | 48 | 102 | 18 | 29% (22% to 36%) | 0.34 |
| careful | 168 | 24 | 136 | 8 | 14% (10% to 20%) | 0.17 |
| survivor | 168 | 16 | 144 | 8 | 10% (6% to 15%) | 0.12 |

Baseline: two seats: an even contest gives each side half the wins. Best score share: **strategist**.

Findings from that run:
- baseline reverses a decision 16.7 times per match (A to B and straight back)
- aggressor scores 0.0 of 24 against general (0%, 95% interval 0% to 14%; wins plus shared draws)
- aggressor scores 0.0 of 24 against rival (0%, 95% interval 0% to 14%; wins plus shared draws)

## Change it

- Make your own personality from `profiles/careful.json` (traits, prefer, avoid, timing) and add it to the tournament.
- Train a model from your own game's logs (`data.add`, `train.save`).
- Edit `game.json` (numbers in effects, new options, new observations) and save it in a project with `starter.create`.
  An edited game has no sample model of its own, so name one in every bot seat: `"model": {"starter": "survival"}` while the
  options and observations still match, or `"model": {"model": "<your model>"}` once you train your own.
- Export it for your engine with `export.plan`, a person's approval, then `export.apply`.
