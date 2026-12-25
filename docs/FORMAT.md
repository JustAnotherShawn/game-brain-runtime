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
| `jac-game-replay/1` | One match: every tick's inputs and choices, receipts and the result. Replays the app records also carry the recipe (game digest, seed, every agent) and each decision's `selection` (`top` or `weighted_draw`), so the app can play them again. A replay a runtime writes can be read and imported into the app; to replay or resimulate that match in the app, record it there with the same game, seed and seats. |
| `jac-game-adapter/1` | A line protocol so a tournament can play your own game: the app sends `hello`, `start` and `act`; your game sends `game` (with optional `exclusive` options and `team_features` for team games), `observe` and `end` (with a `log` whose `fizzled` entries carry their tick's `t`). See `docs/adapter_example_coin_duel.py`. |

The fixtures in `tests/fixtures/` are the reference: every runtime replays all five with 0 failures.
