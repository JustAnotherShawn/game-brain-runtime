# Strategy skirmish starter

Two commanders spend income by plan (economy, infantry rush, armor, air, fortress or balanced) and attack when their army is big enough. Battles resolve together, so neither seat strikes first. The fastest route in.

**The question it answers:** Which plan wins against which, and does the commander switch at the right time?

## The game

- Seats: 2. Each tick lasts 10.0 seconds; a match lasts up to 1200.0 seconds.
- Options: air (Air power), armor (Armored push), balanced (Balanced army), boom (Economic boom), rush (Infantry rush), turtle (Fortress).
- Observations the bot reads: time, army_share, eco_share, base_share, en_inf, en_veh, en_air, en_tow.
- Initiative: simultaneous.

The whole game is in `game.json` (format jac-game-starter/1). Every runtime plays it the same way from the same seed.

## What is in this folder

| File | What it is |
| --- | --- |
| `game.json` | the game; edit it and save it as your own with `starter.create` (spec) |
| `model.json` | the sample model, trained on 2,000 self-play matches |
| `sample-log.jsonl` | 100 self-play matches in the trainer's format, for practice training |
| `profiles/` | the six personalities and `careful.json`, an editable variation of the Strategist (lower risk, more patience, a lean away from rush) |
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
`{"project": "starters", "job": "strategy-test", "spec": <the contents of tournament.json>}` and `job.json` is
`{"project": "starters", "job": "strategy-test"}`. Through an MCP client the same arguments go to `games_project_create`,
`games_arena_start`, `games_arena_status` and `games_arena_report`. Every bot entrant uses the starter's sample model; the baseline plays at random.

## Play and import the replay

- Play the same match again: `jac games match play --args replay-args.json --json`. It gives the same result and
  choices as `replay.json`.
- Import the recorded file into a project so you can page through it, compare a change on the same moments, resimulate
  it and make regression cases: copy `replay.json` into the Games folder, then run `jac games replay import` with
  `{"project": "starters", "if_revision": <the project's revision>, "replay": "strategy-sample", "file": "replay.json"}`
  (`--grant write`). In the app: Games, Replay, then open it from the project.

## Practice training

`sample-log.jsonl` is for practice, not for reproducing `model.json`. With 100 matches some options have too few rows
at the default minimum of 300 rows per option, so fewer options are fitted (or none). For practice, train with
`minRows` 40 and `holdoutPercent` at its default of 20. On this log that fits air, armor, balanced, boom, rush, turtle; the sample model scores air, armor, balanced, boom, rush, turtle. The
weights will differ from the sample model's, which came from 2,000 matches. Use `data.add` and `train.save` in a project, or Games, Start in the app.

## Expected results (672 matches, round robin)

| Entrant | Matches | Wins | Losses | Draws | Win share (95% interval) | Score share |
| --- | --- | --- | --- | --- | --- | --- |
| strategist | 168 | 94 | 7 | 67 | 56% (48% to 63%) | 0.76 |
| general | 168 | 88 | 13 | 67 | 52% (45% to 60%) | 0.72 |
| gambler | 168 | 81 | 28 | 59 | 48% (41% to 56%) | 0.66 |
| rival | 168 | 76 | 28 | 64 | 45% (38% to 53%) | 0.64 |
| aggressor | 168 | 65 | 27 | 76 | 39% (32% to 46%) | 0.61 |
| careful | 168 | 51 | 114 | 3 | 30% (24% to 38%) | 0.31 |
| baseline | 168 | 29 | 139 | 0 | 17% (12% to 24%) | 0.17 |
| survivor | 168 | 18 | 146 | 4 | 11% (7% to 16%) | 0.12 |

Baseline: two seats: an even contest gives each side half the wins. Best score share: **strategist**.

Findings from that run:
- baseline reverses a decision 4.9 times per match (A to B and straight back)
- baseline scores 0.0 of 24 against aggressor (0%, 95% interval 0% to 14%; wins plus shared draws)
- baseline scores 0.0 of 24 against gambler (0%, 95% interval 0% to 14%; wins plus shared draws)

## Change it

- Make your own personality from `profiles/careful.json` (traits, prefer, avoid, timing) and add it to the tournament.
- Train a model from your own game's logs (`data.add`, `train.save`).
- Edit `game.json` (numbers in effects, new options, new observations) and save it in a project with `starter.create`.
  An edited game has no sample model of its own, so name one in every bot seat: `"model": {"starter": "strategy"}` while the
  options and observations still match, or `"model": {"model": "<your model>"}` once you train your own.
- Export it for your engine with `export.plan`, a person's approval, then `export.apply`.
