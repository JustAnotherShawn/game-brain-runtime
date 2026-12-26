# Performance

How fast the Game Brain runtimes decide, measured the same way in every runtime, with scripts you can rerun.
The method is in [PROTOCOL.md](PROTOCOL.md). Each engine folder here holds its script, a README that says how to
run it, and the result files these numbers come from.

## What was measured

One PC: 12th Gen Intel Core i9-12900K (16 cores, 24 threads), 128 GB RAM, Windows 11 Pro build 26300. Your players' hardware is different, so treat these as a guide to scale, not a promise,
and rerun the scripts on the hardware you ship for. Three runs per runtime; the table shows the middle run.
A time shown as one number is the median, unless the row says worst.

| Engine | Build measured |
| --- | --- |
| Godot 4.7.2 | editor binary, headless (no export templates were installed, so a release build should be at least this fast) |
| Roblox Studio 0.751 | local test server in Studio (a live Roblox server runs on other hardware) |
| Unity 6000.7.1f1 | Windows release player, Mono |
| Unreal Engine 5.9 | packaged Win64 Shipping build |
| JavaScript, Node.js 26.4 | Node.js release build, run from the command line |
| JavaScript, Chrome 159 | headless Chrome on a cross-origin isolated page (other pages get a coarser clock) |

The model is the Racing sample model (7 inputs, 5 options). Every timed bot is a plain brain on hard, which looks
at the match every 0.467 s for this model. A tick is 0.1 s of game time.

| Measurement | Godot 4.7.2 | Roblox Studio 0.751 | Unity 6000.7.1f1 | Unreal Engine 5.9 | JavaScript, Node.js 26.4 | JavaScript, Chrome 159 |
| --- | --- | --- | --- | --- | --- | --- |
| Load a model, microseconds | 217 | 45.8 | 26.0 | 26.0 | 2.9 | 2.0 |
| Make one brain, microseconds | 18.0 | 2.1 | 7.3 | 2.7 | 0.92 | 0.84 |
| Make 1,000 brains, milliseconds | 21.02 | 3.25 | 12.37 | 3.12 | 1.39 | 0.89 |
| Build one observation, microseconds (median / 99th percentile) | 10.5 / 29.0 | 1.1 / 4.0 | 2.3 / 6.1 | 1.1 / 1.6 | 0.27 / 0.87 | 0.22 / 0.26 |
| One look, microseconds (median / 99th percentile) | 9.3 / 23.2 | 1.1 / 4.1 | 1.4 / 2.6 | 1.2 / 2.0 | 0.51 / 1.7 | 0.45 / 0.56 |
| One look with the Strategist personality, microseconds | 12.8 | 1.4 | 2.4 | 2.0 | 0.69 | 0.62 |
| One call that is not a look, microseconds | 0.40 | 0.10 | 0.30 | 0.50 | 0.02 | 0.02 |
| Memory per brain, bytes | 4,943 | 2,960 | 3,273 | 3,592 | 784 | 429 |
| One Racing starter match, milliseconds | 5.04 | 0.59 | 0.86 | 0.28 | 0.42 | 0.22 |
| 1,000 bots starting together: average / worst tick, milliseconds | 3.43 / 16.93 | 0.37 / 3.13 | 0.69 / 4.71 | 0.75 / 4.05 | 0.17 / 3.35 | 0.13 / 3.08 |
| 1,000 bots with staggered starts: average / worst tick, milliseconds | 3.58 / 7.92 | 0.36 / 0.67 | 0.69 / 1.99 | 0.72 / 1.91 | 0.14 / 0.63 | 0.11 / 0.69 |
| 1,000 bots on three models, staggered: worst tick, milliseconds | 5.30 | 0.75 | 1.85 | 1.60 | 2.12 | 0.48 |
| Most looks in one tick (together / staggered) | 1,000 / 338 | 1,000 / 297 | 1,000 / 247 | 1,000 / 242 | 1,000 / 297 | 1,000 / 297 |
| Longest wait for a due look, seconds | 0.100 | 0.033 | 0.033 | 0.100 | 0.033 | 0.033 |
| Looks per bot in 60 s (fewest to most, staggered) | 129 to 160 | 119 to 121 | 119 to 121 | 119 to 121 | 119 to 121 | 119 to 121 |
| Every bot got its looks | yes | yes | yes | yes | yes | yes |
| 10,000 bots due in one tick, milliseconds | 94.8 | 15.8 | 25.7 | 11.7 | 7.7 | 5.4 |
| All 10,000 looked in that tick | yes | yes | yes | yes | yes | yes |

Result files: `godot/results/run-3.json`, `roblox/results/studio-run2.json`, `unity/results/unity-player-release-run3.json`, `unreal/results/unreal-shipping-run2.json`, `javascript/results/node-run1.json`, `javascript/results/chrome-run3.json`.

The Godot script feeds each bot the changing inputs of a recorded match, while the other scripts feed a steady
input. With changing inputs a bot more often finds a better plan while it is still committed to its current one,
and it looks again the moment that commitment ends, so the Godot bots look more often. A due look ran within one
tick in every engine.

Memory is read from each engine's own counter, and the counters do not count the same things, so compare memory
within an engine, not across engines. The Roblox figures come from a Studio test on this PC. A browser's clock is
coarse, so the JavaScript times are averages over batches of calls.

## Budgets

These are the targets the runtimes are built to, checked against the measurements above on this PC. A target is
compared with the median of the measurement unless it says worst, so a single slow tick can exceed it.

| Budget | Target | Result |
| --- | --- | --- |
| One look | At most 25 microseconds in Godot (GDScript), at most 5 microseconds in Roblox, Unity, Unreal Engine and JavaScript | Met in all |
| A call that is not a look | At most 1 microsecond | Met in all |
| 1,000 bots with staggered starts | No tick longer than one 60 fps frame (16.7 ms) | Met in all, in every run |
| Memory | At most 8 KB per plain brain | Met in all |
| A full Racing starter match | At most 10 ms | Met in all |
| A look that is due | Never dropped and never put off by the runtime | Met in all: with 10,000 bots due in one tick, all 10,000 looked |

## Limits and what happens past them

A brain only works when your game calls `think`, and a call that is not a look costs almost nothing. The cost
is in the looks, and it adds up when many bots look in the same tick.

- **Bots that start together look together.** With 1,000 bots that all start at the same moment, every look lands
  in the same tick. In Godot that one tick took 15 to 17 ms across the runs, a whole 60 fps frame. In the other
  runtimes it took 2 to 5 ms.
- **Stagger the starts.** Starting bot i of n a fraction i/n of one look interval after the first spreads the
  looks out: the busiest tick drops from 1,000 looks to between 240 and 340, and the worst tick falls by half or
  more.
- **Past the limit the runtime does not drop work.** A look that is due always runs on the next `think` call, so
  an overloaded tick shows up as a long frame, not as a bot that silently stops deciding. Ten thousand bots due
  in one tick took the median time shown in the table; single ticks ran longer, so even where the median is
  under one 60 fps frame, do not plan for 10,000 looks in a frame.
- **If you need more bots than one frame allows**, call `think` for only part of them each frame. A look stays
  due until the bot is called, so the bots you skip decide a frame or two later and none is lost.
- **Personalities cost a little more per look**, as the table shows, and teams add the cost of each member's
  observation.

## Rerun it

Each engine's README gives the exact steps. In short: Godot runs `perf/godot/perf_godot.gd` headless; Roblox
runs `perf/roblox/perf.luau` in a local place or with Lune; Unity builds a release player with
`perf/unity/PerfBuild.cs` and runs `JacPerf.cs`; Unreal Engine builds and packages with
`perf/unreal/run_perf.py`; JavaScript runs `perf/javascript/perf.mjs` with Node.js and, through
`perf/javascript/run-chrome.mjs`, in headless Chrome. Run each three times on a quiet PC and report the middle run.
