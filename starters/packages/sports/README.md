# Two-a-side football starter

Two teams of two. With the ball each player is a playmaker (pass: moves the ball up) or the striker (shoot: carries the ball too, and finishes once it is close); without it, a defender (reposition: slows the other team, recovers stamina) or the presser (press: wins the ball back). One striker and one presser per team. A team needs both roles to score and to defend.

**The question it answers:** Can two teammates avoid competing for the same assignment?

## The game

- Seats: 2. Each side is a team of 2. Each agent also sees its teammates' roles as four extra inputs, mate_pass, mate_press, mate_reposition, mate_shoot: how many teammates are on each option (this tick's choice for teammates who already chose, last tick's for the rest). Each tick lasts 1.0 seconds; a match lasts up to 90.0 seconds.
- Options: pass (Pass (playmaker)), press (Press (presser)), reposition (Reposition (defender)), shoot (Shoot (striker)).
- Observations the bot reads: ball, field, stamina, goal_diff, time.
- Initiative: simultaneous.

The whole game is in `game.json` (format jac-game-starter/1). Every runtime plays it the same way from the same seed.

## What is in this folder

| File | What it is |
| --- | --- |
| `game.json` | the game; edit it and save it as your own with `starter.create` (spec) |
| `model.json` | the sample model, trained on 2,000 self-play matches |
| `sample-log.jsonl` | 100 self-play matches in the trainer's format, for practice training |
| `profiles/` | the six personalities and `careful.json`, an editable variation of the Strategist (lower risk, more patience, a lean away from shoot) |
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
`{"project": "starters", "job": "sports-test", "spec": <the contents of tournament.json>}` and `job.json` is
`{"project": "starters", "job": "sports-test"}`. Through an MCP client the same arguments go to `games_project_create`,
`games_arena_start`, `games_arena_status` and `games_arena_report`. Every bot entrant uses the starter's sample model; the baseline plays at random.

## Play and import the replay

- Play the same match again: `jac games match play --args replay-args.json --json`. It gives the same result and
  choices as `replay.json`.
- Import the recorded file into a project so you can page through it, compare a change on the same moments, resimulate
  it and make regression cases: copy `replay.json` into the Games folder, then run `jac games replay import` with
  `{"project": "starters", "if_revision": <the project's revision>, "replay": "sports-sample", "file": "replay.json"}`
  (`--grant write`). In the app: Games, Replay, then open it from the project.

## Practice training

`sample-log.jsonl` is for practice, not for reproducing `model.json`. With 100 matches some options have too few rows
at the default minimum of 300 rows per option, so fewer options are fitted (or none). For practice, train with
`minRows` 40 and `holdoutPercent` at its default of 20. On this log that fits pass, press, reposition, shoot; the sample model scores pass, press, reposition, shoot. The
weights will differ from the sample model's, which came from 2,000 matches. Use `data.add` and `train.save` in a project, or Games, Start in the app.

## Expected results (672 matches, round robin)

| Entrant | Matches | Wins | Losses | Draws | Win share (95% interval) | Score share |
| --- | --- | --- | --- | --- | --- | --- |
| aggressor | 168 | 113 | 32 | 23 | 67% (60% to 74%) | 0.74 |
| rival | 168 | 112 | 34 | 22 | 67% (59% to 73%) | 0.73 |
| gambler | 168 | 111 | 34 | 23 | 66% (59% to 73%) | 0.73 |
| general | 168 | 84 | 44 | 40 | 50% (43% to 57%) | 0.62 |
| baseline | 168 | 90 | 59 | 19 | 54% (46% to 61%) | 0.59 |
| strategist | 168 | 36 | 96 | 36 | 21% (16% to 28%) | 0.32 |
| careful | 168 | 3 | 123 | 42 | 2% (1% to 5%) | 0.14 |
| survivor | 168 | 1 | 128 | 39 | 1% (0% to 3%) | 0.12 |

Baseline: two seats: an even contest gives each side half the wins. Best score share: **aggressor**.

Findings from that run:
- aggressor reverses a decision 27.2 times per match (A to B and straight back)
- gambler reverses a decision 27.0 times per match (A to B and straight back)
- rival reverses a decision 25.4 times per match (A to B and straight back)

## Change it

- Make your own personality from `profiles/careful.json` (traits, prefer, avoid, timing) and add it to the tournament.
- Train a model from your own game's logs (`data.add`, `train.save`).
- Edit `game.json` (numbers in effects, new options, new observations) and save it in a project with `starter.create`.
  An edited game has no sample model of its own, so name one in every bot seat: `"model": {"starter": "sports"}` while the
  options and observations still match, or `"model": {"model": "<your model>"}` once you train your own.
- Export it for your engine with `export.plan`, a person's approval, then `export.apply`.
