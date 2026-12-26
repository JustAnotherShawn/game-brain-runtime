# Roblox runtime: performance measurements

`perf.luau` runs the whole protocol in `perf/PROTOCOL.md` (the tightened version: plain brains) against the Roblox runtime, `roblox/JacGameBrain.luau`. It uses only the public API a game uses and writes one JSON object per run. The same script runs in Roblox Studio and in Lune.

## Run it in Roblox Studio (server side)

1. Make a local place. Do not use a published game. In ServerStorage, add:
   - a ModuleScript `JacGameBrain` holding `roblox/JacGameBrain.luau`;
   - a ModuleScript `Perf` holding `perf/roblox/perf.luau`;
   - a Folder `PerfData` with two StringValues: `RacingModel` (the text of `starters/models/racing.json`) and `RacingSpec` (the text of `starters/racing.json`).
2. Press Play. On the Server data model (the command bar in Server view, or a server Script), run:
   ```lua
   print(require(game.ServerStorage.Perf)({ label = "studio-run1", hardware = "<CPU, cores, RAM, OS>", cpu_load_before_percent = 9 }))
   ```
3. The call returns the JSON text and prints it. A server cannot write files, so save the printed text as `results/studio-run1.json`. A run takes about a minute, and Studio is busy for most of that time.

## Run it in Lune

From the repository root:

```
lune run perf/roblox/perf.luau lune-run1
```

This writes `perf/roblox/results/lune-run1.json` and prints the same text. Three optional environment variables fill fields in the JSON:
- `PERF_ENGINE_VERSION` (for example `lune 0.11.1`);
- `PERF_HARDWARE`;
- `PERF_CPU_LOAD`, the CPU load you saw just before the run.

## How each number is taken

- **Brains.** Every timed brain is a plain brain at difficulty hard on the Racing sample model (7 features including the bias, 5 options): `Brain.new(model, "hard", { seed })`. `look_personality_us` repeats the look measurement with the `strategist` preset.
- **Next look time.** Read from the documented save of a brain, `brain:state().next_think`, outside the timed call.
  - A look is forced by calling `think` with the clock at that time.
  - A call counts as a look when `next_think` moved or the plan (`current`) changed.
  - Wait calls use a clock time before the next look.
  - `looked_calls` and `waiting_calls` confirm all 100,000 calls of each kind.
- **Three models.** The sample model plus two copies with every weight multiplied by 0.9 and by 1.1, split 334, 333 and 333.
- **Scheduling.** Every started agent calls `think` every 0.1 s tick for 600 ticks with one shared observation (`preprocess` measures building an observation). The first call opens the brain and counts as a look.
  - **Synchronous:** every brain makes its first call at time 0.
  - **Staggered:** brain i of n makes its first call in the first tick at or after i/n of one look interval.
  - **fair:** `looks_min` must be at least `looks_needed`. That is the run length divided by the look interval rounded up to whole ticks, rounded down, less one for a staggered start. A look runs in the first tick at or after it is due, and the next look is timed from there. So the 0.467 s interval becomes 0.5 s, which gives 120 looks in 60 s, or 119 when staggered.
- **Overload.** Each of 21 repetitions uses 10,000 fresh brains that open at time 0. One tick runs with the clock at their next look time. A warm-up repetition comes first and is not counted.
- **Memory.** Measured with `gcinfo()`, the Luau heap in kilobytes. Neither Roblox nor Lune lets a script force a collection, so each sample is the heap growth while the objects are made and kept alive. The collector can run in between, which makes single samples noisy.
  - `bytes_per_brain` is the median of 9 samples of 1,000 brains. It was steady at about 2,960 bytes in every run.
  - The single 10,000-brain sample is less reliable, because the collector ran during it.
- **Times.** Taken with `os.clock`; every measurement is warmed up first.

## Builds and hardware

**Roblox Studio** runs the measurement in the editor: a Studio playtest on the Server data model, which is a local test server on this PC. Roblox offers no way to time a shipped game on your own machine. A live Roblox server runs on Roblox's hardware, which differs from this PC, so these are this PC's numbers.

**Lune** is the Luau VM outside Roblox, an interpreter. Its numbers are labeled separately.

## Results (26 December 2026)

- **Hardware:** 12th Gen Intel Core i9-12900K, 16 cores (8 performance, 8 efficient), 24 logical processors, 128 GB RAM, Windows 11 Pro build 26300, 64-bit.
- **Engines:** Roblox Studio 0.751.0.7511605; Lune 0.11.1.
- **CPU load:** other work shares this PC. Before each run, the person running it waited until the total CPU load (Windows counter "Processor(_Total)\% Processor Time") averaged under 12% over 10 seconds. The loads seen were 7.1% to 11.5%, and each file records its own.
- **`fair` correction:** studio-run1 and the three Lune runs were taken just before the `fair` correction in the protocol. Their `fair` and `looks_needed` were recomputed from the recorded `looks_min` (marked `fair_recomputed`). Nothing else changed.

All three runs of each build gave the same median `look_us`. The run with the middle `look_p99_us` is reported: studio run 2 and Lune run 3.

| Field | Studio server (run 2) | Lune (run 3) |
| --- | --- | --- |
| model_load_us (median / p99, 600 loads) | 45.8 / 113.3 | 52.3 / 118.2 |
| brain_new_us (median / p99) | 2.1 / 15.1 | 1.9 / 6.7 |
| brains_1000_ms | 3.25 | 2.82 |
| observe_us (median / p99) | 1.1 / 4.0 | 1.3 / 4.3 |
| look_us (median / p99) | 1.1 / 4.1 | 1.3 / 3.7 |
| wait_us (median / p99) | 0.1 / 0.2 | 0.1 / 0.2 |
| look_personality_us (median / p99) | 1.4 / 6.4 | 1.6 / 6.4 |
| bytes_per_brain | 2,960 | 2,976 |
| model_bytes | 4,035 | 4,076 |
| one model, synchronous: tick mean / max (ms) | 0.367 / 3.13 | 0.401 / 2.54 |
| one model, staggered: tick mean / max (ms) | 0.356 / 0.67 | 0.396 / 1.90 |
| three models, synchronous: tick mean / max (ms) | 0.355 / 2.22 | 0.372 / 2.56 |
| three models, staggered: tick mean / max (ms) | 0.365 / 0.75 | 0.396 / 1.21 |
| looks in the busiest tick (synchronous / staggered) | 1,000 / 297 (296 with three models) | same |
| max_delay_s (all four) | 0.0333 | 0.0333 |
| looks_min / looks_max (synchronous) | 120 / 121 | 120 / 121 |
| looks_min / looks_max (staggered) | 119 / 121 | 119 / 121 |
| fair (all four, needed 120 synchronous, 119 staggered) | yes | yes |
| match_ms (median / p99), 22 ticks | 0.590 / 0.802 | 0.538 / 1.025 |
| ticks_per_second | 37,285 | 40,911 |
| overload tick_ms (median / p99 of 21) | 15.8 / 19.3 | 18.4 / 25.9 |
| overload all_looked | yes | yes |

**Scheduling.**
- The plain brain's look interval is 0.467 s: hard difficulty at the model's pace of 28 s.
- With 1,000 agents, no tick in any run took longer than a 60 fps frame (16.7 ms). The worst was 3.2 ms on the Studio server and 4.0 ms in Lune, both in ticks where all 1,000 brains looked at once.
- `max_delay_s` is 0.033 s. That is the gap between the 0.467 s interval and the 0.5 s it rounds to on 0.1 s ticks.

**Overload.**
- One tick in which 10,000 plain brains are all due takes about one 60 fps frame on this PC.
- On the Studio server the median was 15.8 ms over 21 repetitions (just under 16.7 ms), and some repetitions went over: the p99 was 19.3 ms.
- In Lune the median was 18.4 ms, over a frame.
- Every due brain looked in that tick.
- A game with thousands of bots should stagger their first looks, as the staggered arrangement does. Staggering cut the busiest tick from 1,000 looks to under 300.

**Earlier run.** `results/first-run-personality/` keeps the first runs, measured with Strategist personality brains before the protocol was tightened, plus the script that made them (`perf-first-run.luau.txt`). Those numbers do not compare with other engines.
