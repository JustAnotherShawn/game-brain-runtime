/** Run with node tests/roster.mjs. The fixture is read relative to this file. */
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { Team, check_roster, slot_seed, units, counted, whole_units, request_problem,
  ROSTER_FORMAT, STATE_FORMAT, UNITS, LIMIT } from "../src/roster.mjs";

const fixturePath = process.env.JAC_FIXTURES_DIR
  ? join(process.env.JAC_FIXTURES_DIR, "rosters.json")
  : new URL("./fixtures/rosters.json", import.meta.url);
const fixture = JSON.parse(readFileSync(fixturePath, "utf8"));
const clone = v => JSON.parse(JSON.stringify(v));
const {roster, models, profiles, steps, expect, save_at} = fixture;
const fresh = (spec = roster, limit = null) => new Team(spec, models, profiles, null, null, null, limit);
const step = (team, i) => team.step(steps[i].t, steps[i].obs, steps[i].requests);
const near = (a, b) => Math.abs(a - b) <= 1e-12 * Math.max(1, Math.abs(b));
let checks = 0, stepsChecked = 0;

// Check both shape and content, including every reported adjustment and refusal.
function compare(actual, wanted, path) {
  ++checks;
  if (typeof wanted === "number") {
    assert.ok(Number.isFinite(actual) && near(actual, wanted), `${path}: got ${actual}, expected ${wanted}`);
  } else if (Array.isArray(wanted)) {
    assert.ok(Array.isArray(actual), path);
    assert.equal(actual.length, wanted.length, path);
    wanted.forEach((v, i) => compare(actual[i], v, `${path}[${i}]`));
  } else if (wanted !== null && typeof wanted === "object") {
    assert.ok(actual && typeof actual === "object" && !Array.isArray(actual), path);
    assert.deepEqual(Object.keys(actual).sort(), Object.keys(wanted).sort(), path);
    for (const [key, v] of Object.entries(wanted)) compare(actual[key], v, `${path}.${key}`);
  } else assert.equal(actual, wanted, path);
}

function compact(row) {
  return {
    t: row.t, skipped: row.skipped, overdue: row.overdue.map(o => o.slot),
    grants: row.grants.map(g => [g.slot, g.resource, g.amount]),
    refused: row.refused.map(r => [r.slot, r.resource, r.reason]),
    decisions: row.decisions.map(({slot, current, forced, receipt, check, directive}) => ({
      slot, current, forced, kind: receipt?.kind ?? null,
      why: receipt?.why ?? check?.why ?? null,
      directive: directive ? (directive.directive ?? "expired:" + directive.expired) : null,
      adjust: receipt?.adjust ?? null, utility: receipt?.utility ?? null,
    })),
  };
}

function checkRun(name, team, start = 0) {
  for (let i = start; i < steps.length; ++i) {
    compare(compact(step(team, i)), expect[i], `${name} step ${i}`);
    ++stepsChecked;
    if (i === save_at) {
      compare(team.state(), fixture.save, name + " checkpoint");
      compare(clone(team.state()), fixture.save, name + " serialized checkpoint");
    }
  }
  return team.state();
}

assert.equal(fixture.format, "jac-game-brain-fixture/roster-1");
assert.equal(roster.format, ROSTER_FORMAT);
assert.equal(fixture.save.format, STATE_FORMAT);
assert.equal(steps.length, expect.length);
assert.deepEqual(check_roster(roster), []);
const initial = clone(fixture);
const baseline = checkRun("reference", fresh());
const restored = fresh();
restored.restore(clone(fixture.save));
compare(checkRun("resume", restored, save_at + 1), baseline, "resumed state");
for (const list of ["groups", "slots"]) {
  const reversed = clone(roster);
  reversed[list].reverse();
  compare(checkRun("reverse " + list, fresh(reversed)), baseline, "reordered final state");
}
assert.deepEqual(fixture, initial, "stepping must not rewrite model, input or request data");

for (const c of fixture.invalid) {
  assert.deepEqual(check_roster(c.roster), c.problems);
  assert.throws(() => fresh(c.roster), {message: "unusable roster: " + c.problems.join("; ")});
}
const mismatch = fixture.restore_refused;
assert.throws(() => fresh(mismatch.roster).restore(fixture.save), {message: mismatch.problem});

const peer = fresh();
step(peer, 0);
const next = step(peer, 1);
for (const c of fixture.restore_bad) {
  const d = clone(fixture.save);
  const key = c.path[c.path.length - 1];
  const node = c.path.slice(0, -1).reduce((obj, part) => obj[part], d);
  if (c.remove) delete node[key];
  else node[key] = c.value;
  const t = fresh();
  step(t, 0);
  const before = clone(t.state());
  assert.equal("incompatible save: " + t.restore_problem(d), c.problem, c.name);
  assert.throws(() => t.restore(d), {message: c.problem}, c.name);
  assert.deepEqual(t.state(), before, c.name + " changed state");
  compare(step(t, 1), next, c.name + " changed the next decision");
}

for (const c of fixture.budget_bad) assert.throws(() => fresh(roster, c.budget), {message: c.problem});
for (const cap of [false, "0", NaN, Infinity]) assert.throws(() => fresh(roster, cap), RangeError);
const unlimited = fresh(roster, 0);
const first = step(unlimited, 0);
assert.deepEqual({decisions: first.decisions.length, overdue: first.overdue.length, state_budget: unlimited.state().budget},
  fixture.budget_zero);
const unbound = fresh();
unbound.restore(clone(unlimited.state()));
assert.equal(unbound.budget, null);
compare(step(unbound, 1), step(unlimited, 1), "unlimited continuation");
for (const override of [0, 1, 4, LIMIT]) {
  const team = fresh(roster, override);
  team.restore(fixture.save);
  assert.equal(team.state().budget, override);
}
const tight = clone(roster);
delete tight.budget;
for (const s of tight.slots) s.every = 0.1;
const clocks = fresh(tight);
for (const t of [0, 0.1, 0.2, 0.3]) {
  const row = clocks.step(t, steps[0].obs);
  assert.equal(row.decisions.length, roster.slots.length);
  assert.deepEqual(row.overdue, []);
}

function resource(amount, priority = 0) {
  return {slot: "red-general", resource: "dust", amount, priority};
}
const spending = clone(roster);
spending.resources.dust.per_step = LIMIT;
const payer = fresh(spending);
for (const {amount, whole, counted: expected} of fixture.amounts) {
  assert.equal(whole_units(amount), whole, "whole " + amount);
  assert.equal(counted(amount), expected, "counted " + amount);
  assert.equal(units(amount), Math.round(expected * UNITS));
  const rq = resource(amount);
  const test = payer.step(0, {}, [rq]);
  assert.equal(request_problem(rq), whole ? null : "invalid_amount");
  if (whole) assert.deepEqual(test.grants, [{...rq, amount: expected}]);
  else assert.deepEqual(test.refused, [{...rq, reason: "invalid_amount"}]);
}
for (const cap of [1e-18, 500000.0000004, 499999999.9999996, 999999999.9999996]) {
  const s = clone(roster);
  s.resources.dust.per_step = cap;
  assert.match(check_roster(s)[0], /whole number of millionths/);
}
const amounts = [resource(0.2), resource(0.1), resource(0.3)];
const awards = fresh().step(0, {}, amounts);
assert.deepEqual(awards.grants.map(g => g.amount), [0.1, 0.2]);
assert.equal(awards.refused[0].left, 0);
assert.equal(request_problem(null), "invalid_request");
assert.equal(request_problem(resource(true)), "invalid_amount");
assert.equal(request_problem(resource(0, null)), "invalid_priority");
assert.equal(request_problem(resource(LIMIT + 1)), "invalid_amount");

assert.equal(slot_seed(42, "red-general"), 553925414);
assert.equal(slot_seed(-17, "café"), 1062205062);
assert.equal(slot_seed(1, "A\u{1f603}"), 1801575990);
assert.equal(slot_seed(0, "alpha"), 1453955083);

const bound = fresh();
bound.binding = {versions: {a: 1, b: 2}, slots: ["red-general"]};
const saved = bound.state();
saved.binding.versions.a = 2;
assert.equal(bound.binding.versions.a, 1);
assert.throws(() => bound.restore(saved), /other versions/);
saved.binding = {slots: ["red-general"], versions: {b: 2, a: 1}};
bound.restore(saved);
assert.equal(bound.restore_problem(saved), null);

// Each save and each restored brain own their own history and memory.
const mem = {"red-general": {matches: 3, traits: {scouted: 0.75}}};
const player = new Team(roster, models, profiles, null, mem);
step(player, 0);
const snapshot = player.state();
const copy = fresh();
copy.restore(snapshot);
snapshot.slots["red-general"].memory.traits.scouted = 0;
snapshot.slots["red-general"].brain.story[0].raw.attack = -1;
for (const t of [player, copy]) {
  assert.deepEqual(t.state().slots["red-general"].memory, mem["red-general"]);
  assert.notEqual(t.state().slots["red-general"].brain.story[0].raw.attack, -1);
}
compare(step(player, 1), step(copy, 1), "detached memory and history");

// An invalid final slot must be refused before any earlier slot can change.
for (const mutate of [
  s => s.memory = {matches: null},
  s => s.memory = {traits: null},
  s => s.memory = {matches: Number.MAX_SAFE_INTEGER + 1},
  s => s.brain.story = new Array(1),
]) {
  const d = clone(fixture.save);
  mutate(d.slots["red-squad-2"]);
  const before = player.state();
  assert.match(player.restore_problem(d), /slot red-squad-2/);
  assert.throws(() => player.restore(d), /incompatible save/);
  assert.deepEqual(player.state(), before);
}

// Forced changes bypass the work limit. Descendants see their commander's new plan.
const chain = ["root", "child", "leaf"];
const mapSlots = fn => Object.fromEntries(chain.map(id => [id, fn(id)]));
const nested = new Team({
  format: ROSTER_FORMAT,
  slots: chain.map((slot, priority) => ({slot, every: 10, priority})),
  groups: chain.slice(1).map((member, i) => ({
    group: member + "-group", commander: chain[i], members: [member],
    directives: {defend: {[member]: {prefer: {defend: 1}}}},
  })),
}, mapSlots(() => models["red-general"]));
const observed = option => mapSlots(() => ({features: {}, allowed: [option]}));
nested.step(0, observed("attack"));
nested.budget = 1;
const forced = nested.step(0.1, observed("defend"));
assert.deepEqual(forced.decisions.map(d => d.slot), chain);
assert.ok(forced.decisions.every(d => d.forced && d.current === "defend"));
assert.deepEqual(forced.decisions.slice(1).map(d => d.directive), [
  {from: "root", directive: "defend"}, {from: "child", directive: "defend"},
]);

console.log(`Roster: ${checks} parity checks over ${stepsChecked} fixture steps, `
  + `${fixture.invalid.length} invalid rosters, ${fixture.restore_bad.length} bad saves, `
  + `${fixture.amounts.length} amounts, ${fixture.budget_bad.length} invalid budgets. All passed.`);
