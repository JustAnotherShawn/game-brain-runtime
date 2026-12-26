// node tests/tick-loop.mjs
// An independent Sports loop. Generate every pick without calling play() or
// reading any choice from the expected recording.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { Brain, Match, Rng } from '../index.mjs';

const fixturePath = process.env.JAC_FIXTURES_DIR
  ? join(process.env.JAC_FIXTURES_DIR, 'sims.json')
  : new URL('./fixtures/sims.json', import.meta.url);
const data = JSON.parse(readFileSync(fixturePath, 'utf8'));
const sports = data.games.find(game => game.id === 'sports');
assert(sports && sports.spec.team_features);
assert.equal(sports.spec.agents_per_side, 2);
assert.deepEqual(sports.matches.map(m => m.seed), [3, 4, 5, 6]);
const { spec, model, tags } = sports;

function createSeat(config) {
  const { kind, seed, difficulty, profile } = config;
  if (kind === 'brain') {
    const brain = new Brain(model, difficulty, seed, null, null, profile, tags, null, true);
    return (features, allowed, t) => {
      const receipt = brain.current === null
        ? brain.open(features, t, allowed)
        : brain.think(features, t, allowed);
      return { pick: brain.current, receipt, check: brain.last_check ?? null,
        unscored: allowed.filter(id => !brain.ids.includes(id)) };
    };
  }
  if (kind === 'fixed') return () => ({ pick: config.option });
  assert(['random', 'explorer'].includes(kind), kind);
  const rng = new Rng(seed);
  let pick = null;
  return (_, allowed, t, tick) => {
    if (!allowed.length) return {};
    if (kind === 'random' || !allowed.includes(pick) ||
        (tick % config.every === 0 && rng.randf() < config.switch)) {
      pick = allowed[rng.randi(allowed.length)];
    }
    return { pick };
  };
}

function run({ seed, seats }, sideOnly = false) {
  const match = new Match(spec, seed);
  const players = seats.map(row => row.map(createSeat));
  const ticks = [], decisions = [];
  while (!match.over) {
    const tick = ticks.length;
    assert(tick < 1000, 'Sports did not finish');
    const t = match.t, inputs = {}, choices = {};
    for (const side of match.acting()) {
      const taken = [];
      for (const [k, choose] of players[side].entries()) {
        const seat = side + ':' + k;
        const features = sideOnly ? match.observe(side) : match.observeAgent(side, k, choices);
        const allowed = match.allowed(side, k, taken);
        inputs[seat] = { features, allowed };
        const { pick, receipt, check, unscored } = choose(features, allowed, t, tick);
        if (receipt != null) decisions.push({ tick, t, seat, receipt, check, features, allowed, unscored });
        if (!allowed.includes(pick)) continue;
        choices[seat] = pick;
        if (spec.options[pick].exclusive) taken.push(pick);
      }
    }
    const start = match.log.length;
    match.step(choices);
    const fizzled = match.log.slice(start).filter(e => Object.hasOwn(e, 'fizzled')).map(e => e.fizzled);
    ticks.push({ tick, t, inputs, choices, fizzled, state: match.side.map(s => ({ ...s })),
      shared: { ...match.shared } });
  }
  return { ticks, decisions, result: match.result(), log: match.log };
}

const totals = { matches: 0, ticks: 0, inputs: 0, picks: 0, receipts: 0, numeric: 0, maxError: 0,
  sideOnlyChangedPicks: 0 };
function compare(actual, expected, path) {
  if (typeof expected === 'number') {
    const diff = Math.abs(expected - actual);
    assert(Number.isFinite(actual) && diff <= 1e-12 * Math.max(1, Math.abs(expected)), path);
    totals.numeric++;
    totals.maxError = Math.max(totals.maxError, diff);
  } else if (expected !== null && typeof expected === 'object') {
    assert(actual !== null && typeof actual === 'object', path);
    assert.equal(Array.isArray(actual), Array.isArray(expected), path);
    assert.deepEqual(Object.keys(actual).sort(), Object.keys(expected).sort(), path);
    for (const key of Object.keys(expected)) compare(actual[key], expected[key], path + '.' + key);
  } else assert.equal(actual, expected, path);
}

for (const sample of sports.matches) {
  const actual = run(sample);
  for (const key of Object.keys(actual)) compare(actual[key], sample.record[key], 'seed ' + sample.seed + '.' + key);
  totals.matches++;
  totals.ticks += actual.ticks.length;
  totals.receipts += actual.decisions.length;
  const control = run(sample, true);
  for (const [i, frame] of actual.ticks.entries()) {
    totals.inputs += Object.keys(frame.inputs).length;
    totals.picks += Object.keys(frame.choices).length;
    const other = control.ticks[i].choices;
    for (const seat of Object.keys(frame.inputs)) {
      if (frame.choices[seat] !== other[seat]) totals.sideOnlyChangedPicks++;
    }
  }
}
assert(totals.sideOnlyChangedPicks > 0, 'The side-only control should change some actual choices');

// Distinguish accepted, executed and refused submissions. The first spend
// empties a shared resource, so the second is accepted but fizzles. A side
// taking its turn in between must not erase those observations.
const custom = {
  turn_based: true, team_features: true, agents_per_side: 3,
  shared: { pool: { init: 1 } },
  options: {
    spend: { requires: [{ shared: 'pool' }], effects: [{ target: 'shared', var: 'pool', add: -1 }] },
    hold: {}
  }
};
const match = new Match(custom, 1);
assert.deepEqual(match.observeAgent(0, 0), { mate_hold: 0, mate_spend: 0 });
match.step({ '0:0': 'spend', '0:1': 'spend', '0:2': 'bogus' });
assert.deepEqual(match.choice[0], ['spend', null, null]);
assert.deepEqual(match.submitted[0], ['spend', 'spend', null]);
match.step({ '1:0': 'hold', '1:1': 'hold' });
assert.deepEqual(match.observeAgent(0, 0, { '0:1': 'hold' }), { mate_hold: 0, mate_spend: 1 });
assert.deepEqual(match.observeAgent(0, 1), { mate_hold: 0, mate_spend: 0 });
assert.deepEqual(match.observeAgent(0, 2, { '0:0': 'hold', '0:1': 'hold' }), { mate_hold: 2, mate_spend: 0 });
match.step({});
assert.deepEqual(match.observeAgent(0, 0), { mate_hold: 0, mate_spend: 0 });
for (const variant of [{ agents_per_side: 1 }, { team_features: false }]) {
  const m = new Match({ ...spec, ...variant }, 4);
  assert.deepEqual(m.observeAgent(0, 0), m.observe(0));
}
console.log('Sports per-agent tick loop', totals);

