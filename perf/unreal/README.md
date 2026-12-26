# Performance: Unreal Engine runtime

This folder runs the common protocol in [`../PROTOCOL.md`](../PROTOCOL.md) on the Unreal Engine runtime
(`unreal/JacGameBrain` in this repository, the same bytes the app exports in its Unreal packages).

## Files

| File | What it is |
| --- | --- |
| `JacPerf.cpp` | The measurements: a game module that runs every step of the protocol through the plugin's public API and writes one JSON file |
| `run_perf.py` | Writes a small host project outside the repository, builds it, packages a Win64 Shipping game, runs the protocol three times (and once in the editor) and keeps the JSON files |
| `results/` | `unreal-shipping-run1.json` to `run3.json` (the measured build) and `unreal-editor-game.json` (the editor, for comparison) |

## Which build

The numbers that count are from a **packaged Win64 Shipping game** built with Unreal Engine 5.9.0 (changelist
61469031) by `RunUAT BuildCookRun -clientconfig=Shipping -build -cook -stage -pak -iostore`. Shipping is the fastest
build Unreal gives a shipped game. It cannot write the engine log, so the measurements write their own JSON file.
The plugin keeps exact floating point in every build (`FPSemantics = Precise`), as it does for parity. One extra run
in the editor in game mode (`UnrealEditor-Cmd -game`, Development editor build) is kept for comparison only.

## How to run it

Needs Unreal Engine 5.9 at `%USERPROFILE%\Epic Games\UE_5.9`, Visual Studio 2022 Build Tools and Python 3.10 or later.

```powershell
python run_perf.py                 # build, package, wait for a quiet PC, run three times plus the editor
python run_perf.py --skip-build    # run again on the game already packaged
```

Options: `--work DIR` (scratch folder for the host project and the packaged game, default: a `jac-perf-unreal` folder in your temporary folder),
`--engine DIR`, `--runs N`, `--no-editor`, `--max-load PERCENT` (wait until the average CPU load is at most this,
default 20) and `--max-wait SECONDS` (then run anyway and say so in the JSON). The packaged game can also be run by
hand: `JacPerf-Win64-Shipping.exe -JacPerf=<out.json> -JacPerfBuild="<label>" -nullrhi -unattended`.

## What is measured, and how

Every call is one a game makes: `UJacGameBrainLibrary::LoadModelFromString`, `CreateBrain`, `LoadStarter`,
`CreateStarterMatch`, `PlayMatch`, `UJacBrain::Think`, `SaveState`, `GetStyleJson` and `UJacStarterMatch::Observe`.

- Model: the racing starter's sample model, `starters/models/racing.json` (7 features with bias, 5 options), loaded
  from the file the examples use. Every timed brain is a plain brain (no personality) at difficulty hard;
  `look_personality_us` repeats the look measurement with the strategist preset.
- Clock: `FPlatformTime::Cycles64` (QueryPerformanceCounter, 0.1 microsecond steps on this PC). Every measurement is
  warmed up first. Per-call medians and 99th percentiles are reported as the protocol asks; because one call is
  only a few clock steps long, each per-call figure also has a batch mean (many calls timed in one loop), which is
  the more precise number for calls under a microsecond.
- A look is forced by calling `Think` with the clock at the brain's next look time, read from its `SaveState` before
  each call (outside the timing); a call counts as a look when the next look time moved or the plan changed
  (`looks_counted`). A wait calls `Think` again at the moment of the last look.
- Memory: the process's private bytes (`FPlatformMemory::GetStats().UsedVirtual`, Windows PagefileUsage) before and
  after 1,000 live brains, and before and after 1,000 live copies of the loaded model, each divided by 1,000.
- Scheduling: each tick asks every started brain to `Think`, as a game does each frame, and only that loop is timed.
  The three models are the sample and two copies with every weight times 0.9 and 1.1 (334, 333 and 333 agents).
  Staggered: brain i of n makes its first call at the first tick at or after i/n of one look interval. The time a
  look is due comes from each brain's `SaveState` (`next_think`); every 50 ticks all saves are compared with the times
  kept (`due_check_mismatches`). `fair` is the protocol's test: no agent got fewer looks than 60 s divided by its look
  interval rounded up to whole ticks, rounded down, less one for a staggered start (`looks_expected_min`; a look runs
  in the first tick at or after it is due and the next one is timed from there); `within_one` says whether all agents were within one look of each
  other.
- Full game: `PlayMatch` on the racing starter, seed 7, two brains on the sample model at hard, no recording.
- Overload: 10,000 fresh brains open at time 0, then one tick at their latest next look time calls `Think` on all of
  them, and only those calls are timed; a brain looked when its next look time moved or its plan changed. One
  warm-up repetition, then the median of 21.

## Results (26 December 2026)

Hardware: 12th Gen Intel(R) Core(TM) i9-12900K, 16 cores, 24 logical processors, 128 GB RAM, Windows 11 Pro 10.0.26300 (build 26300). Clock steps:
0.1 microseconds. Other work was running on the PC, so each run waited until the average CPU load was at most 20%:
the loads seen just before the three Shipping runs were 17.6, 19.6, 4.2%. The run with the median `look_us` is run 2 (all three
gave 1.2 microseconds); its numbers:

| Measurement | Value |
| --- | --- |
| model_load_us | 26.0 (p99 87.9) |
| brain_new_us | 2.7 (p99 11.8) |
| brains_1000_ms | 3.12 |
| observe_us | 1.1 (p99 1.6; batch mean 1.27) |
| look_us | 1.2 (p99 2.0; batch mean 1.09) |
| wait_us | 0.5 (p99 0.8; batch mean 0.58) |
| look_personality_us (strategist) | 2.0 (p99 6.8) |
| bytes_per_brain | 3592 |
| model_bytes | 20860 |
| match_ms | 0.278 (p99 0.565), 22 ticks, 79022 ticks per second |
| overload tick_ms (10,000 brains due) | 11.69 (p99 14.16, worst 14.16), all looked: yes |

| Scheduling run (1,000 agents, 600 ticks) | tick_mean_ms | tick_max_ms | looks_busiest_tick | max_delay_s | looks_min | looks_max | expected min | fair |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| one model synchronous | 0.751 | 4.05 | 1000 | 0.0333 | 120 | 121 | 120 | yes |
| one model staggered | 0.717 | 1.91 | 242 | 0.0999 | 119 | 121 | 119 | yes |
| three models synchronous | 0.729 | 3.76 | 1000 | 0.0333 | 120 | 121 | 120 | yes |
| three models staggered | 0.727 | 1.6 | 245 | 0.0999 | 119 | 121 | 119 | yes |

The look interval at hard on this model is 0.467 s, so on 0.1 s ticks a brain looks every 0.5 s: 120 looks in 60 s
(119 when its start is staggered). No scheduling tick came near a 60 fps frame (16.7 ms); the overload tick of
10,000 due brains took about 70% of one. The editor in game mode (comparison only) was about 10 to 50% slower
(look_us 1.3, overload tick_ms 13.5 with a worst repetition of 18.75 ms); its memory counter did not move, so memory is
reported from the Shipping build only.
