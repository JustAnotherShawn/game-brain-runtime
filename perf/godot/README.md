# Godot performance measurements

`perf_godot.gd` runs the whole common protocol ([../PROTOCOL.md](../PROTOCOL.md)) once on the Godot runtime and
writes one JSON file. It uses only the add-on's public API (`JacBrain`, `JacPersonality`, `JacStarter`, `JacSim`)
from this repository's `godot/addons/jac_game_brain`, the same bytes the app exports in a Godot package.

## Which build

The fastest build Godot offers a shipped game is an exported release build, which needs Godot's export templates.
No export templates are installed on the measuring PC (`%APPDATA%\Godot\export_templates` is empty) and nothing was
downloaded, so these results come from the **official Godot 4.7.2 editor binary run headless**
(`Godot_v4.7.2-stable_win64_console.exe`, `4.7.2.stable.official.ed1daf0bf`). The editor binary keeps debug features
on, so an exported release build should be at least as fast; treat these numbers as an upper bound for a shipped
game. The script reports the build it ran in (`build`), so a run inside an exported release build says so itself.

## How to run

From the repository root, with the Godot 4.7.2 console executable (import the project once first):

    godot --headless --path godot --import
    godot --headless --path godot -s <full path to>/perf/godot/perf_godot.gd -- --out <full path to>/run-1.json --load "<what the CPU load was>"

One run takes about 30 to 60 seconds. Run it three times with nothing else heavy running, check the CPU load before each
run (for example `Get-CimInstance Win32_Processor | Select LoadPercentage` sampled a few times) and pass what you saw
with `--load`. Report the run with the median `look_us`. The three runs kept here are in `results/` (each records
the load seen just before and just after it).

## What each number means and how it is made

- **Model and brains.** The Racing sample model (`starters/models/racing.json`: 7 features with the bias, 5 options,
  pace 28 s). Every timed brain is a plain brain at difficulty hard: `JacBrain.create(model, {difficulty: "hard",
  seed})`, which looks again every 0.467 s (hard's 20 s scaled by the 28 s pace). `look_personality_us` repeats the
  look measurement with `profile: JacPersonality.preset("strategist")` and the sample model's tags.
- **Clock.** `Time.get_ticks_usec()`, Godot's monotonic clock, in whole microseconds. Calls shorter than a few
  microseconds are timed in batches of 10; each batch's mean per call is one sample. Every measurement is warmed up
  first. Medians and 99th percentiles are over all samples.
- **init.** `model_load_us`: `JacBrain.load_model(file)` (read and parse the JSON), median of 600. `brain_new_us`:
  median of 1,000 single constructions. `brains_1000_ms`: 1,000 constructions in a row, median of 5.
- **preprocess.** `observe_us`: `JacStarter.observe(0)` on a Racing match (the call `JacSim` makes per acting side),
  20,000 calls.
- **inference.** `look_us`: before each `think` the clock is set to the brain's next look time (`next_think`), so
  every call scores the options; a call counts as a look when `next_think` moved or the plan changed. `wait_us`:
  `think` again at the time of the last look, which returns at once (`next_think` and the plan stay the same).
  100,000 calls each, observations recorded from one Racing match used in turn.
- **memory.** `OS.get_static_memory_usage()`, Godot's own allocator counter, before and after loading one model and
  before and after 1,000 plain brains that stay alive (each after its opening decision). This counter only counts in
  builds with debug features (the editor binary does).
- **scheduling.** 1,000 agents on one model, and 1,000 across three models (the sample model and copies with every
  weight times 0.9 and 1.1: 334, 333, 333), 600 ticks of 0.1 s. Every agent's `think` is called every tick with a
  recorded observation; a tick's time covers its `think` calls only (the counting is done outside the timed part).
  Synchronous: every brain makes its first call at 0. Staggered: brain i of n makes its first call i/n of one look
  interval after the start. A look is a call after which `next_think` moved or the plan changed; the delay is the tick
  time minus the time the look was due. `looks_min` and `looks_max` are the fewest and most looks any agent got.
  `fair` is true when no agent got fewer looks than the ticks allow: a look runs in the first tick at or after it is
  due and the next is timed from there, so the interval a 0.1 s tick loop gets is the look interval rounded up to
  whole ticks (0.467 s becomes 0.5 s); 60 s divided by that, rounded down, is 120 looks, less one for a staggered
  start (`fair_needs_at_least`). The three result files were recomputed for this rule from their recorded `looks_min`
  after the runs (no rerun).
  Agents can get more: when a better plan is held only by the commitment, the brain looks again the moment the
  commitment ends (`early_looks_per_agent_min/max`). Extra fields list how many ticks took longer than a 60 fps frame
  (16.7 ms) and how many looks those ticks held.
- **full_game.** `JacSim.play` of Racing at seed 7 with both seats a plain hard brain on the sample model (seeds 14
  and 15), median of 25 plays after 5 warm-ups; `ticks_per_second` = ticks / median match time.
- **overload.** 21 repetitions after one warm-up, each with 10,000 fresh plain brains that all open at 0, so all are
  due at once at their next look time; the tick at that time calls `think` on every brain. `tick_ms` is the median,
  and `all_looked` is true when every brain looked in every repetition.

## Measuring PC

12th Gen Intel Core i9-12900K (16 cores: 8 performance and 8 efficient, 24 threads), 127.69 GiB RAM
(137,107,681,280 bytes), Windows 11 Pro 10.0.26300 (build 26300). The script also records what Godot reports
(`OS.get_processor_name`, `OS.get_processor_count`, `OS.get_memory_info`; Godot names the OS "Windows 10.0.26300").
The PC was shared with other work while measuring; each run started only after the CPU load had settled (the runs
waited for an average of 30% or less over 18 s with no sample above 50%; with the other helpers' programs open the
PC idled near 20 to 25%), and the load seen before and after is in
each JSON file.

## Results kept here

`results/run-1.json`, `run-2.json` and `run-3.json` are the current runs (plain brains, this protocol).
`results/first-run-personality/` holds the first three runs, made with the `rival` personality under the earlier
protocol; they are kept for the record and are not comparable with the other engines.
