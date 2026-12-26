# Formats

## Model (`jac-game-brain/1`)

A model is plain JSON. It is exported as a Godot script (`const MODEL := {...}`) or a Luau module (`return {...}`).

```json
{
  "format": "jac-game-brain/1",
  "kind": "win",
  "features": ["bias", "army_share", "en_air"],
  "options": {"rush": [0.2, 1.4, 2.1], "armor": [-0.1, 1.2, -1.8]},
  "prior": {"rush": 0.61, "armor": 0.48},
  "offset": {"rush": 0.55, "armor": 0.50},
  "labels": {"rush": "Infantry rush", "armor": "Armored push"},
  "pace": 130.0
}
```

- **features:** the names, in order. A feature missing from the values you pass counts as 0, except `bias`, which counts as 1 when missing; a value you do pass is used as given, `bias` included.
- **options:** one weight per feature for each option. Option ids use letters, digits and `_`.
- **kind:**
  - `win`: an option's score is `sigmoid(weights · features)`, the chance of winning from here when playing it.
  - `advantage`: the model also has `value` weights. The score is `clamp(sigmoid(value · features) + weights · features, 0.01, 0.99)`.
- **prior and offset (optional):** a score becomes `clamp(score - offset + prior, 0.01, 0.99)`. The prior is the option's measured strength over whole matches.
- **pace (optional):** the typical match length in seconds. The preset styles (`easy`, `normal`, `hard`) multiply their `rethink_every` and `commit` by `pace / 1200`, kept between 0.02 and 4. A style table you pass instead is used as given: keys it leaves out take the unscaled `normal` values (`rethink_every` 40, `commit` 150, `margin` 0.05, `opening` best, `fair_floor` 0.3, `wildcard` 0.3, `reach` 0.3, `temperature` 0.06, `memory` false).
- **counters (optional):** memory rules. With the model above, `[{"trait": "turtled", "above": 0.5, "options": ["rush"], "note": "played defensively early in recent matches"}]` opens with a rush against a player whose `turtled` trait (0 to 1, kept by your game in the memory) is above 0.5. Name options that are in the model. A counter replaces the opening the style would otherwise choose only when it scores no more than 0.08 below that opening, and not every time, so the brain stays hard to predict.

## Match log (JSONL)

Each line holds one match:

```json
{"match": "m17", "winner": "red", "length": 912, "tags": {"map": "islands"}, "sides": [{"team": "red", "tags": {"start": "north"}, "rows": [{"t": 0, "option": "rush", "x": {"army_share": 0.5, "en_air": 0.2}}]}, {"team": "blue", "tags": {"start": "south"}, "rows": [{"t": 0, "option": "armor", "x": {"army_share": 0.5, "en_air": 0.1}}]}]}
```

Each match is one physical line, as above.

- **winner:** one of the teams, or `null` for a draw. List every team in `sides`, even one with no rows.
- **length:** the match length in seconds. It must be at least the time of the last row.
- **rows:** in time order. `t` is in seconds, `option` is the option played from then on, and `x` holds the features by name.
- **learn: false:** a side that is not learned from.
- **fixed:** a side that played one option all match long (a ladder match, used to measure each option's strength).
- **tags (optional):** on sides and matches, for the balance report.
- **labels (optional):** readable option names.
- **actor (team games):** in a team record (several agents per side), each row's `actor` is the agent's place in its team, a whole number from 0. Leave it out for one agent per side. Each teammate's first row is its opening.
- **fixed_team:** a side whose agents all played fixed options, listed here; it is not learned from.

## Random numbers

Every runtime uses the same generator, so decisions match across engines:

- **Generator:** Park-Miller, `s = s * 48271 mod (2^31 - 1)`.
- **Seed mixing:** take `x = |seed| mod 2^32` (0 becomes `0x9E3779B9`), then repeat four times: `x ^= (x << 13) & 0xFFFFFFFF; x ^= x >> 17; x ^= (x << 5) & 0xFFFFFFFF`. The starting state is `x mod (2^31 - 2) + 1`. Sequential match ids still give varied openings.
- **Test vectors:** seed 1 starts at 307599696, and its first three draws are 442990258, 1088070739 and 1255087590. Seed 42 starts at 1500562371 and draws 1170280878, 1070927603 and 519973829. A uniform number is `draw / (2^31 - 1)`.

## Version 2.0 formats

Every runtime reads and writes these the same way. The app's Games projects and the runtimes exchange them as plain JSON.

| Format | What it is |
| --- | --- |
| `jac-game-brain/2` | A model envelope: `{"format": "jac-game-brain/2", "model": {...jac-game-brain/1...}, "provenance": {...}}`. Option tags for personalities are in `provenance.tags`. Every runtime also reads a plain `/1` model. |
| `jac-game-profile/1` | A personality: `traits` (aggression, risk, patience, adaptability, switching, variety, memory, counter_strength; 0 to 1, 0.5 neutral), `prefer` and `avoid` per option (0 to 1), `timing` overrides in seconds and `memory_mode` (auto, on or off). A preset is named by id: aggressor, strategist, survivor, gambler, rival, general. |
| `jac-game-roster/1` | Many bots: slots (a model, a personality, a difficulty and a seed each), groups with a commander (the General) and directives, shared resources. |
| `jac-game-team-state/1` | A saved team mid-match, bound to its roster and versions, to resume in a fresh process. |
| `jac-game-starter/1` | A portable game: state, options with effects and requirements, observations, rounds, events and initiative. The seven starters in `starters/` use it. |
| `jac-game-replay/1` | One match: every tick's inputs and choices, receipts and the result. Replays the app records also carry the recipe (game digest, seed, every agent) and each decision's `selection` (`top`, `weighted_draw`, `wildcard`, `variety`, `counter` or the receipt's reason), so the app can play them again. A replay a runtime writes can be read and imported into the app; to replay or resimulate that match in the app, record it there with the same game, seed and seats. |
| `jac-game-adapter/1` | A line protocol so a tournament can play your own game: the app sends `hello`, `start` and `act`; your game sends `game` (with optional `exclusive` options and `team_features` for team games), `observe` and `end` (with a `log` whose `fizzled` entries carry their tick's `t`). See `docs/adapter_example_coin_duel.py`. |

The fixtures in `tests/fixtures/` are the reference: every runtime replays all five with 0 failures.

## Receipts and timing

**Receipts.** `open` returns a receipt, and `think` returns one when the plan changes. A call that keeps the plan returns nothing. A plain brain's receipt holds the time `t`, the `kind` (open, counter, switch or forced), the chosen `option`, that option's own `score` and a sentence in `text`. It does not hold the other options' scores, so by itself it cannot show whether another option scored higher. A brain with a personality adds the reason code `why` and the scores it weighed: `raw` from the model and `utility` after the personality adjusts them. The sentence in `text` quotes the model's raw estimates, and a personality can lean a choice the other way, so for a brain with a personality read `utility` to see what decided.

**When nothing is allowed.** With a personality, a call with no allowed option returns a receipt of kind `no_option`: no option is chosen and there is no score. It names the game's safe action (`fallback`) or says to wait, and the plan in play is kept only for when options return. In Luau a field with no value is absent. A plain brain asked to open with nothing allowed raises an error (the Godot add-on logs the error and returns an empty dictionary). A plain brain whose plan is no longer allowed, with nothing to change to, returns no receipt and keeps its plan. Always check that an option is available before your game acts on it.

**How an option is picked.** An opening is a draw with the brain's own seed, and the reason `why` names the method. A brain set for variety picks among the options whose raw score holds its own (`variety`): evenly in a plain brain, weighted by adjusted score with a personality. Otherwise, with a small chance, a wildcard picks evenly among the options within reach of the best (`wildcard`). Otherwise the ordinary draw favors higher scores, most strongly on hard (`best_utility`). A memory counter can then replace the opening when the player's recorded habits call for one (`counter`). Later changes do not draw: a switch takes the best option when it beats the plan by the difficulty's margin (`better_utility`), and a forced change takes the best allowed option. The same seed gives the same picks only with the same inputs, settings and sequence of calls.

**Labels in the app.** Beside each decision the app shows a `selection` label, worked out from the receipt's reason and rank. `top` means the option had the highest adjusted score, ties included; for an opening with `best_utility`, the draw landed on a highest-scoring option. `weighted_draw` means an opening with `best_utility` took another option. `wildcard`, `variety` and `counter` are shown by name whatever the option's rank. Any other reason is shown as itself when the option did not rank first. A plain receipt has no score maps, so no label can be worked out from it.

**Timing.** The look interval (`rethink_every`), the commitment time and `can_switch` govern voluntary changes only. A plan that is no longer allowed is replaced at once by the best allowed option, even during a commitment or while `can_switch` is false. A `rethink_every` of zero turns ordinary reconsideration off. The brain looks on the first `think` call at or after the time a look is due, so call `think` on every AI tick. When only the commitment holds back a better plan, the next look comes at the earlier of the regular look and the end of the commitment. A look that finds `can_switch` false still counts, and the next one comes a full interval later. So to give a bot the chance to switch, leave `can_switch` true for at least one look interval plus one of your AI ticks: then a due look is sure to fall inside that opening. A shorter opening can fall between two looks and be missed, however long the pause before it.
