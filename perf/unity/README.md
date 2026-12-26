# Unity performance (perf/PROTOCOL.md)

`JacPerf.cs` runs the whole protocol through the runtime's public API and writes one JSON file. It is compiled in the
game's own assembly (Assembly-CSharp), outside the package, so it can only use what a game can use. `PerfBuild.cs` is a
small editor helper: it copies the racing sample model and starter into `StreamingAssets/JacPerf` and builds the Windows
player. The script follows the tightened protocol (plain brains at hard, looks forced at the next look time, three
models made from the sample model, staggered starts at i/n of a look interval, the new `fair`).

## What was measured

- Runtime: `unity/com.neuraframe.jac-game-brain` from this repository (HEAD 69b1e63), package 2.0.0. Its `Runtime/`
  and `Samples~/` folders are byte-identical to the package that Just Another Classifier 0.1.11 rc13 exports.
- Build: Windows x64 player, **release (non-development) build**, Mono scripting backend, Unity 6000.7.1f1
  (d6f3d73be958). This is the fastest build this PC can make. The IL2CPP Windows player variation is not installed
  here and no C++ build tools are present, so IL2CPP was not measured, and nothing was downloaded. The player build
  reported 0 errors and 0 warnings (`results/player-build.txt`).
- Hardware: 12th Gen Intel Core i9-12900K, 16 cores (8 performance + 8 efficiency) and 24 logical processors,
  128 GB RAM (137,438,953,472 bytes, configured at 4000 MT/s), Windows 11 Pro 26H2, build 26300.10251.
- Clock: `System.Diagnostics.Stopwatch` (10,000,000 ticks per second, high resolution). Each call is timed on its own,
  so times under about 0.5 microseconds are close to the clock's 0.1 microsecond step.
- Model: the racing sample model, `starters/models/racing.json` (`jac-game-brain/2`, 7 features including the bias,
  5 options). The Starter Arena sample's copy is the same bytes. The three-model runs use it and two copies with every
  weight multiplied by 0.9 and by 1.1; every agent is fed the same racing observation. `look_personality_us` uses the
  `strategist` preset with the model's option tags.
- Memory: `System.GC.GetTotalMemory(true)` (the Mono managed heap). It works in coarse steps, so `model_bytes`, which is
  only a few kilobytes, moves between runs (4,506 to 5,734 bytes in the current runs). `bytes_per_brain` is stable.

How each measurement is taken (for example, how a look is forced) is written in a `note` field next to it in the JSON.

## How to run it

1. Make a Unity 6000.7.1f1 project. In `Packages/manifest.json`, add
   `"com.neuraframe.jac-game-brain": "file:<this repository>/unity/com.neuraframe.jac-game-brain"`.
2. Copy `JacPerf.cs` to `Assets/Perf/` and `PerfBuild.cs` to `Assets/Editor/`.
3. Build the release player:
   `Unity.exe -batchmode -nographics -projectPath <project> -buildTarget Win64 -quit -executeMethod PerfBuild.Build -perfOut <folder>\JacPerf.exe`
4. Check the PC is quiet, for example with
   `powershell "(Get-Counter '\Processor(_Total)\% Processor Time' -SampleInterval 1 -MaxSamples 5).CounterSamples | Measure-Object CookedValue -Average"`.
5. Run the protocol (about 10 seconds):
   `<folder>\JacPerf.exe -batchmode -nographics -logFile run.log -jacPerf result.json`
6. Run it three times and report the run with the median `look_us`.
7. Optional editor numbers, for comparison only:
   `Unity.exe -batchmode -nographics -projectPath <project> -quit -executeMethod JacPerf.EditorEntry -jacPerf editor.json`

## Results (26 December 2026, tightened protocol)

`results/` holds the three player runs and the CPU load seen before and after each run (`cpu-load-log.txt`).
`results/first-run/` keeps the first measurements, made before the protocol was tightened, with their own note. Other
programs (several Roblox Studio windows) were running on the PC. Each run started only once the average total CPU load
was 15% or less (measured: 13.2%, 13.5% and 7.8%; 13.3%, 6.3% and 15.1% just after). The protocol itself uses one core.

All three runs have the same median `look_us` (1.4 microseconds), so the reported run is run 3, which has the middle
`look_us` p99 (2.6; the other runs have 2.8 and 2.5).

| Measurement | Run 3 (reported) |
| --- | --- |
| `model_load_us` (median of 600) | 26.0 |
| `brain_new_us` | 7.3 |
| `brains_1000_ms` | 12.4 |
| `observe_us` median / p99 | 2.3 / 6.1 |
| `look_us` median / p99 | 1.4 / 2.6 |
| `wait_us` median / p99 | 0.3 / 0.8 |
| `look_personality_us` median / p99 | 2.4 / 7.6 |
| `bytes_per_brain` | 3,273 |
| `model_bytes` | 4,506 |
| `match_ms` median / p99, `ticks`, `ticks_per_second` | 0.86 / 1.40, 26, 30,257 |
| Overload: 10,000 brains due in one tick, `tick_ms` median / p99, `all_looked` | 25.7 / 34.7, yes |

Scheduling, 1,000 agents, 600 ticks of 0.1 s (look interval 0.467 s for every model):

| Run | `tick_mean_ms` | `tick_max_ms` | `looks_busiest_tick` | `max_delay_s` | `looks_min` / `looks_max` | `fair` |
| --- | --- | --- | --- | --- | --- | --- |
| One model, synchronous | 0.69 | 4.71 | 1,000 | 0.033 | 120 / 121 | true |
| One model, staggered | 0.69 | 1.99 | 247 | 0.033 | 119 / 121 | true |
| Three models, synchronous | 0.69 | 4.66 | 1,000 | 0.033 | 120 / 121 | true |
| Three models, staggered | 0.71 | 1.85 | 247 | 0.033 | 119 / 121 | true |

`fair` follows the protocol's rule: no agent got fewer looks than the run length divided by its look interval rounded
up to whole ticks, rounded down, less one for a staggered start. A look due at 0.467 s can only run in the next 0.1 s
tick, at 0.5 s, so 120 looks are owed (119 with a staggered start). Every look that came due ran in the first tick at or
after its due time (`max_delay_s` is 0.033 s, less than one tick). The `fair` fields in the three result files were
**recomputed** from their recorded `looks_min` after the protocol changed (each file's `fair_note` says so). They were
not remeasured: the runs themselves are unchanged.

No scheduling tick reached 16.7 ms, one frame at 60 frames per second. The overload tick (10,000 looks at once) took
about 24 to 26 ms (median), which is longer than one such frame. Staggering the first looks cut the worst tick by more
than half.
