# Tutorial: a bot that explains its decisions, in JavaScript

You will build a tiny two-car race in plain JavaScript and give one car a Game Brain from Just Another Classifier.
The game checks the bot's plan every second. A receipt explains the opening choice and each change.
You can see why the bot pushed, cruised, defended, overtook or pitted, even when a rule forced the change.
Run the race in Node.js or a browser, change the bot's personality, save the race and teach a model from
the match logs. Then let Just Another Classifier run a tournament with your game.

Read [the tutorials overview](README.md) first if the words option, feature, model, receipt, personality or
difficulty are new to you. It takes about two minutes.

## What you will build

Everything lives in one folder, for example `C:\BrainTutorialJS`:

| File | What |
| --- | --- |
| `jac/` | The runtime: the `javascript` folder from the repository, renamed to `jac` |
| `two-car-race.mjs` | The game: plain JavaScript, no brain calls |
| `tutorial-bot.mjs` | The bot: a brain and a match log per race (Node.js and browser) |
| `race.mjs` | Plays races in a terminal and writes the match log |
| `save-restore.mjs` | Saves a race halfway and finishes it from the save |
| `index.html`, `page.mjs` | The race in a browser, one tick per second |
| `serve.mjs` | A small local web server for the page |
| `race-adapter.mjs`, `race-adapter.cmd` | The race as a tournament game for the arena |

Every file is printed in full below. Copy each one exactly.

## Before you start

- Node.js 18 or later, and a current browser. This tutorial was checked with Node.js 26.4 and Chrome 159.
- The `javascript` folder from the complete Games runtime download. Extract the ZIP first.
- You can run steps 1 to 9 offline with the sample model. The runtime needs no npm packages.

## 1. Make a folder and add the runtime

1. Make an empty folder, for example `C:\BrainTutorialJS`.
2. Copy the folder `javascript` from the extracted download into it and rename the copy `jac`, so that you have
   `C:\BrainTutorialJS\jac\index.mjs`.
3. Open a terminal (PowerShell on Windows) in `C:\BrainTutorialJS`. Every command below runs from there.

The runtime is a set of ES modules (`.mjs` files). Your code imports `./jac/index.mjs`, in Node.js and in the
browser alike.

## 2. The sample model

The runtime already holds the seven starters' sample models, so there is nothing to copy. The race uses
`jac/starters/models/racing.json`, trained on 2,000 racing matches. It is a `jac-game-brain/2` envelope (the model
plus how it was made). The runtime reads the envelope directly, so you pass the parsed JSON as it is.

## 3. Write the race

Create `two-car-race.mjs`. It is ordinary game code: two cars, their speed and tire wear, rain from tick 12 to tick
19, and a rival that follows simple rules.

```js two-car-race.mjs
// The tutorial race: ordinary game code. Nothing here calls the brain.
export const LENGTH = 36;
export const OPTIONS = ['cruise', 'defend', 'overtake', 'pit', 'push'];
export const LABELS = { push: 'Push', cruise: 'Cruise', defend: 'Defend', overtake: 'Overtake', pit: 'Pit stop' };

// Your own reading of each option, from -1 to 1. Personalities lean on these.
export const TAGS = {
  push: { aggression: 0.8, risk: 0.9 },
  cruise: { aggression: -0.3, risk: -0.7 },
  defend: { aggression: -0.4, risk: -0.3 },
  overtake: { aggression: 1.0, risk: 0.6 },
  pit: { aggression: -0.8, risk: -0.5 },
};

const clamp01 = v => Math.min(1, Math.max(0, v));
const newCar = progress => ({ progress, speed: 0.5, tyre: 1.0, option: 'cruise' });

export class TwoCarRace {
  constructor(seed) {
    this.seed = seed;
    this.t = 0;
    this.bot = newCar(0.0);
    this.rival = newCar(0.02); // the rival starts a little ahead
  }

  wet() {
    return this.t >= 12 && this.t < 20 ? 1 : 0;
  }

  // What one car can see, by the names the model uses.
  features(me, other) {
    return {
      gap: me.progress - other.progress,
      speed: me.speed,
      tyre: me.tyre,
      wet: this.wet(),
      time: this.t / LENGTH,
      leading: me.progress >= other.progress ? 1 : 0,
    };
  }

  // The options that make sense right now.
  allowed(me, other) {
    const out = ['cruise', 'push'];
    out.push(me.progress >= other.progress ? 'defend' : 'overtake');
    if (me.tyre < 0.6) out.push('pit');
    return out;
  }

  // The other car follows simple rules.
  rivalChoice() {
    const me = this.rival, other = this.bot;
    if (me.tyre < 0.3 + 0.05 * (this.seed % 4)) return 'pit';
    if (this.wet() > 0) return 'cruise';
    if (me.progress < other.progress) return 'push';
    return 'cruise';
  }

  // Carries out both cars' options and moves the race on one tick.
  step(botOption, rivalOption) {
    this.bot.option = botOption;
    this.rival.option = rivalOption;
    drive(this.bot, botOption, this.wet());
    drive(this.rival, rivalOption, this.wet());
    this.t += 1;
  }

  get over() {
    return this.bot.progress >= 1 || this.rival.progress >= 1 || this.t >= LENGTH;
  }

  // "bot", "rival", or null for a draw.
  winner() {
    if (this.bot.progress === this.rival.progress) return null;
    return this.bot.progress > this.rival.progress ? 'bot' : 'rival';
  }
}

function drive(car, option, wet) {
  if (option === 'push') {
    car.speed += 0.12;
    car.tyre -= 0.05;
    if (wet > 0) car.speed -= 0.2;
  } else if (option === 'cruise') {
    car.speed += (0.6 - car.speed) * 0.5;
    car.tyre -= 0.01;
  } else if (option === 'defend') {
    car.speed -= 0.03;
    car.tyre -= 0.02;
  } else if (option === 'overtake') {
    car.speed += 0.08;
    car.tyre -= 0.04;
  } else if (option === 'pit') {
    car.tyre = 1.0;
    car.speed = 0.3;
    car.progress -= 0.06;
  }
  car.speed = clamp01(car.speed);
  car.tyre = clamp01(car.tyre);
  car.progress += car.speed * 0.068 * (0.55 + 0.45 * car.tyre) * (1 - 0.25 * wet);
  car.speed = clamp01(car.speed - 0.02);
}
```

The parts that matter for the brain:

- **`features(me, other)`** is what one car can see, by the names the model uses. `tyre` is the condition of the
  tires; the name comes from the racing starter.
- **`allowed(me, other)`** allows Defend when level or ahead and Overtake when behind.
  Pit becomes available when tire condition drops below 0.6.
- **`TAGS`** is your own reading of each option, from -1 to 1. Personalities lean on these, so an aggressive bot
  favors `push` and `overtake` and a careful one favors `cruise`. They are kept in code, so they work with any model,
  including one that carries no tags of its own.
- **`step(botOption, rivalOption)`** carries out both cars' options and moves the race on one tick. Your own game
  would have its own versions of all of these.

## 4. Add the brain and show its receipts

Create `tutorial-bot.mjs`. It makes one brain per race and asks it for the bot's option every tick.

```js tutorial-bot.mjs
// The bot: one brain per race, and the race's match log line. Works in Node.js and in a browser.
import { createBrain } from './jac/index.mjs';
import { TwoCarRace, TAGS, LABELS } from './two-car-race.mjs';

export const PRESETS = ['aggressor', 'strategist', 'survivor', 'gambler', 'rival', 'general'];

export class TutorialBot {
  constructor({ model, personality = 'aggressor', difficulty = 'normal', seed = 1 }) {
    this.settings = { personality, difficulty, seed };
    this.race = new TwoCarRace(seed);
    this.brain = createBrain(model, {
      profile: personality, difficulty, seed, tags: TAGS, fallback: 'cruise',
    });
    this.rows = { bot: [], rival: [] };
    this.lines = [];
  }

  // One tick: ask the brain, play its choice, keep log rows every two seconds.
  tick() {
    const race = this.race;
    const receipt = this.brain.think(race.features(race.bot, race.rival), race.t, race.allowed(race.bot, race.rival));
    if (receipt) this.lines.push(`RECEIPT t=${race.t} ${receipt.text}`);
    const botOption = this.brain.current;
    const rivalOption = race.rivalChoice();
    if (race.t % 2 === 0) {
      this.rows.bot.push({ t: race.t, option: botOption, x: race.features(race.bot, race.rival) });
      this.rows.rival.push({ t: race.t, option: rivalOption, x: race.features(race.rival, race.bot) });
    }
    race.step(botOption, rivalOption);
    if (race.over) {
      const w = race.winner();
      this.lines.push(`RESULT seed=${this.settings.seed} winner=${w ?? 'draw'} length=${race.t} ` +
        `bot=${race.bot.progress.toFixed(3)} rival=${race.rival.progress.toFixed(3)}`);
    }
    return receipt;
  }

  // The finished race as one match log line (JSON) for the Games screen.
  logLine() {
    const { personality, difficulty, seed } = this.settings;
    return JSON.stringify({
      match: `tutorial-race-s${seed}`, winner: this.race.winner(), length: this.race.t, labels: LABELS,
      sides: [
        { team: 'bot', tags: { personality, difficulty }, rows: this.rows.bot },
        { team: 'rival', rows: this.rows.rival },
      ],
    }) + '\n';
  }
}
```

- `createBrain(model, {...})` takes the parsed model file (a bare model or an envelope), a personality (`profile`,
  one of the six preset names), a difficulty (`easy`, `normal` or `hard`), a `seed` that makes the race repeatable,
  your `tags`, and a `fallback`: your safe option for a moment when nothing is allowed.
- `brain.think(features, time, allowed)` returns a receipt only when the bot opens or changes plan, and `null`
  otherwise. You can call it every frame; it looks again only when its clock allows.
- `brain.current` is always the plan in play, and `brain.last_check.why` says why the brain kept it (for example
  `current_is_best`, `margin_not_met` or `commitment_lock`).
- `receipt.text` is the sentence to show players or keep in a log.

Now create `race.mjs`, which plays races in the terminal:

```js race.mjs
// node race.mjs [--races 1] [--personality aggressor] [--difficulty normal] [--seed 1] [--vary] [--model FILE] [--log FILE]
import { readFileSync, writeFileSync } from 'node:fs';
import { parseArgs } from 'node:util';
import { TutorialBot, PRESETS } from './tutorial-bot.mjs';

const { values: a } = parseArgs({ options: {
  races: { type: 'string', default: '1' },
  personality: { type: 'string', default: 'aggressor' },
  difficulty: { type: 'string', default: 'normal' },
  seed: { type: 'string', default: '1' },
  vary: { type: 'boolean', default: false },
  model: { type: 'string', default: 'jac/starters/models/racing.json' },
  log: { type: 'string' },
} });
const model = JSON.parse(readFileSync(a.model, 'utf8'));
let log = '';
for (let i = 0; i < Number(a.races); i++) {
  const seed = Number(a.seed) + i;
  const personality = a.vary ? PRESETS[(seed - 1) % 6] : a.personality;
  const bot = new TutorialBot({ model, personality, difficulty: a.difficulty, seed });
  while (!bot.race.over) bot.tick();
  console.log(bot.lines.join('\n'));
  log += bot.logLine();
}
if (a.log) writeFileSync(a.log, log);
```

## 5. Run it

```sh
node race.mjs
```

It prints exactly:

```text
RECEIPT t=0 opens with Push (rates its chances at 38%)
RECEIPT t=18 changes to Overtake (rates it 35% against 30% for Push)
RECEIPT t=21 changes to Push (rates it 42% against 30% for Overtake)
RESULT seed=1 winner=rival length=27 bot=1.017 rival=1.022
```

The Aggressor opens with Push. Rain starts at t=12. At t=18, while it is still raining, the bot
switches to Overtake. It rates Overtake at 35% and Push at 30%. It returns to Push at t=21
and loses by a whisker.

## 6. Switch personality and difficulty

The model does not change; only how the bot uses it.

```sh
node race.mjs --personality survivor
```

It plays safe and cruises the whole race:

```text
RECEIPT t=0 opens with Cruise (rates its chances at 43%)
RESULT seed=1 winner=rival length=29 bot=0.989 rival=1.009
```

```sh
node race.mjs --personality rival --difficulty hard
```

The bot switches to Defend at t=12, Cruise at t=19 and Push at t=22. It wins.

```text
RECEIPT t=0 opens with Overtake (rates its chances at 56%)
RECEIPT t=4 changes to Push: Overtake is not available now (rates Push at 55%)
RECEIPT t=12 changes to Defend (rates it 59% against 49% for Push)
RECEIPT t=19 changes to Cruise (rates it 58% against 56% for Defend)
RECEIPT t=22 changes to Push (rates it 58% against 47% for Cruise)
RESULT seed=1 winner=bot length=26 bot=1.032 rival=0.943
```

At t=4 the bot has passed the rival. It can no longer overtake, so it must choose another move.
Try `node race.mjs --personality rival --difficulty easy`. Easy keeps the opening plan while
it remains legal. In this race, even Easy must switch from Overtake to Push at t=4.
The six personalities are aggressor, strategist, survivor, gambler, rival and general.

## 7. Play it in a browser

Browsers do not load modules from files opened straight from disk, so the page needs a small local web server.
Create `serve.mjs`. It only answers your own computer (127.0.0.1), and only serves `.html`, `.mjs` and `.json`
files from this folder.

```js serve.mjs
// Serves this folder to your own browser at http://127.0.0.1:8080/ (loopback only). Stop it with Ctrl+C.
import { createServer } from 'node:http';
import { readFile } from 'node:fs/promises';
import { extname, join, normalize } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = fileURLToPath(new URL('.', import.meta.url));
const types = { '.html': 'text/html', '.mjs': 'text/javascript', '.json': 'application/json' };
createServer(async (req, res) => {
  let path = decodeURIComponent(new URL(req.url, 'http://127.0.0.1').pathname);
  if (path === '/') path = '/index.html';
  const type = types[extname(path)];
  try {
    if (!type) throw new Error('not served');
    const body = await readFile(join(root, normalize(path))); // normalize keeps a path inside this folder
    res.writeHead(200, { 'Content-Type': type + '; charset=utf-8' }).end(body);
  } catch {
    res.writeHead(404).end();
  }
}).listen(8080, '127.0.0.1', () => console.log('Open http://127.0.0.1:8080/'));
```

Create `index.html`:

```html index.html
<!doctype html>
<html lang="en">
<meta charset="utf-8">
<title>Tutorial race</title>
<link rel="icon" href="data:,">
<body style="font: 15px system-ui; margin: 24px; max-width: 760px">
<h1>Tutorial race</h1>
<p>
  <label>Personality <select id="personality"></select></label>
  <label>Difficulty <select id="difficulty"><option>easy</option><option selected>normal</option><option>hard</option></select></label>
  <label>Seed <input id="seed" type="number" value="1" style="width: 5em"></label>
  <button id="start">Start</button> <button id="save">Save</button> <button id="load">Load</button>
</p>
<p id="status">Loading the model...</p>
<p><progress aria-label="Bot" id="bot" max="1"></progress> Bot <progress aria-label="Rival" id="rival" max="1"></progress> Rival</p>
<pre id="receipts"></pre>
<script type="module" src="page.mjs"></script>
</body>
</html>
```

And `page.mjs`, which plays one tick per second and shows the bot's plan, its last check and every receipt:

```js page.mjs
// The browser page: one tick per second, the receipts on screen, and a save in this browser's storage.
import { TutorialBot, PRESETS } from './tutorial-bot.mjs';

const $ = id => document.getElementById(id);
// ?model=game-brain-model.json on the address picks another model file in this folder.
const modelFile = new URLSearchParams(location.search).get('model') ?? 'jac/starters/models/racing.json';
const response = await fetch(modelFile);
if (!response.ok) throw new Error('Missing model file');
const model = await response.json();
const saveKey = `tutorial-race:${modelFile}`;
let bot = null, timer = null;

for (const p of PRESETS) $('personality').add(new Option(p));

function settings() {
  return { model, personality: $('personality').value, difficulty: $('difficulty').value, seed: Number($('seed').value) };
}

function show(lastCheck = bot.brain.last_check?.why) {
  const { race, brain } = bot;
  $('bot').value = race.bot.progress;
  $('rival').value = race.rival.progress;
  $('status').textContent = `t=${race.t}  plan: ${brain.current ?? 'none'}  last check: ${lastCheck ?? '-'}`;
  $('receipts').textContent = bot.lines.join('\n');
}

function run() {
  clearInterval(timer);
  if (bot.race.over) return;
  timer = setInterval(() => {
    bot.tick();
    show();
    if (bot.race.over) clearInterval(timer);
  }, 1000);
}

$('start').onclick = () => { bot = new TutorialBot(settings()); show(); run(); };
$('save').onclick = () => {
  if (!bot) return;
  localStorage.setItem(saveKey, JSON.stringify({
    settings: bot.settings, race: bot.race, brain: bot.brain.state(),
    lines: bot.lines, rows: bot.rows, lastCheck: bot.brain.last_check?.why,
  }));
};
$('load').onclick = () => {
  const saved = JSON.parse(localStorage.getItem(saveKey) ?? 'null');
  if (!saved) {
    $('status').textContent = 'No saved race for this model file yet.';
    return;
  }
  $('personality').value = saved.settings.personality;
  $('difficulty').value = saved.settings.difficulty;
  $('seed').value = saved.settings.seed;
  bot = new TutorialBot({ model, ...saved.settings });
  Object.assign(bot.race, saved.race);
  bot.brain.restore(saved.brain);
  bot.lines = saved.lines;
  bot.rows = saved.rows;
  show(saved.lastCheck);
  run();
};
$('status').textContent = `Model: ${modelFile}. Pick a personality and difficulty, then Start.`;
```

Start the server:

```sh
node serve.mjs
```

It prints `Open http://127.0.0.1:8080/`. Open that address, choose **rival** and **hard**, and select **Start**.
After 26 seconds the page shows the same six lines as step 6. Everything the page loads comes from your folder: the
runtime, the race and the model. No other site is contacted. Stop the server with Ctrl+C in the terminal.

## 8. Save and restore a race

A save is your game's own state plus the brain's state, both as JSON text. Restore it into a new brain made with the
same model, personality, difficulty and seed. Create `save-restore.mjs`:

```js save-restore.mjs
// Saves a race at t=10, loads it into a new bot and finishes it. The result matches a race that never stopped.
import { readFileSync, writeFileSync } from 'node:fs';
import { TutorialBot } from './tutorial-bot.mjs';

const model = JSON.parse(readFileSync('jac/starters/models/racing.json', 'utf8'));
const settings = { model, personality: 'rival', difficulty: 'hard', seed: 1 };

const first = new TutorialBot(settings);
while (first.race.t < 10) first.tick();
// A save is your game's own state plus the brain's state, as JSON text.
writeFileSync('save.json', JSON.stringify({ race: first.race, brain: first.brain.state(), lines: first.lines, rows: first.rows }));

const saved = JSON.parse(readFileSync('save.json', 'utf8'));
const second = new TutorialBot(settings); // same model, personality, difficulty and seed
Object.assign(second.race, saved.race);
second.brain.restore(saved.brain);
second.lines = saved.lines;
second.rows = saved.rows;
while (!second.race.over) second.tick();

const whole = new TutorialBot(settings);
while (!whole.race.over) whole.tick();
if (JSON.stringify(second.rows) !== JSON.stringify(whole.rows)) throw new Error('Match log changed');
console.log(second.lines.join('\n'));
console.log(second.lines.join('\n') === whole.lines.join('\n') ? 'SAME as a race that never stopped' : 'DIFFERENT');
```

```sh
node save-restore.mjs
```

```text
RECEIPT t=0 opens with Overtake (rates its chances at 56%)
RECEIPT t=4 changes to Push: Overtake is not available now (rates Push at 55%)
RECEIPT t=12 changes to Defend (rates it 59% against 49% for Push)
RECEIPT t=19 changes to Cruise (rates it 58% against 56% for Defend)
RECEIPT t=22 changes to Push (rates it 58% against 47% for Cruise)
RESULT seed=1 winner=bot length=26 bot=1.032 rival=0.943
SAME as a race that never stopped
```

The brain's state holds its plan, its clocks, its random number generator and its last 64 receipts, so the restored
bot carries on exactly where the saved one stopped. The page's **Save** and **Load** buttons do the same with the
browser's own storage. Save during a race, reload the page and select **Load**. The settings, receipts
and match log return together. Loading a finished race keeps its final score. This example keeps one
save per model filename. If you replace the model, use a new filename or start a fresh race.

## 9. Write a match log for training

The bot already writes one. Every two seconds `tick()` keeps a row for each car (its option and features), and
`logLine()` turns the finished race into one JSON line: who won, how long it lasted, a `personality` tag on the bot's
side and the rows.

One race is not enough to train on. Play 300 races with a different personality each race (varied play makes better
training data):

```sh
node race.mjs --races 300 --vary --log practice.jsonl
```

It takes about a second, prints every receipt and a `RESULT` line per race, and writes `practice.jsonl`.

Optional: if Just Another Classifier is installed, check the file:

```powershell
jac games validate --games-dir . --logs practice.jsonl --json
```

It reports `"valid":true` with 300 matches and 8,316 rows. The `personality` tag lets the Balance report in the Games
screen compare how each personality did.

## 10. Use your own trained model

1. Open Just Another Classifier and go to **Games**. Under **1. Match logs**, add `practice.jsonl`.
2. Under **3. Train**, open the advanced settings and set **Fewest decisions per option** to 40 (with only 300
   practice races, `pit` has few rows), then select **Train model**. Read how it did.
3. Under **4. Use it in your game**, select **Model (.json)**. Downloading a trained model needs an active trial or
   subscription. Save the file in your folder as `game-brain-model.json`. In a Games project, the **Engines** tab can
   make a complete JavaScript package instead.
4. Use it as it is. Do not edit or convert it:

```sh
node race.mjs --model game-brain-model.json
```

In the browser, add `?model=game-brain-model.json` to the address: `http://127.0.0.1:8080/?model=game-brain-model.json`.

That is the only change. Your receipts now come from your model, so they differ from the ones above. A downloaded
model carries no option tags, which is why this tutorial keeps the tags in code. As long as your log used the same
option ids and feature names, no other code changes.

## 11. Keep a private model private

Anything you send to a browser can be read by the player, including the model file and its weights. That is fine
for a sample model or a model you are happy to share. If your trained model must stay private, keep it on a server
you control: run the brain in Node.js there and send the page only the decisions and receipts. The runtime itself
never sends anything anywhere; your game decides what leaves the server.

## 12. Let the arena play your race

The arena in Just Another Classifier plays many matches between bots and reports who wins. It can play your own game
through a small program that speaks the adapter protocol, `jac-game-adapter/1`. [Your own game in
tournaments](your-own-game-in-tournaments.md) explains the protocol; here is the race as such a program. Create
`race-adapter.mjs`:

```js race-adapter.mjs
// The tutorial race as a tournament game (jac-game-adapter/1). One JSON message per line: the app writes to
// standard input and this program answers on standard output. Anything else goes to standard error.
import { createInterface } from 'node:readline';
import { TwoCarRace, OPTIONS, LENGTH } from './two-car-race.mjs';

const FEATURES = ['gap', 'leading', 'speed', 'time', 'tyre', 'wet'];
const send = message => process.stdout.write(JSON.stringify(message) + '\n');
let race = null;
const events = [];

function observe() {
  send({ type: 'observe', t: race.t, acting: [0, 1], seats: {
    '0:0': { features: race.features(race.bot, race.rival), allowed: race.allowed(race.bot, race.rival).sort() },
    '1:0': { features: race.features(race.rival, race.bot), allowed: race.allowed(race.rival, race.bot).sort() },
  } });
}

// A choice the game cannot play is refused and noted, and the car keeps its last option (or cruises).
function choice(choices, seat, me, other) {
  const ok = race.allowed(me, other);
  const c = choices?.[seat];
  if (typeof c === 'string' && ok.includes(c)) return c;
  if (c == null) events.push({ t: race.t, missed_turn: seat });
  else events.push({ t: race.t, refused: seat, option: String(c) });
  return ok.includes(me.option) ? me.option : 'cruise';
}

function fail(why) {
  console.error(why);
  process.exitCode = 2;
}

for await (const line of createInterface({ input: process.stdin, crlfDelay: Infinity })) {
  if (!line.trim()) continue;
  let m;
  try { m = JSON.parse(line); } catch { fail('not JSON: ' + line.slice(0, 80)); break; }
  if (m.type === 'hello') {
    if (m.protocol !== 'jac-game-adapter/1') { fail('this game speaks jac-game-adapter/1'); break; }
    send({ type: 'game', id: 'tutorial-race', name: 'Tutorial race', sides: 2, agents_per_side: 1,
      options: OPTIONS, features: FEATURES, tick: 1, length: LENGTH });
  } else if (m.type === 'start' && Number.isSafeInteger(m.seed)) {
    race = new TwoCarRace(m.seed);
    observe();
  } else if (m.type === 'act' && race) {
    const botOption = choice(m.choices, '0:0', race.bot, race.rival);
    const rivalOption = choice(m.choices, '1:0', race.rival, race.bot);
    race.step(botOption, rivalOption);
    if (race.over) {
      const w = race.winner();
      send({ type: 'end', t: race.t, winner: w === 'bot' ? 0 : w === 'rival' ? 1 : null,
        scores: [race.bot.progress, race.rival.progress], log: events });
      break;
    }
    observe();
  } else {
    fail('unexpected message ' + line.slice(0, 80));
    break;
  }
}
```

Seat `0:0` drives the car that starts at 0.0 and seat `1:0` the car that starts at 0.02. The features and allowed
options come from the same `two-car-race.mjs` the brain used. Standard output carries protocol lines only; problems
go to standard error, and a protocol error exits with code 2.

Try it by hand:

```sh
node race-adapter.mjs
```

Type `{"type":"hello","protocol":"jac-game-adapter/1"}` and press Enter. It answers with one line starting
`{"type":"game","id":"tutorial-race","name":"Tutorial race",`. Press Ctrl+C to stop it.

The app starts a runner with no arguments. Create `race-adapter.cmd` (Windows):

```bat race-adapter.cmd
@echo off
node "%~dp0race-adapter.mjs"
```

Keep `node` on your PATH. Then make a folder for Games data and play one match. Create `match.json`:

```json match.json
{"game": {"runner": "tutorial-race"}, "seats": [{"fixed": "push"}, {"random": 1}], "seed": 3}
```

```powershell
mkdir games
jac games match play --args match.json --games-dir games --runner tutorial-race=C:\BrainTutorialJS\race-adapter.cmd --json
```

Seat 0 always pushes and seat 1 plays at random. `--runner NAME=PATH` approves the program for this command only.
The answer holds the result (`"winner": 1`, `"length": 27.0`) and a replay of every tick.

For a tournament between two personalities, a fixed plan and random play, create `arena.json`:

```json arena.json
{"project": "tutorial", "job": "tutorial-race-rr", "spec": {
  "games": [{"runner": "tutorial-race"}],
  "entrants": [
    {"id": "aggressor", "agent": {"profile": "aggressor", "model": {"starter": "racing"}}},
    {"id": "rival-hard", "agent": {"profile": "rival", "difficulty": "hard", "model": {"starter": "racing"}}},
    {"id": "always-cruise", "agent": {"fixed": "cruise"}},
    {"id": "random", "agent": {"random": 1}}],
  "format": "round_robin", "seeds": {"from": 1, "count": 4}, "rotate_seats": true, "workers": 2}}
```

and `job.json`:

```json job.json
{"project": "tutorial", "job": "tutorial-race-rr"}
```

```powershell
'{"project": "tutorial"}' | jac games project create --args - --games-dir games --grant write --json
jac games arena start --args arena.json --games-dir games --grant run --runner tutorial-race=C:\BrainTutorialJS\race-adapter.cmd --json
jac games arena status --args job.json --games-dir games --runner tutorial-race=C:\BrainTutorialJS\race-adapter.cmd --json
```

The plan has 48 matches and takes a few seconds; run the status command again until it says `"status":"done"`. The
hard Rival wins 23 of its 24 matches and random play wins 4, the same as the Godot version of this adapter.
`jac games arena report` with the same arguments gives the full report.

The runtime folder also has `jac/examples/racing-adapter.mjs`, an adapter that plays the racing starter itself.

## Where next

- Feed the brain from your own game: build the features from your game state, pass the allowed options, and carry
  out `brain.current`. Use one brain per decision a bot makes.
- Teams with a General, per-player memory for the Rival, the seven starter games, replays and training logs from
  headless matches are in `jac/README.md`. `node jac/serve.mjs` serves Last Lap, a playable race against a bot.
- `node jac/tests/run.mjs` checks the runtime against the shared fixtures that every engine passes.

## Troubleshooting

| What you see | Fix |
| --- | --- |
| `Cannot find module ... jac/index.mjs` | The runtime folder is missing or misnamed. You need `jac/index.mjs` next to your files. |
| `unusable model: ...` | The file is not a model. Use `jac/starters/models/racing.json` or the app's **Model (.json)**. |
| `unknown personality ...` | The personality name is misspelled. Use aggressor, strategist, survivor, gambler, rival or general. |
| `feature ... is not a finite number` | One of your features divided by zero. Guard the division. |
| The page says "Loading the model..." and stays there | Open it through `node serve.mjs`, not from the file. Check the address and the model file name. |
| `EADDRINUSE` from `serve.mjs` | Another program uses port 8080. Stop it, or change 8080 in `serve.mjs`. |
| Receipts differ from step 5 | Compare your `two-car-race.mjs` with the code above: the order of the features, the rain ticks (12 to 19) and the rival's start (0.02) all matter. |
| The arena says the adapter did not start | Use the full path to `race-adapter.cmd` after `--runner`, and check that `node` runs in a new terminal. |
