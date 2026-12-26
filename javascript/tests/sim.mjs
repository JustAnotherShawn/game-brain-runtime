import {readFileSync} from 'node:fs';
import assert from 'node:assert/strict';
import { join } from 'node:path';
import {Agent, play, readDecisions, trainingLine} from '../src/sim.mjs';
const data = JSON.parse(readFileSync(process.env.JAC_FIXTURES_DIR ? join(process.env.JAC_FIXTURES_DIR, 'sims.json') : new URL('fixtures/sims.json', import.meta.url)));
let numeric = 0, maxError = 0, games = 0, ticks = 0, decisions = 0;

function compare(actual, expected, path) {
  if (typeof expected === 'number') {
    numeric++;
    const err = Math.abs(expected - actual);
    maxError = Math.max(err, maxError);
    assert.ok(Number.isFinite(actual) && err <= 1e-12 * Math.max(1, Math.abs(expected)), path + ' ' + actual + ' vs ' + expected);
  } else if (expected !== null && typeof expected === 'object') {
    assert.ok(actual != null, path + ' missing');
    assert.equal(Array.isArray(actual), Array.isArray(expected), path);
    assert.deepEqual(Object.keys(actual).sort(), Object.keys(expected).sort(), path);
    for (const [k,v] of Object.entries(expected)) compare(actual[k], v, path + '.' + k);
  } else assert.equal(actual, expected, path);
}

assert.equal(data.games.length, 7);
for (const g of data.games) {
  assert.equal(g.matches.length, 4);
  for (const m of g.matches) {
    const seats = m.seats.map(side => side.map(a => new Agent(a.kind, { ...a, model:g.model, tags:g.tags })));
    const output = play(g.spec, m.seed, seats, true, 2);
    compare(output, m.record, g.id + '/seed-' + m.seed);
    assert.deepEqual(JSON.parse(trainingLine(output)), output.training);
    const raw = JSON.stringify(output);
    assert.equal(readDecisions(output).length, output.decisions.length);
    assert.equal(raw, JSON.stringify(output));
    assert.deepEqual(play(g.spec, m.seed, seats, true, 2), output);
    assert.throws(()=>play(g.spec, m.seed, seats, false, 0, 1), /ticks/);
    games++; ticks += output.ticks_played; decisions += output.decisions.length;
  }
}
assert.throws(()=>readDecisions({format:'jac-game-replay/9',decisions:[]}));
console.log('Simulation parity', {games,ticks,decisions,numeric,maxError});
