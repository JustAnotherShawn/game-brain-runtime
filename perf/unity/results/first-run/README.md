# First run (superseded)

These are the first Unity measurements (26 December 2026, about 11:13 to 11:22 Sydney time), made before the protocol
was tightened. They are kept for the record. Do not compare them with other engines.

Differences from the current protocol:
- The three models were the racing, rpg and survival sample models, so they looked at different rates. Now they are the
  racing model and two copies with every weight times 0.9 and 1.1.
- Staggered starts used the first tick at or before i/n of the look interval. Now it is the first tick at or after.
- `fair` meant that agents on the same model got the same number of looks, within one. Now it means no agent got fewer
  looks than 60 s divided by its look interval, rounded down.
- `model_load_us` was a median of 200 loads (now at least 500). There was no `look_personality_us`.

`JacPerf.first-run.cs` is the script that produced them.
