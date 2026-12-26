# JavaScript runtime: performance measurements

`perf.mjs` runs the whole protocol in `perf/PROTOCOL.md` (the tightened version: plain brains) against the JavaScript runtime in `javascript/`. It uses only the calls a game makes and writes one JSON object per run. The same script runs in Node.js and in a browser page.

The runtime's own `javascript/scripts/benchmark.mjs` was not used, because it runs only in Node.js and differs from the protocol in two places. It times every call alone, which a browser's clock cannot resolve. It also starts staggered brains on whole ticks instead of at i/n of one look interval.

## Run it in Node.js

From the repository root:

```
node --expose-gc perf/javascript/perf.mjs node-run1
```

This writes `perf/javascript/results/node-run1.json` and prints the same text. `--expose-gc` lets the memory step force a collection; without it, memory is not measured.

## Run it in Chrome

From the repository root:

```
node perf/javascript/run-chrome.mjs chrome-run1
```

This serves `perf/javascript/perf.html` and the runtime on 127.0.0.1. It runs the page in headless Chrome on a fresh temporary profile, writes `perf/javascript/results/chrome-run1.json` and closes the browser.

- `CHROME` names the browser executable. The default is the usual Windows install path.
- The page is served with COOP and COEP headers, so it is cross-origin isolated and gets the finer browser clock.
- Chrome starts with `--js-flags=--expose-gc` and `--enable-precise-memory-info`, for the memory step only.

Both commands read two optional environment variables: `PERF_HARDWARE` and `PERF_CPU_LOAD`, the CPU load you saw just before the run.

## How each number is taken

- **Brains.** Every timed brain is a plain brain at difficulty hard on the Racing sample model (7 features including the bias, 5 options): `new Brain(model, 'hard', seed)`. `look_personality_us` repeats the look measurement with the `strategist` preset and the model's option tags.
- **Clock.** `performance.now()` in both environments. Each file records the smallest step the clock took (`clock.step_us`):
  - about 0.3 µs in Node.js;
  - 5 µs in Chrome on the cross-origin isolated page (without isolation, Chrome coarsens it to 100 µs).
- **Groups.** One look takes well under a microsecond, so a single call cannot be timed in a browser. Every per-call time is therefore the mean of a timed group of calls.
  - **Minimum.** Every timed group lasts at least 100 clock steps and at least 50 µs: 50 µs in Node.js and 500 µs in Chrome (`clock.minimum_group_us`).
  - **Calibration.** The group size comes from timing whole groups. The size grows until one complete group lasts the minimum with 25% to spare.
  - **Check.** Then the scenario is timed in at least 21 groups, and every group is checked against the minimum. If any group falls short (code usually gets faster once it is optimized), all of those groups are discarded, the size grows, and the scenario is timed again.
  - **Reporting.** The median and the 99th percentile are taken over the groups. The 99th percentile of group means is much smaller than the 99th percentile of single calls.
  - **Per-scenario record.** Each scenario's `timing` object records `calls_timed`, `group_size`, `groups`, `shortest_group_us`, `median_group_us` and `every_group_met_minimum`. It also records `warmup_calls` and `calibration_calls`, which include discarded groups and are never timed. `inference.calls_made` counts every call of each kind, timed or not; each of them was checked.
  - **Single calls.** Node.js also reports single-call times (`single_call`), timed one call at a time like the other engines. Those are the numbers to compare with them.
- **Next look time.** Read from the brain's `next_think` property just before each call. It is the same value `brain.state().next_think` returns; `state()` itself copies the receipt story, which would add its cost to the timed group.
  - A look is forced by calling `think` with the clock at that time.
  - A call counts as a look when `next_think` moved or the plan (`current`) changed. That check runs inside the timed group and costs a few nanoseconds.
  - Wait calls use a clock time before the next look.
  - `all_calls_looked`, `all_calls_waited` and `all_personality_calls_looked` confirm every call of each kind.
- **Three models.** The sample model plus two copies with every weight multiplied by 0.9 and by 1.1, split 334, 333 and 333.
- **Scheduling.** Every started agent calls `think` every 0.1 s tick for 600 ticks with one shared observation (`preprocess` measures building an observation). The first call opens the brain and counts as a look.
  - **Synchronous:** every brain makes its first call at time 0.
  - **Staggered:** brain i of n makes its first call in the first tick at or after i/n of one look interval.
  - **fair:** the same rule as in the protocol. The 0.467 s interval becomes 0.5 s on 0.1 s ticks, so 120 looks are needed in 60 s, or 119 when staggered.
  - Each tick time is a single reading of the clock around the whole tick. A tick takes about 0.1 ms, which is about 20 clock steps in Chrome, so Chrome tick times carry an error of about one 5 µs step.
- **Full game.** `play` (the runtime's own runner) on Racing, seed 7, both seats the sample model on hard.
- **Overload.** Each of 21 repetitions uses 10,000 fresh brains that open at time 0. One tick runs with the clock at their next look time. A warm-up repetition comes first and is not counted.
- **Memory.** Each sample forces a collection, reads the heap, makes 1,000 brains (or 100 parsed models) that stay alive, forces a collection and reads the heap again. Each sample runs in its own function call, so nothing from the previous sample is still held. `bytes_per_brain` and `model_bytes` are medians of 9 samples.
  - Node.js: `process.memoryUsage().heapUsed`.
  - Chrome: `performance.memory.usedJSHeapSize`, made precise by `--enable-precise-memory-info`.
  - Chrome stores object references in half the space (pointer compression), while Node.js builds do not. That is most of the difference in bytes per brain.

## Builds and hardware

**Node.js** is the release build of Node.js 26.4.0 (V8 14.6), run from the command line.

**Chrome** is the release build of Chrome 159.0.8154.112, run headless on the same PC. A page in a visible window can be slower: other tabs, rendering and power saving all share the machine.

Both are the builds a shipped JavaScript game runs on: a Node.js server, or a player's browser.

## Results (26 December 2026, second measurement)

The first six runs (13:44 to 13:45) timed groups shorter than the stated minimum. They are kept, with a note, in `results/first-run-short-groups/`. The runs below replace them.

- **Hardware:** 12th Gen Intel Core i9-12900K, 16 cores (8 performance, 8 efficient), 24 logical processors, 128 GB RAM, Windows 11 Pro build 26300, 64-bit.
- **CPU load:** before each run the total CPU load (Windows counter "Processor(_Total)\% Processor Time") averaged under 12% over 10 seconds. The loads seen were 6.0% to 7.6%, and each file records its own.
- **Runs:** three runs in each environment, alternating Node.js and Chrome, 14:19 to 14:20 Sydney. By the protocol, the reported run is the one with the median `look_us`:
  - `node-run1`: 0.506 µs (the runs gave 0.504 to 0.510);
  - `chrome-run3`: 0.453 µs (the runs gave 0.443 to 0.454).
- **Checks:** in all six runs, every timed group met its minimum, every call of each kind was confirmed, all four scheduling runs were fair, and every due brain looked in the overload tick.

**Budgets are compared with medians.** Each row gives the median and, where the protocol asks for it, the 99th percentile beside it. A median is a typical cost, not a bound for every call or every tick. For example, the Chrome overload tick has a median of 5.4 ms but a 99th percentile of 14.0 ms.

| Measurement | Node.js (node-run1): median / p99 | Chrome (chrome-run3): median / p99 |
| --- | --- | --- |
| `look_us` (group means) | 0.506 / 1.706 | 0.453 / 0.557 |
| `look_us`, single calls | 0.5 / 1.0 | not resolvable |
| `wait_us` (group means) | 0.023 / 0.075 | 0.016 / 0.029 |
| `look_personality_us` (group means) | 0.691 / 3.049 | 0.620 / 1.103 |
| `model_load_us` | 2.902 / 16.85 | 2.016 / 3.317 |
| `brain_new_us` | 0.915 / 2.966 | 0.842 / 2.845 |
| `brains_1000_ms` | 1.394 / 1.657 | 0.885 / 0.960 |
| `observe_us` | 0.268 / 0.869 | 0.224 / 0.255 |
| `match_ms` (Racing, 22 ticks) | 0.422 / 0.824 | 0.224 / 0.299 |
| `overload` `tick_ms`, 10,000 brains | 7.667 / 8.434 | 5.415 / 14.010 |
| `bytes_per_brain` (median of 9) | 784 | 429 |
| `model_bytes` (median of 9) | 961 | 646 |
| Scheduling, mean tick of the four runs (ms) | 0.143 to 0.167 | 0.113 to 0.127 |
| Scheduling, worst tick of the four runs (ms) | 3.351 | 3.080 |
| Scheduling, worst staggered tick (ms) | 2.118 | 0.690 |
| `fair` in all four runs | yes (120 / 119) | yes (120 / 119) |
| `all_looked` (overload) | yes | yes |

Shortest timed group per scenario in the reported runs. The minimum is 50 µs in Node.js and 500 µs in Chrome.

| Scenario | Node.js: shortest group, µs (group size × groups = calls timed) | Chrome: shortest group, µs (group size × groups = calls timed) |
| --- | --- | --- |
| model load | 57.0 (20 × 30 = 600) | 585 (315 × 21 = 6,615) |
| brain construction | 58.7 (71 × 21 = 1,491) | 525 (796 × 21 = 16,716) |
| observe | 60.4 (239 × 84 = 20,076) | 620 (2,995 × 21 = 62,895) |
| look | 62.8 (127 × 788 = 100,076) | 630 (1,535 × 66 = 101,310) |
| wait | 61.9 (2,780 × 36 = 100,080) | 620 (40,231 × 21 = 844,851) |
| look with the Strategist | 62.8 (93 × 1,076 = 100,068) | 505 (920 × 109 = 100,280) |
| full match | 276.8 (1 × 30 = 30) | 785 (4 × 21 = 84) |
