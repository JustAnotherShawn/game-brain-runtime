# Performance protocol

Every runtime is measured the same way, through its public API only, so the numbers can be compared and anyone can
rerun them. Each engine folder here holds one script that runs the whole protocol and writes one JSON file.

## Inputs

- Model: the Racing sample model shipped with the runtime (`starters/models/racing.json`). Record its feature count
  and option count.
- Brains: every timed brain is a plain brain (no personality) at difficulty hard, so all engines measure the same
  thing. One extra number, `look_personality_us`, repeats the look measurement with the `strategist` preset.
- Three models: the sample model plus two copies with every weight multiplied by 0.9 and by 1.1.
- Starter match: the Racing starter, seed 7, both seats on the sample model, difficulty hard, as the runtime's own
  starter runner plays it.
- Clock: the engine's highest-resolution monotonic clock. Warm up each measurement before timing it. Report the
  median and the 99th percentile; never a single run.

## Measurements

1. `init`: parse or load the model (`model_load_us`, median of at least 500 loads), then construct one brain on the loaded model
   (`brain_new_us`, median of 1,000 constructions), then construct 1,000 brains (`brains_1000_ms`).
2. `preprocess`: build one observation for one agent the way the starter does (`observe_us`, median and p99 over at
   least 10,000 calls).
3. `inference`: one `think` call that really looks at the options (`look_us`), and one `think` call that returns at
   once because the brain is waiting or committed (`wait_us`); median and p99 over at least 100,000 calls each. Force a
   look by calling `think` with the clock at the brain's next look time; a call counts as a look when the next look
   time moved or the plan changed. Also `look_personality_us` (see Brains).
4. `memory`: bytes held per brain, from the engine's own memory counter before and after constructing 1,000 brains
   that stay alive (`bytes_per_brain`), and the bytes of one loaded model (`model_bytes`). Say which counter was used.
5. `scheduling`: 1,000 agents on one shared model, then 1,000 agents across three models (334, 333, 333), each run
   for 600 ticks at 0.1 s per tick, in two arrangements: `synchronous` (every brain starts at time 0) and `staggered`
   (brain i of n makes its first call i/n of one look interval after the start). For each of the four runs report the mean and
   the worst time of one whole tick (`tick_mean_ms`, `tick_max_ms`), how many looks happened in the busiest tick
   (`looks_busiest_tick`), the largest delay between the time a look was due and the tick it ran in (`max_delay_s`),
   the fewest and the most looks any one agent got (`looks_min`, `looks_max`), and `fair`: true when no agent got
   fewer looks than the ticks allow. A look runs in the first tick at or after it is due and the next one is timed
   from there, so the look interval rounded up to whole ticks is what a tick-driven game gets: `fair` compares
   `looks_min` with the run length divided by that rounded interval, rounded down, less one for a staggered start.
   An agent can get more: a brain whose better plan was held by its commitment looks again when the commitment ends.
6. `full_game`: play the starter match to its end with the runtime's own runner (`match_ms`, median of at least 20
   plays) and report `ticks` and `ticks_per_second`.
7. `overload`: one tick in which 10,000 brains are all due at once: its time (`tick_ms`, median of at least 21
   repetitions with fresh brains after one warm-up), and confirm that every due
   brain looked in that tick (`all_looked`): the runtime never drops or defers a due look by itself.

## Output

One JSON object: `engine`, `engine_version`, `runtime_version`, `build` (for example editor, exported release build,
packaged shipping build, interpreter), `hardware` (CPU model, cores, RAM, OS), `date`, `model` (features, options), and
one object per measurement above with the named fields. Times in the unit the field name says.

## Rules

- Public API only: the same calls a game makes. No private fields, no engine internals.
- Measure the fastest build the engine offers a shipped game (release or shipping), and say so. If only the editor or
  an interpreter can be measured, say that.
- Nothing else heavy running during the measurement. Run the whole protocol three times and report the run with the
  median `look_us`; keep all three JSON files.
