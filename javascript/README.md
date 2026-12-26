# Just Another Classifier · JavaScript Game Brain 2.0.0

Use an exported Games model in a browser or Node.js. The runtime is a set of ES modules with no third-party dependencies. It runs on your CPU. Scoring and gameplay work without the Windows app, an external model service, a token or a GPU for inference. Your game still handles graphics, user input, game rules and permitted actions.

## Start a race

Use Node.js 18 or later and a current browser. Extract the folder, open a terminal in it and run

```sh
node serve.mjs
```

Open the loopback address printed in the terminal. Everything the page reads comes from that folder. No installation or build step is needed. Stop the server with Ctrl+C. Opening examples/race.html directly from disk can block module imports. The local server serves only the demo files and Racing inputs.

In Last Lap, choose a move each simulation second or use Auto drive. Pick a personality, difficulty and seed to start again. Click a decision to inspect it, then select Latest to return. Disabled moves are unavailable. After the finish, save the playback record or the training log. The replay records human actions. Just Another Classifier can display those records, but it cannot recreate a human driver's choices from a seed alone.

## Use the existing model file

Choose the Games model JSON download or a model JSON in a reviewed export package. Keep the same bytes. No retraining, text conversion or separate JavaScript model is required. A trained-model download still uses the product's normal license and approval rules. The included starters use public sample data.

The module accepts a bare `jac-game-brain/1` model, or a `jac-game-brain/2` envelope containing that model. Both Win chance and Advantage are supported, including prior and offset adjustments. Use JSON data, never executable script text. The model is visible to anyone you deliver it to. Keep proprietary weights on a server you control if they must stay private.

```js
import { createBrain, decide, Memory } from './index.mjs';

const file = await fetch('./starters/models/racing.json');
if (!file.ok) throw new Error('Missing model JSON');
const model = await file.json();
const memory = new Memory();
const driver = createBrain(model, {
  profile: 'rival', difficulty: 'hard', seed: 7, memory, trace: true
});
const input = { gap: 0.1, leading: 1, speed: 0.8, time: 0.4, tyre: 0.65, wet: 1 };
const legal = ['cruise', 'push', 'defend'];
console.log(driver.score(input, legal));
const turn = decide(driver, input, 0, legal);
console.log(turn.action, turn.selection, turn.receipt);
```

In Node.js, read the same file with `JSON.parse(readFileSync(path, 'utf8'))` using `readFileSync` from `node:fs`. For an immediate command-line check, run

```sh
node examples/use-model.mjs
node examples/use-model.mjs ./game-brain-model.json
node examples/use-model.mjs ./game-brain-model.json ./observations.json strategist
```

With a model and no observations, the command makes one neutral observation with all options legal. For meaningful results, pass a JSON array of objects with `t` in game seconds, `features`, optional `allowed` and optional `can_switch`. Use the feature names and action IDs from your model. Missing features count as zero, except an omitted bias defaults to one. An explicit zero is preserved.

## Decisions, safety and memory

- Call `decide(brain, features, seconds, allowed, canSwitch)` every AI tick. Use the returned action. The retained plan in current may be unavailable. Give a fallback only when your host defines a safe action. An empty legal list produces a no_option receipt and returns the configured fallback or null. The lower-level Brain.open and Brain.think preserve the existing plain-brain contract. Plain open rejects an empty list. Plain think can return null when no replacement is legal. The wrapper handles both.
- A personality may be a saved profile or aggressor, strategist, survivor, gambler, rival or general. Difficulty is easy, normal or hard. Model pace scales default timing. Profile timing overrides are absolute seconds. Illegal plans are replaced before ordinary timing or switch restrictions. To enable a voluntary switch, keep the opportunity open for a read interval plus a tick.
- The raw scores estimate the outcome of each move. Adjusted utility includes preferences and directives. Read the reason as well as the rank. The ordinary seeded opening can pick below the top. Wildcard, variety and counter describe different ways of choosing. A forced change is not a voluntary switch. The supplied selection_of helper reads current labels from the receipt.
- Your game owns each player's memory. Provide game-defined observations such as `memory.remember({ rushed: 0.9 })` after a match. No personal information is collected by the runtime. Use `memory.to_dict()` and `new Memory(savedMemory)` to save and reload. A counter also needs a matching rule and legal option. No rule is learned silently.
- For a single brain, save `JSON.stringify(driver.state())` and call `restore(JSON.parse(text))` on a new brain configured with the same model, personality and memory. Store that memory separately. The rolling story holds up to 64 receipts. Use trace or a recorded match to retain a complete history.

## Multiple bots and rosters

Run `node examples/team.mjs` to see a General, two agents sharing a model, a shared gold budget and a checked save/restore. Call `await loadRoster(roster, {models, profiles, memories, counters})` with parsed JSON objects. It never opens arbitrary paths. Supply dictionaries keyed by exported file stem, for example `{'defender-v1': model}` for defender-v1.json. A pinned slot requires the exact stem. An unpinned reference must resolve to one version. A preset name is distinct from a saved personality with the same ID.

Use the team's `step(seconds, observations, requests)`, `state()` and `restore(saved)`. The loader binds saves to the resolved roster inputs and versions. Browser roster binding needs Web Crypto, available on localhost or HTTPS. The lower-level Team constructor accepts dictionaries indexed by slot ID for a game that manages its own binding. Use separate state per team. Avoid mixing saved state across incompatible versions.

## Starters, replays, logs and tournaments

The seven IDs are racing, strategy, rpg, sports, survival, trading and cards. The starter JSON describes rules. The namesake file under starters/models supplies its model. Use the matching spec and model together.

```sh
node examples/pair.mjs racing 7 > racing.jsonl
node examples/pair.mjs sports 11 > sports.jsonl
node examples/pair.mjs cards 23 > cards.jsonl
```

These examples emit one match per line on standard output. Summaries go to standard error. The same world seed is run with rotated starting seats. To keep related matches together during evaluation, retain the pair tag. Use a fresh file or distinct seeds to avoid repeating match IDs. Bring the log to Games for validation and training.

`play(spec, seed, seats, true, 1)` plays a full game and records its inputs, decisions, scores and event history. Each side is an array of agents. See [the headless example](examples/pair.mjs). The last argument here logs every action. Zero disables training rows. Use `trainingLine(record)` for one JSONL line and `readDecisions(record, {seat: '0:0'})` for a filtered timeline. `runPair` swaps two teams. The complete runtime download includes a worked Sports loop in `javascript/tests/tick-loop.mjs`. Use Match.observeAgent with the choices made so far when teammates affect inputs.

The Racing adapter implements jac-game-adapter/1 over standard input and output. For Windows, inspect examples/racing-adapter.cmd and its sibling .mjs before approving that exact launcher through your local runner settings. The CLI runner option is `--runner racing-js=PATH`. MCP uses `--games-runner racing-js=PATH`. Keep Node on the approved host's PATH. Do not launch a path from an imported project. The server and adapter have distinct roles.

## Numbers across engines

The JavaScript runtime uses `src/exp.mjs` to keep the last few digits of scores consistent between Node.js and browsers. All runtimes made the same choices on the reference fixtures. Other math libraries may round a score differently near a decision threshold. When comparing replays, keep the model, personality, memory, difficulty, seed, input values, legal moves, timing and call order the same.

`src/exp.mjs` is derived from fdlibm (Sun Microsystems); its permission notice is kept at the top of that file. Keep the notice if you copy or change the file.

## Verify, upgrade or remove

Run `node tests/run.mjs` in the complete source kit. To select shared fixtures, pass their directory as the next argument or set JAC_FIXTURES_DIR. The runner stops on a missing suite or failed comparison. `node --expose-gc scripts/benchmark.mjs --smoke` checks the measurement harness. A smoke run does not establish performance limits.

If a model fails to load, check its format, finite values and feature count. For missing actions, compare model option IDs with the game's legal set. For a refused team restore, restore the original roster and model versions or start fresh. Keep the old package and saves until a test round-trip succeeds. Upgrade by copying the new folder alongside the old one and switching imports after testing. To remove the runtime, stop the local server, remove approved runner references and imports, then remove that copy of the folder. Keep your own logs and save data.

The runtime, starter samples and reference fixtures carry the [included MIT notice](LICENSE). The example does not grant rights to any third-party game assets or trained models.
