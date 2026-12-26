// Game Brain performance protocol (perf/PROTOCOL.md) for the JavaScript runtime, through its public API only.
//
// One script for Node.js and for a browser page (see perf/javascript/README.md):
//   Node.js: node --expose-gc perf/javascript/perf.mjs node-run1       (writes perf/javascript/results/node-run1.json)
//   Chrome:  node perf/javascript/run-chrome.mjs chrome-run1            (serves perf.html, runs it headless, writes the file)
//
// Every timed brain is a plain brain, made the way a game makes one: new Brain(model, 'hard', seed).
// look_personality_us adds the strategist preset and the model's option tags.
// Times come from performance.now(). Browsers coarsen that clock, so every per-call time here is the mean of a timed
// group of calls. Each group lasts at least a minimum (100 clock steps and at least 50 microseconds): the group size
// is calibrated by timing whole groups, every timed group is checked against the minimum (the whole scenario is timed
// again with larger groups if one falls short), and the shortest group is recorded. The median and 99th percentile
// are taken over the groups. Node.js also reports single-call times, as the other engines do.

const now = () => performance.now();

function median(xs) {
  const t = [...xs].sort((a, b) => a - b), n = t.length;
  return n % 2 ? t[(n - 1) / 2] : (t[n / 2 - 1] + t[n / 2]) / 2;
}
function p99(xs) {
  const t = [...xs].sort((a, b) => a - b);
  return t[Math.max(0, Math.ceil(t.length * 0.99) - 1)];
}
const round = (v, places = 3) => v == null ? null : Math.round(v * 10 ** places) / 10 ** places;

// The smallest step performance.now() takes, in microseconds.
function clockStep() {
  let step = Infinity;
  for (let i = 0; i < 200000 && step > 0.0005; i++) {
    const a = now();
    let b = now();
    while (b === a) b = now();
    step = Math.min(step, b - a);
  }
  return step * 1000;
}

export async function run(J, env) {
  const { modelText, specText } = env;
  const pause = env.pause ?? (async () => {});
  const step = clockStep();
  const minUs = Math.max(50, 100 * step); // every timed group lasts at least this long

  // Times fn in groups. Returns microseconds per call (median and p99 over groups) and how the groups were made.
  function grouped(fn, calls, warm) {
    for (let i = 0; i < warm; i++) fn();
    let size = 1, calibration = 0;
    // calibration: time whole groups, growing the size until one whole group lasts the minimum (with 25% to spare)
    for (;;) {
      const s = now();
      for (let j = 0; j < size; j++) fn();
      const us = (now() - s) * 1000;
      calibration += size;
      if (us >= 1.25 * minUs) break;
      size = us > 0 ? Math.max(size + 1, Math.ceil(size * 1.25 * minUs / us)) : size * 2;
    }
    for (let attempt = 1; ; attempt++) {
      const groups = Math.max(21, Math.ceil(calls / size)), durations = new Array(groups);
      for (let g = 0; g < groups; g++) {
        const s = now();
        for (let j = 0; j < size; j++) fn();
        durations[g] = (now() - s) * 1000;
      }
      const shortest = Math.min(...durations);
      if (shortest >= minUs || attempt === 10) {
        const per = durations.map(us => us / size);
        return { median: median(per), p99: p99(per), calls_timed: size * groups, group_size: size, groups,
          shortest_group_us: round(shortest), median_group_us: round(median(durations)), minimum_group_us: round(minUs),
          every_group_met_minimum: shortest >= minUs, warmup_calls: warm, calibration_calls: calibration };
      }
      calibration += size * groups; // a group fell short: these groups are discarded and counted as calibration
      size = Math.ceil(size * 1.25 * minUs / shortest);
    }
  }
  // Single-call times (Node.js only: a browser's clock is too coarse for one call).
  function single(fn, calls, warm) {
    for (let i = 0; i < warm; i++) fn();
    const per = new Array(calls);
    for (let i = 0; i < calls; i++) {
      const s = now();
      fn();
      per[i] = (now() - s) * 1000;
    }
    return { median: median(per), p99: p99(per) };
  }

  const out = {
    engine: env.engine, engine_version: env.engine_version, runtime_version: J.VERSION, build: env.build,
    hardware: env.hardware ?? 'not given', cpu_load_before_percent: env.cpu_load_before_percent ?? null,
    date: new Date().toISOString(), label: env.label ?? null,
    protocol: 'perf/PROTOCOL.md, plain brains on hard (tightened version)',
    clock: { source: 'performance.now()', step_us: round(step, 4), cross_origin_isolated: env.crossOriginIsolated ?? null,
      minimum_group_us: round(minUs), note: 'step_us is the smallest step the clock took. Per-call times are means over timed groups of calls; every timed group lasted at least minimum_group_us. Each scenario\'s timing object gives calls_timed, group_size, groups, shortest_group_us, median_group_us, warmup_calls and calibration_calls (warm-up and calibration calls are not timed).' },
  };
  const file = JSON.parse(modelText);
  const model = file.model ?? file, tags = file.provenance?.tags ?? model.tags ?? null;
  const spec = JSON.parse(specText);
  out.model = { features: model.features.length, options: Object.keys(model.options).length,
    name: 'starters/models/racing.json (the Racing sample model)' };
  let seedCounter = 0;
  const newBrain = (seed, m = model) => new J.Brain(m, 'hard', seed);
  const match = new J.Match(spec, 7);
  const features = match.observeAgent(0, 0, {});
  const allowed = match.allowed(0, 0, []);

  // 1. init
  const load = grouped(() => JSON.parse(modelText), 600, 50);
  const brainNew = grouped(() => newBrain(++seedCounter % 100000 + 1), 1000, 200);
  const batches1000 = [];
  for (let rep = 0; rep < 8; rep++) {
    const s = now();
    const keep = new Array(1000);
    for (let i = 0; i < 1000; i++) keep[i] = newBrain(rep * 1000 + i + 1);
    if (rep > 0) batches1000.push(now() - s);
  }
  out.init = { model_load_us: round(load.median), model_load_p99_us: round(load.p99),
    brain_new_us: round(brainNew.median), brain_new_p99_us: round(brainNew.p99),
    brains_1000_ms: round(median(batches1000)), brains_1000_p99_ms: round(p99(batches1000)),
    timing: { model_load: load, brain_new: brainNew },
    note: 'model_load_us: JSON.parse of the model file text; brain_new_us: new Brain(model, "hard", seed); brains_1000_ms: median of 7 rounds of 1,000 constructions after one warm-up round, each round one clock reading of about a millisecond' };
  if (env.single) {
    out.init.single_call = { model_load_us: round(single(() => JSON.parse(modelText), 600, 50).median),
      brain_new_us: round(single(() => newBrain(++seedCounter % 100000 + 1), 1000, 200).median) };
  }
  await pause();

  // 2. preprocess
  const obs = grouped(() => match.observeAgent(0, 0, {}), 20000, 2000);
  out.preprocess = { observe_us: round(obs.median), observe_p99_us: round(obs.p99), timing: { observe: obs },
    note: 'Match.observeAgent(0, 0, choices) on the Racing starter, seed 7 (the starter observations)' };
  if (env.single) out.preprocess.single_call = (s => ({ observe_us: round(s.median), observe_p99_us: round(s.p99) }))(single(() => match.observeAgent(0, 0, {}), 20000, 2000));
  await pause();

  // 3. inference. A look is forced by calling think with the clock at the brain's next look time (brain.next_think);
  // a call counts as a look when next_think moved or the plan changed.
  const N = 100000;
  function lookCase(b) {
    b.think(features, 0, allowed, true); // opens
    let looked = 0, calls = 0;
    const fn = () => {
      const nt = b.next_think, cur = b.current;
      b.think(features, nt, allowed, true);
      calls++;
      if (b.next_think !== nt || b.current !== cur) looked++;
    };
    const t = grouped(fn, N, 5000);
    const s = env.single ? single(fn, N, 0) : null;
    return { t, s, looked, calls };
  }
  const look = lookCase(newBrain(11));
  const wb = newBrain(12);
  wb.think(features, 0, allowed, true);
  const early = 0.5 * wb.next_think;
  let waited = 0, waitCalls = 0;
  const waitFn = () => {
    const nt = wb.next_think, cur = wb.current;
    wb.think(features, early, allowed, true);
    waitCalls++;
    if (wb.next_think === nt && wb.current === cur) waited++;
  };
  const wait = grouped(waitFn, N, 5000);
  const waitSingle = env.single ? single(waitFn, N, 0) : null;
  const pers = lookCase(new J.Brain(model, 'hard', 13, null, null, J.preset('strategist'), tags));
  out.inference = { look_us: round(look.t.median), look_p99_us: round(look.t.p99), wait_us: round(wait.median),
    wait_p99_us: round(wait.p99), look_personality_us: round(pers.t.median), look_personality_p99_us: round(pers.t.p99),
    timing: { look: look.t, wait, look_personality: pers.t },
    calls_made: { look: look.calls, wait: waitCalls, look_personality: pers.calls,
      note: 'every call made in this step, timed or not: warm-up, calibration, timed groups and (Node.js) single calls; each one was checked' },
    looked_calls: look.looked, all_calls_looked: look.looked === look.calls, waiting_calls: waited, all_calls_waited: waited === waitCalls,
    personality_looked_calls: pers.looked, all_personality_calls_looked: pers.looked === pers.calls, personality_profile: 'strategist',
    how_forced: 'think is called with the clock at the brain\'s next look time, brain.next_think, read just before the call; a call counts as a look when next_think moved or the plan changed (that check runs inside the timed group, a few nanoseconds). Wait calls use a clock time before the next look time.' };
  if (env.single) out.inference.single_call = { look_us: round(look.s.median), look_p99_us: round(look.s.p99),
    wait_us: round(waitSingle.median), wait_p99_us: round(waitSingle.p99),
    look_personality_us: round(pers.s.median), look_personality_p99_us: round(pers.s.p99) };
  await pause();

  // 4. memory
  if (env.gc && env.heapUsed) {
    // Each sample runs in its own call, so nothing from the previous sample is still held while the next one starts.
    const sample = (n, make) => {
      env.gc();
      const before = env.heapUsed();
      const keep = new Array(n);
      for (let i = 0; i < n; i++) keep[i] = make(i);
      env.gc();
      const grown = env.heapUsed() - before;
      if (!keep.every(Boolean)) throw new Error('objects were not kept');
      return grown / n;
    };
    const perBrain = [], perModel = [];
    for (let rep = 0; rep < 9; rep++) {
      perBrain.push(sample(1000, i => newBrain(i + 1)));
      perModel.push(sample(100, () => JSON.parse(modelText).model));
    }
    out.memory = { bytes_per_brain: Math.round(median(perBrain)), model_bytes: Math.round(median(perModel)),
      counter: env.memoryCounter, samples_bytes_per_brain: perBrain.map(v => round(v, 1)),
      note: 'median of 9 samples; each sample, in its own function call: forced collection, heap, 1,000 brains (or 100 parsed models) kept alive, forced collection, heap' };
  } else {
    out.memory = { bytes_per_brain: null, model_bytes: null, counter: 'not measured: no forced collection or heap counter in this environment' };
  }
  await pause();

  // 5. scheduling
  const probe = newBrain(1);
  probe.think(features, 0, allowed, true);
  const interval = probe.next_think;
  const scaled = factor => {
    const m = JSON.parse(modelText).model;
    for (const w of Object.values(m.options)) for (let j = 0; j < w.length; j++) w[j] *= factor;
    return m;
  };
  function schedule(models, staggered) {
    const n = 1000, brains = new Array(n), startAt = new Array(n);
    const started = new Array(n).fill(false), due = new Array(n).fill(0), count = new Array(n).fill(0);
    const prevNt = new Array(n).fill(0), prevCur = new Array(n).fill(null);
    for (let i = 0; i < n; i++) {
      brains[i] = newBrain(1001 + i, models[i % models.length]);
      startAt[i] = staggered ? interval * i / n : 0;
    }
    const tickTimes = [];
    let busiest = 0, maxDelay = 0;
    for (let k = 0; k < 600; k++) {
      const t = k * 0.1;
      const s = now();
      for (let i = 0; i < n; i++) {
        if (started[i] || startAt[i] <= t + 1e-9) {
          started[i] = true;
          brains[i].think(features, t, allowed, true);
        }
      }
      tickTimes.push(now() - s);
      let looks = 0;
      for (let i = 0; i < n; i++) {
        if (!started[i]) continue;
        const b = brains[i];
        if (b.next_think !== prevNt[i] || b.current !== prevCur[i]) {
          looks++;
          count[i]++;
          if (prevCur[i] !== null) maxDelay = Math.max(maxDelay, t - due[i]);
          due[i] = b.next_think;
          prevNt[i] = b.next_think;
          prevCur[i] = b.current;
        }
      }
      busiest = Math.max(busiest, looks);
    }
    const effective = Math.ceil(interval / 0.1 - 1e-9) * 0.1;
    const need = Math.floor(60 / effective + 1e-9) - (staggered ? 1 : 0);
    const lo = Math.min(...count), hi = Math.max(...count);
    return { tick_mean_ms: round(tickTimes.reduce((a, b) => a + b, 0) / tickTimes.length), tick_max_ms: round(Math.max(...tickTimes)),
      looks_busiest_tick: busiest, max_delay_s: round(maxDelay, 6), looks_min: lo, looks_max: hi, fair: lo >= need,
      looks_needed: need, effective_interval_s: round(effective, 6) };
  }
  const three = [model, scaled(0.9), scaled(1.1)];
  out.scheduling = { look_interval_s: round(interval, 6), ticks: 600, tick_s: 0.1, agents: 1000,
    note: 'plain brains on hard; every started agent calls think every tick with the same observation (preprocess is measured above); the first call opens the brain and counts as a look; a look is counted when brain.next_think moved or the plan changed; three models = the sample model plus copies with every weight times 0.9 and 1.1 (334, 333, 333 agents); staggered: brain i of n makes its first call in the first tick at or after i/n of one look interval; fair = looks_min >= looks_needed, where looks_needed = floor(60 s / look interval rounded up to whole 0.1 s ticks), less one for the staggered start; tick times are single readings of performance.now() per tick' };
  out.scheduling.one_model_synchronous = schedule([model], false); await pause();
  out.scheduling.one_model_staggered = schedule([model], true); await pause();
  out.scheduling.three_models_synchronous = schedule(three, false); await pause();
  out.scheduling.three_models_staggered = schedule(three, true); await pause();

  // 6. full_game
  const seats = [[{ kind: 'brain', model, tags, difficulty: 'hard', seed: 1 }], [{ kind: 'brain', model, tags, difficulty: 'hard', seed: 2 }]];
  let ticks = 0;
  const game = grouped(() => { ticks = J.play(spec, 7, seats).ticks_played; }, 30, 5);
  out.full_game = { match_ms: round(game.median / 1000, 4), match_p99_ms: round(game.p99 / 1000, 4), timing: { match: game },
    ticks, ticks_per_second: Math.round(ticks / (game.median / 1e6)),
    note: 'play (the runtime\'s own runner), Racing, seed 7, both seats the sample model on hard (plain brains)' };
  await pause();

  // 7. overload
  const overTimes = [];
  let allLooked = true;
  for (let rep = 0; rep <= 21; rep++) {
    const many = new Array(10000), before = new Array(10000);
    for (let i = 0; i < 10000; i++) {
      const b = newBrain(50001 + i);
      b.think(features, 0, allowed, true);
      many[i] = b;
      before[i] = b.next_think;
    }
    const tOver = before[0];
    const s = now();
    for (let i = 0; i < 10000; i++) many[i].think(features, tOver, allowed, true);
    const ms = now() - s;
    if (rep > 0) {
      overTimes.push(ms);
      for (let i = 0; i < 10000; i++) if (many[i].next_think === before[i]) allLooked = false;
    }
    await pause();
  }
  out.overload = { brains: 10000, tick_ms: round(median(overTimes)), tick_p99_ms: round(p99(overTimes)), repetitions: overTimes.length,
    all_looked: allLooked, note: 'fresh brains each repetition, one warm-up repetition first; the clock is at every brain\'s next look time' };
  return out;
}

// Node.js: node --expose-gc perf/javascript/perf.mjs <label>
if (typeof process !== 'undefined' && process.versions?.node && process.argv[1] &&
    import.meta.url === (await import('node:url')).pathToFileURL(process.argv[1]).href) {
  const { readFileSync, writeFileSync, mkdirSync } = await import('node:fs');
  const os = await import('node:os');
  const root = new URL('../../javascript/', import.meta.url);
  const J = await import(new URL('index.mjs', root));
  const label = process.argv[2] ?? 'node-run';
  const cpu = os.cpus();
  const out = await run(J, {
    modelText: readFileSync(new URL('starters/models/racing.json', root), 'utf8'),
    specText: readFileSync(new URL('starters/racing.json', root), 'utf8'),
    engine: 'Node.js', engine_version: `${process.version} (V8 ${process.versions.v8})`,
    build: `Node.js ${process.arch} release build, run with --expose-gc${globalThis.gc ? '' : ' (missing: memory not measured)'}`,
    hardware: process.env.PERF_HARDWARE ?? `${cpu[0]?.model}, ${cpu.length} logical processors, ${Math.round(os.totalmem() / 2 ** 30)} GB RAM, ${os.version()} ${os.release()}`,
    cpu_load_before_percent: process.env.PERF_CPU_LOAD ? Number(process.env.PERF_CPU_LOAD) : null, label, single: true,
    gc: globalThis.gc, heapUsed: () => process.memoryUsage().heapUsed,
    memoryCounter: 'process.memoryUsage().heapUsed (V8 heap) around forced collections (--expose-gc)',
  });
  const text = JSON.stringify(out, null, 1);
  mkdirSync(new URL('results/', import.meta.url), { recursive: true });
  writeFileSync(new URL(`results/${label}.json`, import.meta.url), text + '\n');
  console.log(text);
}
