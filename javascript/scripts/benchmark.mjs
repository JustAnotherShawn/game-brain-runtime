/**
 * Racing benchmark for Just Another Classifier Game Brain (perf/PROTOCOL.md).
 *
 *   node scripts/benchmark.mjs --smoke
 *   node --expose-gc scripts/benchmark.mjs > run1.json
 *
 * The default is one full run. Use an idle machine. Start three fresh processes,
 * keep run1.json, run2.json and run3.json, and select the middle report sorted
 * by inference.look_us.median_us. Each process writes one JSON object to stdout.
 * --smoke reduces the workloads to check behavior only. --expose-gc permits
 * comparable retained-heap readings. No GC is requested during timed sections.
 */
import { readFileSync, existsSync } from 'node:fs';
import { cpus, release, totalmem, type } from 'node:os';
import { hrtime } from 'node:process';
import { createHash } from 'node:crypto';
import { Agent, Brain, Match, modelData, play, preset } from '../index.mjs';

const flags = process.argv.slice(2);
if (flags.includes('--help')) {
  console.log('node [--expose-gc] scripts/benchmark.mjs [--smoke]\n' +
    'Use --smoke for a quick check. For measurements, use --expose-gc and omit --smoke.\n' +
    'Save stdout from three separate full runs on an idle machine to three JSON files.\n' +
    'Select the middle run by inference.look_us.median_us.');
  process.exit(0);
}
if (flags.some(arg => arg !== '--smoke')) throw new Error('Unknown argument. Use --help.');
const smoke = flags.includes('--smoke');
const count = smoke
  ? { loads: 12, newBrains: 32, batches: 3, observations: 64, thinks: 128, warm: 16,
      groups: [10, 9, 9], ticks: 21, games: 3, overload: 100, repetitions: 3 }
  : { loads: 600, newBrains: 1000, batches: 7, observations: 20000, thinks: 100000, warm: 5000,
      groups: [334, 333, 333], ticks: 600, games: 30, overload: 10000, repetitions: 21 };

const file = name => new URL('../' + name, import.meta.url);
const read = name => readFileSync(file(name), 'utf8');
const sha256 = text => createHash('sha256').update(text).digest('hex');
const modelText = read('starters/models/racing.json');
const specText = read('starters/racing.json');
const spec = JSON.parse(specText);
const load = () => modelData(JSON.parse(modelText));
const { model, tags } = load();
const make = i => new Brain(model, 'hard', i);
const batch = () => Array.from({ length: 1000 }, (_, i) => make(i));

const clock = hrtime.bigint;
const ms = start => Number(clock() - start) / 1e6;
function stats(times, unit) {
  times.sort((a, b) => a - b);
  const n = times.length;
  return {
    ['median_' + unit]: times[Math.floor(n / 2)],
    ['p99_' + unit]: times[Math.ceil(0.99 * n) - 1],
    n
  };
}

// Consume the operation's result outside the timed region. Keep the last result
// so the call's return value is observable even as V8 optimizes the loop.
function measure(fn, n, warm, unit = 'us') {
  let last;
  const times = new Array(n);
  for (let i = 0; i < warm; i++) fn(i);
  for (let i = 0; i < n; i++) {
    const start = clock();
    last = fn(i);
    times[i] = Number(clock() - start) / (unit === 'us' ? 1e3 : 1e6);
  }
  return { timing: stats(times, unit), last };
}

function init() {
  const loads = measure(load, count.loads, 20).timing;
  const brains = measure(make, count.newBrains, 200).timing;
  const batches = measure(batch, count.batches, 1, 'ms').timing;
  return {
    model_load_us: loads.median_us, brain_new_us: brains.median_us,
    brains_1000_ms: batches.median_ms, samples: { loads, brains, batches }
  };
}

// Match the Unity benchmark's observation, allowed set and seat seeds.
const race = new Match(spec, 7);
for (let t = 0; t < 5; t++) {
  const choices = {};
  for (const side of race.acting()) {
    const legal = race.allowed(side);
    if (legal.length) choices[side + ':0'] = legal[0];
  }
  race.step(choices);
}
const side = race.acting()[0];
const obs = race.observe(side);
const allowed = race.allowed(side);

function inference() {
  function test(brain, wait = false) {
    brain.open(obs, 0, allowed);
    const early = brain.next_think * 0.5;
    for (let i = 0; i < count.warm; i++) brain.think(obs, wait ? early : brain.next_think, allowed);
    const times = new Array(count.thinks);
    let confirmed = 0;
    for (let i = 0; i < count.thinks; i++) {
      const due = brain.next_think, before = brain.current;
      const now = wait ? early : due;
      const start = clock();
      const receipt = brain.think(obs, now, allowed);
      times[i] = Number(clock() - start) / 1e3;
      const moved = due !== brain.next_think || before !== brain.current;
      if (wait ? !moved && receipt === null : moved) confirmed++;
    }
    return { timing: stats(times, 'us'), confirmed };
  }
  const look = test(make(7));
  const wait = test(make(8), true);
  const personality = test(new Brain(model, 'hard', 9, null, null, preset('strategist'), tags));
  return {
    look_us: look.timing, wait_us: wait.timing, look_personality_us: personality.timing,
    looks_confirmed: look.confirmed, waits_confirmed: wait.confirmed,
    personality_looks_confirmed: personality.confirmed
  };
}

function memory() {
  if (!globalThis.gc) return {
    bytes_per_brain: null, model_bytes: null,
    counter: 'Skipped. Launch Node with --expose-gc to measure retained heap.'
  };
  function retained(n, factory) {
    const keep = new Array(n);
    globalThis.gc();
    const before = process.memoryUsage().heapUsed;
    for (let i = 0; i < n; i++) keep[i] = factory(i);
    globalThis.gc();
    const delta = process.memoryUsage().heapUsed - before;
    if (!keep.every(Boolean)) throw new Error('Expected all items to stay live.');
    return delta > 0 ? delta / n : null;
  }
  return {
    bytes_per_brain: retained(1000, make), model_bytes: retained(100, load),
    counter: 'process.memoryUsage().heapUsed after forced GC. Estimates per object across 1,000 live brains sharing a model and 100 separate model loads. Nonpositive deltas are null.'
  };
}

function scaled(factor) {
  const copy = structuredClone(model);
  for (const weights of Object.values(copy.options)) {
    for (let i = 0; i < weights.length; i++) weights[i] *= factor;
  }
  return copy;
}

function schedule(models, sizes, staggered) {
  const dt = 0.1, ticks = count.ticks;
  const brains = [];
  for (const [group, doc] of models.entries()) {
    const warm = new Brain(doc, 'hard', 1);
    warm.open(obs, 0, allowed);
    warm.think(obs, warm.next_think, allowed);
    for (let i = 0; i < sizes[group]; i++) brains.push(new Brain(doc, 'hard', 1000 + brains.length));
  }
  const n = brains.length;
  const startAt = brains.map((b, i) => staggered ? Math.ceil(b.style.rethink_every * i / n / dt - 1e-9) : 0);
  const looks = new Array(n).fill(0);
  const times = [];
  let busiest = 0, delay = 0;
  for (let t = 0; t < ticks; t++) {
    const now = t * dt;
    let total = 0;
    const start = clock();
    for (let i = 0; i < n; i++) {
      if (t < startAt[i]) continue;
      const b = brains[i];
      if (t === startAt[i]) {
        b.open(obs, now, allowed);
      } else {
        const due = b.next_think, before = b.current;
        b.think(obs, now, allowed);
        if (due === b.next_think && before === b.current) continue;
        delay = Math.max(delay, now - due);
      }
      looks[i]++;
      total++;
    }
    times.push(ms(start));
    busiest = Math.max(busiest, total);
  }
  let offset = 0;
  const groups = sizes.map(size => {
    const interval = brains[offset].style.rethink_every;
    const steps = Math.ceil(interval / dt - 1e-9);
    const assigned = looks.slice(offset, offset + size);
    offset += size;
    return {
      agents: size, look_interval_s: interval, interval_on_ticks_s: steps * dt,
      looks_owed: Math.floor(ticks / steps) - Number(staggered),
      looks_min: Math.min(...assigned), looks_max: Math.max(...assigned)
    };
  });
  return {
    agents: n, ticks, tick_s: dt, tick_mean_ms: times.reduce((a, b) => a + b, 0) / ticks,
    tick_max_ms: Math.max(...times), ticks_over_16_7_ms: times.filter(t => t > 1000 / 60).length,
    looks_busiest_tick: busiest, max_delay_s: Number(delay.toFixed(9)),
    looks_min: Math.min(...looks), looks_max: Math.max(...looks),
    models: groups, fair: groups.every(g => g.looks_min >= g.looks_owed)
  };
}

function scheduling() {
  const three = [model, scaled(0.9), scaled(1.1)];
  const shared = [count.groups.reduce((a, b) => a + b, 0)];
  return {
    shared_model_synchronous: schedule([model], shared, false),
    shared_model_staggered: schedule([model], shared, true),
    three_models_synchronous: schedule(three, count.groups, false),
    three_models_staggered: schedule(three, count.groups, true)
  };
}

function fullGame() {
  const seats = [11, 12].map(seed => [new Agent('brain', { model, difficulty: 'hard', seed, tags })]);
  const { timing, last } = measure(() => play(spec, 7, seats), count.games, smoke ? 1 : 5, 'ms');
  return { match_ms: timing, ticks: last.ticks_played, ticks_per_second: last.ticks_played * 1000 / timing.median_ms };
}

function overload() {
  const n = count.overload;
  const times = [];
  let min = n;
  for (let rep = 0; rep <= count.repetitions; rep++) {
    const brains = Array.from({ length: n }, (_, i) => make(i));
    for (const b of brains) b.open(obs, 0, allowed);
    const due = brains.map(b => b.next_think), before = brains.map(b => b.current);
    const now = Math.max(...due);
    const start = clock();
    for (const b of brains) b.think(obs, now, allowed);
    const elapsed = ms(start);
    if (rep > 0) times.push(elapsed);
    const looked = brains.filter((b, i) => b.next_think !== due[i] || b.current !== before[i]).length;
    min = Math.min(min, looked);
  }
  return { brains: n, tick_ms: stats(times, 'ms'), looked_min: min, all_looked: min === n };
}

const cpu = cpus();
const report = {
  mode: smoke ? 'smoke' : 'full',
  engine: 'Node.js', engine_version: process.version,
  runtime_version: existsSync(file('package.json')) ? JSON.parse(read('package.json')).version : 'JavaScript proposal',
  build: 'Node.js ' + process.arch + ', V8 ' + process.versions.v8,
  hardware: { cpu: cpu[0]?.model ?? 'unknown', logical_processors: cpu.length,
    ram_mb: Math.round(totalmem() / 2 ** 20), os: type() + ' ' + release() },
  date: new Date().toISOString(), clock: 'process.hrtime.bigint()',
  inputs: { model_sha256: sha256(modelText), starter_sha256: sha256(specText) },
  model: { features: model.features.length, options: Object.keys(model.options).length },
  init: init(),
  preprocess: { observe_us: measure(() => race.observe(0), count.observations, smoke ? 16 : 2000).timing },
  inference: inference(), memory: memory(), scheduling: scheduling(),
  full_game: fullGame(), overload: overload()
};
const inf = report.inference;
report.checks_passed = inf.looks_confirmed === count.thinks && inf.waits_confirmed === count.thinks &&
  inf.personality_looks_confirmed === count.thinks && report.overload.all_looked &&
  Object.values(report.scheduling).every(run => run.fair) && report.full_game.ticks > 0;
console.log(JSON.stringify(report, null, 2));
if (!report.checks_passed) process.exitCode = 1;

