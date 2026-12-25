# Three-seat bluffing starter

Three players take turns. Each round everyone draws a hidden hand, then bluffs, commits, conserves or folds; the best unfolded hand takes the pot. Only visible information reaches a player.

**The question it answers:** Are turns, draws and rotated seats handled fairly?

## The game

- Seats: 3. Each tick lasts 1.0 seconds; a match lasts up to 45.0 seconds.
- Options: bluff (Bluff), commit (Commit), conserve (Conserve), fold (Fold).
- Observations the bot reads: hand, chips, pot, bets_before, folds_before, leader_chips, time.
- Initiative: turns.

The whole game is in `game.json` (format jac-game-starter/1). Every runtime plays it the same way from the same seed.

## What is in this folder

| File | What it is |
| --- | --- |
| `game.json` | the game; edit it and save it as your own with `starter.create` (spec) |
| `model.json` | the sample model, trained on 2,000 self-play matches |
| `sample-log.jsonl` | 100 self-play matches in the trainer's format, for practice training |
| `profiles/` | the six personalities and `careful.json`, an editable variation of the Strategist (lower risk, more patience, a lean away from bluff) |
| `tournament.json` | the experiment, a gauntlet: each of the six personalities and the careful variation plays against random opponents in the other 2 seats, over 10 seeds and every seat order. The candidates never play one another, so compare their rows with each other through the baseline, not head to head. The baseline row counts every random seat appearance, so its match count is higher than the number of games played. |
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
`{"project": "starters", "job": "cards-test", "spec": <the contents of tournament.json>}` and `job.json` is
`{"project": "starters", "job": "cards-test"}`. Through an MCP client the same arguments go to `games_project_create`,
`games_arena_start`, `games_arena_status` and `games_arena_report`. Every bot entrant uses the starter's sample model; the baseline plays at random.

## Play and import the replay

- Play the same match again: `jac games match play --args replay-args.json --json`. It gives the same result and
  choices as `replay.json`.
- Import the recorded file into a project so you can page through it, compare a change on the same moments, resimulate
  it and make regression cases: copy `replay.json` into the Games folder, then run `jac games replay import` with
  `{"project": "starters", "if_revision": <the project's revision>, "replay": "cards-sample", "file": "replay.json"}`
  (`--grant write`). In the app: Games, Replay, then open it from the project.

## Practice training

`sample-log.jsonl` is for practice, not for reproducing `model.json`. With 100 matches some options have too few rows
at the default minimum of 300 rows per option, so fewer options are fitted (or none). For practice, train with
`minRows` 40 and `holdoutPercent` at its default of 20. On this log that fits bluff, commit, conserve, fold; the sample model scores bluff, commit, conserve, fold. The
weights will differ from the sample model's, which came from 2,000 matches. Use `data.add` and `train.save` in a project, or Games, Start in the app.

## Expected results (210 matches, gauntlet)

| Entrant | Matches | Wins | Losses | Draws | Win share (95% interval) | Score share |
| --- | --- | --- | --- | --- | --- | --- |
| careful | 30 | 15 | 15 | 0 | 50% (33% to 67%) | 0.50 |
| general | 30 | 15 | 15 | 0 | 50% (33% to 67%) | 0.50 |
| rival | 30 | 15 | 15 | 0 | 50% (33% to 67%) | 0.50 |
| strategist | 30 | 15 | 15 | 0 | 50% (33% to 67%) | 0.50 |
| survivor | 30 | 15 | 15 | 0 | 50% (33% to 67%) | 0.50 |
| aggressor | 30 | 9 | 21 | 0 | 30% (17% to 48%) | 0.30 |
| baseline | 420 | 118 | 302 | 0 | 28% (24% to 33%) | 0.28 |
| gambler | 30 | 8 | 22 | 0 | 27% (14% to 44%) | 0.27 |

Baseline: 3 seats: equal entrants would each win about 1 in 3. Best score share: **careful**.

Findings from that run:
- baseline reverses a decision 3.2 times per match (A to B and straight back)
- seat 0 won 89 of 210 decided matches; equal seats would be near 33%
- seat 1 won 46 of 210 decided matches; equal seats would be near 33%

## Change it

- Make your own personality from `profiles/careful.json` (traits, prefer, avoid, timing) and add it to the tournament.
- Train a model from your own game's logs (`data.add`, `train.save`).
- Edit `game.json` (numbers in effects, new options, new observations) and save it in a project with `starter.create`.
  An edited game has no sample model of its own, so name one in every bot seat: `"model": {"starter": "cards"}` while the
  options and observations still match, or `"model": {"model": "<your model>"}` once you train your own.
- Export it for your engine with `export.plan`, a person's approval, then `export.apply`.
