// Run with: node tests/starter.mjs
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { Rng } from '../src/brain.mjs';
import { Match, STARTER_FORMAT, check_starter, upkeep_phases } from '../src/starter.mjs';

const fixturePath = process.env.JAC_FIXTURES_DIR
  ? join(process.env.JAC_FIXTURES_DIR, 'starters.json')
  : new URL('./fixtures/starters.json', import.meta.url);
const fixture = JSON.parse(readFileSync(fixturePath, 'utf8'));
const totals = { games: 0, matches: 0, ticks: 0, checks: 0 };
const entries = {};
const logKinds = { refused: 0, fizzled: 0, missed_turn: 0, round_winners: 0 };

// The fixture compares key sets, exact strings, booleans and nulls. Only numbers
// have a tolerance of 1e-12, absolute or relative: this runtime's own exp is the same in every JavaScript engine and
// differs from the C library exp behind the reference fixtures by at most a few units in the last place.
function compare(actual, expected, path) {
  if (expected !== null && typeof expected === 'object') {
    assert(actual !== null && typeof actual === 'object', path);
    assert.equal(Array.isArray(actual), Array.isArray(expected), path);
    assert.deepEqual(Object.keys(actual).sort(), Object.keys(expected).sort(), path);
    ++totals.checks;
    for (const key of Object.keys(expected)) compare(actual[key], expected[key], path + '.' + key);
    return;
  }
  ++totals.checks;
  if (typeof expected === 'number') {
    assert(Number.isFinite(actual) &&
      Math.abs(actual - expected) <= 1e-12 * Math.max(1, Math.abs(expected), Math.abs(actual)),
    `${path}: got ${actual}, expected ${expected}`);
  } else assert.equal(actual, expected, path);
}

function replay(spec, record) {
  const match = new Match(spec, record.seed);
  const context = `${spec.id} seed ${record.seed}`;
  for (const [tick, expected] of record.ticks.entries()) {
    const prefix = `${context} tick ${tick}`;
    assert.equal(match.over, false, prefix);
    const options = {};
    for (const side of match.acting()) {
      const taken = [];
      for (let index = 0; index < match.agents_per_side; ++index) {
        const key = `${side}:${index}`;
        const allowed = match.allowed(side, index, taken);
        options[key] = allowed;
        const action = expected.choices[key];
        if (allowed.includes(action) && spec.options[action].exclusive) taken.push(action);
      }
    }
    compare(options, expected.allowed, prefix + ' legal choices');
    const obs = {};
    for (let i = 0; i < match.n; ++i) obs[i] = match.observe(i);
    compare(obs, expected.obs, prefix + ' observations');
    assert.equal(match.step(expected.choices), tick + 1 === record.ticks.length, prefix + ' done');
    compare(match.t, expected.t, prefix + ' time');
    compare(match.side, expected.state, prefix + ' state');
    compare(match.shared, expected.shared, prefix + ' shared');
    ++totals.ticks;
  }
  assert(match.over, context);
  compare(match.result(), record.result, context + ' result');
  compare(match.log, record.log, context + ' log');
  for (const entry of match.log) {
    for (const key of Object.keys(logKinds)) if (key in entry) ++logKinds[key];
  }
  const final = match.result();
  assert.equal(match.step({}), true);
  assert.deepEqual(match.result(), final);
  ++totals.matches;
  entries[spec.id] = (entries[spec.id] ?? 0) + record.ticks.length;
}

assert.equal(fixture.format, 'jac-game-starter-fixture/1');
for (const { spec, matches } of fixture.games) {
  const original = JSON.stringify(spec);
  assert.deepEqual(check_starter(spec), [], spec.id);
  assert.deepEqual(matches.map(m => m.seed), [11, 12, 13]);
  for (const match of matches) replay(spec, match);
  assert.equal(JSON.stringify(spec), original, 'The interpreter must not edit its input');
  ++totals.games;
}
assert.deepEqual(Object.keys(entries).sort(), ['cards', 'racing', 'rpg', 'sports', 'strategy', 'survival', 'trading']);
assert.equal(totals.matches, 21);

function game(fields = {}) {
  return {
    format: STARTER_FORMAT, state: { energy: { init: 1, min: 0, max: 3 } },
    shared: { pool: { init: 1 } }, options: { wait: {} },
    observations: [{ feature: 'power', expr: { var: 'energy' } }], ...fields,
  };
}

// Verify every expression, including the branches whose evaluation order
// affects the random stream. The other seat's state is read from the board.
{
  const m = new Match(game(), 7);
  m.side[1].energy = 3;
  const checks = [
    [true, 1], [false, 0], [{ var: 'energy' }, 1], [{ other: 'energy' }, 3],
    [{ shared: 'pool' }, 1], [{ time: true }, 0], [{ seat: true }, 0],
    [{ add: [1, 2, 3] }, 6], [{ mul: [2, 3, 4] }, 24], [{ sub: [5, 2] }, 3],
    [{ div: [1, 2] }, .5], [{ min: [8, -2, 9] }, -2], [{ max: [4, 3] }, 4],
    [{ clamp: [9, 1, 3] }, 3], [{ clamp: [-2, 1, 3] }, 1], [{ clamp: [2, 1, 3] }, 2],
    [{ eq: [1, 1] }, 1], [{ gte: [1, 1] }, 1], [{ gt: [1, 1] }, 0],
    [{ lte: [2, 1] }, 0], [{ lt: [2, 3] }, 1],
  ];
  for (const [expression, expected] of checks) assert.equal(m.ev(expression, 0), expected);
  m.rng = new Rng(47);
  const reference = new Rng(47);
  const uniform = { rand: [0, 1] };
  assert.equal(m.ev({ if: [true, 2, uniform] }, 0), 2);
  assert.equal(m.ev({ div: [uniform, 0] }, 0), 0);
  assert.equal(m.rng.s, reference.s);
  const denominator = reference.randf(), numerator = reference.randf();
  assert.equal(m.ev({ div: [uniform, uniform] }, 0), numerator / denominator);
  assert.equal(m.rng.s, reference.s);
  assert.throws(() => m.ev({ invented: true }, 0), /unknown expression/);
}

// A choice can be legal on submission yet become unaffordable before execution.
{
  const m = new Match(game({
    agents_per_side: 2,
    options: { spend: { exclusive: true, cooldown: 1, requires: [{ shared: 'pool' }],
      effects: [{ target: 'shared', var: 'pool', add: -1 }] }, wait: {} },
    missed_turn: [{ var: 'energy', add: -1 }],
  }), 11);
  assert.deepEqual(m.allowed(0, 1, ['spend']), ['wait']);
  m.step({ '0:0': 'spend', '0:1': 'spend', '1:0': 'spend' });
  assert.deepEqual(m.choice, [['spend', null], [null, null]]);
  assert.deepEqual(m.log, [
    { t: 0, refused: '0:1', option: 'spend' }, { t: 0, fizzled: '1:0', option: 'spend' },
    { t: 0, missed_turn: '0:1' }, { t: 0, missed_turn: '1:0' }, { t: 0, missed_turn: '1:1' },
  ]);
  assert.deepEqual(m.side.map(s => s.energy), [0, 0]);
  assert.equal(m.shared.pool, 0);
  m.shared.pool = 1;
  assert.deepEqual(m.acting(), [1, 0]);
  assert.deepEqual(m.allowed(0, 0), ['wait']);
  assert.deepEqual(m.allowed(1, 0), ['spend', 'wait']);
  m.step({});
  assert.deepEqual(m.allowed(0, 0), ['spend', 'wait']);
}

// More than two players: leader selection, shared awards and the no-winner reset.
{
  const spec = game({
    sides: 3, leader_var: 'energy',
    round: { every: 1, rank: { var: 'energy' }, eligible: { var: 'energy' },
      award: [{ var: 'energy', add: { round_share: true } }],
      reset_shared: [{ target: 'shared', var: 'pool', set: { round_winners: true } }] },
  });
  const m = new Match(spec, 31);
  assert.equal(m.other_of(0), 1);
  m.side[0].energy = 0;
  m.step({});
  assert.deepEqual(m.side.map(s => s.energy), [0, 1.5, 1.5]);
  assert.equal(m.shared.pool, 2);
  assert.deepEqual(m.log[0].round_winners, [1, 2]);
  for (const s of m.side) s.energy = 0;
  m.step({});
  assert.deepEqual(m.log[1].round_winners, []);
  assert.equal(m.shared.pool, 0);
  assert.equal(m.round_share, 0);
}

// Independent dice, phased upkeep, cooldown-free interactions and a timed event.
{
  const spec = game({
    length: 2, setup: [{ var: 'energy', set: { seat: true } }],
    options: { cast: { effects: [{ var: 'energy', add: { rand: [0, 0] } }] }, wait: {} },
    interactions: [{ when: ['cast', 'wait'], effects: [{ target: 'all_others', var: 'energy', mul: 2 }] }],
    upkeep: [[{ var: 'energy', add: 1 }], [{ var: 'energy', set: { other: 'energy' } }]],
    events: [{ id: 'rain', chance: 1, duration: 1,
      start: [{ target: 'shared', var: 'pool', set: { rand: [1, 2] } }],
      end: [{ target: 'shared', var: 'pool', set: 0 }] }],
    end: { score: { var: 'energy' } },
  });
  const a = new Match(spec, 9), b = new Match(spec, 9);
  a.step({ '0:0': 'cast', '1:0': 'wait' });
  b.step({});
  assert.deepEqual(a.side.map(s => s.energy), [3, 3]);
  assert.equal(a.shared.pool, b.shared.pool);
  assert.notEqual(a.streams.action[0].s, b.streams.action[0].s);
  assert.equal(a.streams.action[1].s, b.streams.action[1].s);
  const copy = a.result();
  assert.equal(a.step({}), true);
  assert.equal(a.shared.pool, 0);
  assert.equal(a.winner, null);
  assert.notEqual(copy.shared.pool, a.shared.pool);
  copy.state[0].energy = 0;
  assert.equal(a.side[0].energy, 3);
  assert.deepEqual(upkeep_phases({}), []);
  assert.deepEqual(upkeep_phases({ upkeep: spec.upkeep[0] }), [spec.upkeep[0]]);
}

{
  const score = { seat: true };
  const tied = new Match(game({ end: { win_if: [true] } }), 4);
  assert(tied.step({}));
  assert.equal(tied.winner, null);
  const best = new Match(game({ end: { win_if: [true], score } }), 4);
  assert(best.step({}));
  assert.equal(best.winner, 1);
  const loss = new Match(game({ end: { lose_if: [{ seat: true }] } }), 4);
  assert(loss.step({}));
  assert.equal(loss.winner, 0);
  const none = new Match(game({ end: { lose_if: [true] } }), 4);
  assert(none.step({}));
  assert.equal(none.winner, null);
}

{
  const bad = game({
    sides: 3, options: { 'Bad Name': { cooldown: -1, requires: [{ rand: [0, 1] }],
      effects: [{ var: 'missing', add: { sub: [1] } }] } },
    events: [{ id: 'bad', chance: 3, duration: 0 }], tick: 0,
  });
  assert.deepEqual(check_starter(bad), [
    "option id 'Bad Name' must be lower-case letters, digits, - or _ (up to 64)",
    'requires must not draw random numbers (only effects, events and rounds may)',
    "option Bad Name: var 'missing' is not in state",
    'option Bad Name: sub takes 2 arguments',
    'option Bad Name: cooldown must be a whole number of ticks',
    'event bad: chance must be 0 to 1',
    'event bad: duration must be a whole number of ticks, at least 1',
    'leader_var is required with more than two sides',
    'tick must be a positive number',
  ]);
  assert.deepEqual(check_starter(null), ['the specification is not an object']);
}

console.log('Starter fixtures:', JSON.stringify({ ...totals, ticksByGame: entries, logKinds }));
console.log('Starter edge checks passed.');

