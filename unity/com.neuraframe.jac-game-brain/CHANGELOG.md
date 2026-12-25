# Changelog

## 2.0.0 (Just Another Classifier 0.1.11)

- First Unity release of the Game Brain runtime, ported from the reference runtime and checked against all five
  reference fixtures (brain, personalities, rosters, starter games, match runner).
- Plain C# core: brain with personalities and receipts, rosters and the General, starter interpreter, match runner,
  self-play, training logs, replays, tournament adapter and a JSON reader and writer.
- Unity layer: `JacBrainAgent` component, asset and save helpers, headless player modes (`-jacParity`,
  `-jacSelfPlay`, `-jacAdapter`).
- Starter Arena sample scene and EditMode tests.
