// node tests/brain.mjs
import {readFileSync} from "node:fs";
import assert from "node:assert/strict";
import {join} from "node:path";
import {
  Brain, Memory, Rng, seed_state, selection_of, check_model, check_profile,
  preset, decide, PRESET_IDS, STORY_MAX, RNG_M, FORMAT, PROFILE_FORMAT, VERSION,
} from "../src/brain.mjs";

const fixture = name => {
  const file = process.env.JAC_FIXTURES_DIR
    ? join(process.env.JAC_FIXTURES_DIR, name + ".json")
    : new URL("./fixtures/" + name + ".json", import.meta.url);
  return JSON.parse(readFileSync(file, "utf8").replace(/^\uFEFF/, ""));
};
assert.equal(VERSION, "2.0.0");
assert.equal(Brain.VERSION, VERSION);
const plain = fixture("parity");
const profiled = fixture("profiles");
const stats = {cases: 0, steps: 0, receipts: 0, resumed: 0, numeric: 0, maxError: 0};
const copy = v => JSON.parse(JSON.stringify(v));

function compare(a, b, path) {
  if (typeof b === "number") {
    const diff = Math.abs(a - b);
    assert.ok(Number.isFinite(a) && diff <= 1e-12, path + ": expected " + b + ", got " + a);
    stats.numeric++;
    stats.maxError = Math.max(stats.maxError, diff);
  } else if (b && typeof b === "object") {
    assert.ok(a && typeof a === "object", path + ": missing");
    assert.equal(Array.isArray(a), Array.isArray(b), path);
    assert.deepEqual(Object.keys(a).sort(), Object.keys(b).sort(), path);
    for (const key of Object.keys(b)) compare(a[key], b[key], path + "." + key);
  } else assert.equal(a, b, path);
}

// The personality fixture stores only the public summary fields and the alternatives' IDs.
function summary(receipt) {
  if (receipt === null) return null;
  const {score, from_score, note, adjust, alternatives, ...brief} = receipt;
  assert.equal(score, receipt.option === null ? null : receipt.raw[receipt.option]);
  if (receipt.kind === "switch") assert.equal(from_score, receipt.raw[receipt.from]);
  for (const id of Object.keys(receipt.raw)) {
    const total = Object.values(adjust[id] ?? {}).reduce((x, y) => x + y, 0);
    compare(receipt.utility[id], receipt.raw[id] + total, "receipt adjustment " + id);
  }
  for (const alt of alternatives) {
    assert.equal(alt.raw, receipt.raw[alt.option]);
    assert.equal(alt.utility, receipt.utility[alt.option]);
  }
  return {...brief, alternatives: alternatives.map(x => x.option)};
}

function checkCase(item, path, withProfile) {
  const model = item.model ?? (withProfile ? profiled : plain).model;
  const create = () => new Brain(model, withProfile ? item.difficulty : item.style, item.seed,
    item.memory == null ? null : new Memory(item.memory), withProfile ? profiled.counters : null,
    item.profile, withProfile ? profiled.tags : null, item.fallback, true);
  const b = create();
  if (withProfile) compare(b.style, item.style, path + ".style");
  assert.equal(item.steps.length, item.expect.length);
  const midway = Math.floor(item.steps.length / 2);
  let resumed;
  for (const [i, step] of item.steps.entries()) {
    const {x, t, allowed, can_switch} = step;
    const here = path + ".steps[" + i + "]";
    if (i === midway) {
      resumed = create();
      resumed.restore(copy(b.state()));
      assert.deepEqual(resumed.state(), b.state());
    }
    const scores = b.score(x, allowed);
    const receipt = b.think(x, t, allowed, can_switch);
    compare(withProfile ? {receipt: summary(receipt), check: b.last_check} : {scores, receipt},
      item.expect[i], here);
    if (resumed) {
      assert.deepEqual(resumed.think(x, t, allowed, can_switch), receipt, here);
      assert.deepEqual(resumed.last_check, b.last_check, here);
    }
    if (receipt !== null) stats.receipts++;
    stats.steps++;
  }
  assert.deepEqual(resumed.state(), b.state(), path + " save continuation");
  assert.equal(b.story.length, Math.min(b.trace.length, STORY_MAX));
  const common = {current: b.current, rng: b.rng.s};
  if (withProfile) assert.deepEqual({...common, trace_len: b.trace.length}, item.final, path);
  else assert.deepEqual({...common, story_len: b.story.length, last_text: b.story.at(-1)?.text ?? null},
    item.final_state, path);
  stats.resumed++;
  stats.cases++;
}

const rng = new Rng(plain.rng.seed);
assert.deepEqual(plain.rng.first.map(() => rng.next()), plain.rng.first);
for (const [i, c] of plain.cases.entries()) checkCase(c, "parity." + i, false);
checkCase(plain.advantage_case, "advantage", false);
for (const [i, c] of profiled.cases.entries()) checkCase(c, "profiles." + i, true);
console.log("Decision parity", stats);


// Additional integration and boundary cases beyond the fixed reference vectors.
const base = {
  format: FORMAT, features: ["bias", "signal"], pace: 36,
  options: {left: [0, -1], right: [0, 1]}, labels: {left: "Left", right: "Right"},
};
const neutral = {format: PROFILE_FORMAT};
const wrapper = {format: "jac-game-brain/2", model: base,
  provenance: {tags: {left: {aggression: -1}, right: {aggression: 1}}}};
const tagged = new Brain(wrapper, "normal", 7, null, null, "aggressor");
assert.deepEqual(check_model(wrapper), []);
assert.deepEqual(tagged.vector({}), [1, 0]);
assert.deepEqual(tagged.score({signal: 2}), tagged.score(new Float64Array([1, 2])));
assert.deepEqual(tagged.score({}, new Set(["left"])), {left: .5});
assert.deepEqual(tagged.score({}, []), {});
assert.ok(tagged.utility(tagged.score({})).right > .5);
assert.equal(tagged.style.rethink_every, 1.2);
assert.equal(new Brain(base, {commit: 1}).style.rethink_every, 40);
assert.equal(new Brain({...base, pace: 1}).style.commit, 3);
assert.equal(new Brain({...base, pace: 1e6}).style.commit, 600);
for (const name of PRESET_IDS) {
  const a = preset(name);
  assert.deepEqual(check_profile(a, ["left", "right"]), []);
  a.traits.risk = 14;
  assert.notEqual(a.traits.risk, preset(name).traits.risk);
}
const locked = {...preset("rival"), memory_mode: "off", timing: {commit: 3, rethink_every: .1}};
const careful = new Brain(base, "hard", 2, null, null, locked);
assert.equal(careful.style.memory, false);
assert.equal(careful.style.commit, 3);
assert.equal(careful.style.rethink_every, .1);
const fast = {...neutral, timing: {commit: 0, rethink_every: null}, memory_mode: "on"};
assert.equal(new Brain(base, "easy", 2, null, null, fast).style.memory, true);

const memory = new Memory();
for (const n of [1, 1, 0]) memory.remember({rushed: n});
compare(memory.to_dict(), {matches: 3, traits: {rushed: .375375}}, "memory decay");
const oldHabit = memory.traits.rushed;
memory.remember({other: 1});
assert.equal(memory.traits.rushed, oldHabit);
const memo = new Memory(memory.to_dict());
memory.remember({rushed: 1}, 1);
assert.notEqual(memo.traits.rushed, memory.traits.rushed);
const rules = [{trait: "rushed", above: .5, options: ["left"], note: "rushed early"}];
const counter = new Brain(base, "hard", 5, memory, rules, "rival");
assert.equal(counter.open({}).kind, "counter");
assert.equal(selection_of(counter.story[0]), "counter");
assert.equal(counter.open({}, 1, ["right"]).option, "right");
const disabled = new Brain(base, "hard", 5, memory, rules, locked);
assert.equal(disabled.open({}).kind, "open");

for (const why of ["wildcard", "variety", "counter", "best_utility", "forced"]) {
  for (const left of [.4, .5, .6]) {
    const expected = ["wildcard", "variety", "counter"].includes(why) ? why :
      left >= .5 ? "top" : why === "best_utility" ? "weighted_draw" : why;
    assert.equal(selection_of({why, option: "left", utility: {left, right: .5}}), expected);
  }
}
assert.equal(selection_of(null), null);
assert.equal(selection_of({kind: "no_option", option: null, utility: {}}), null);
assert.equal(selection_of({kind: "open", option: "right", score: .4}), null);

for (const profile of [null, neutral]) {
  const b = new Brain(base, "easy", 4, null, null, profile, null, "safe", true);
  if (!profile) assert.throws(() => b.open({}, 0, []), /no options/);
  const empty = decide(b, {}, 0, []);
  assert.equal(empty.action, "safe");
  assert.equal(empty.receipt.kind, "no_option");
  assert.equal(empty.selection, null);
  assert.deepEqual(empty.check, {kind: "no_option", why: "no_legal_option", t: 0});
  assert.deepEqual(b.story, [empty.receipt]);
  assert.deepEqual(b.trace, [empty.receipt]);
  assert.equal(empty.current, null);
  assert.equal(decide(b, {}, 1, ["left"]).action, "left");
  if (!profile) assert.equal(b.think({}, 1.01, []), null);
  const late = decide(b, {}, 1.02, []);
  assert.equal(late.current, "left");
  assert.equal(late.receipt.retained, "left");
  assert.equal(late.receipt.option, null);
  assert.equal(late.action, "safe");
  const forced = decide(b, {}, 1.03, ["right"], false);
  assert.equal(forced.receipt.kind, "forced");
  assert.equal(forced.action, "right");
  assert.equal(b.think({}, 1.04, ["right"]), null);
  if (profile) assert.equal(b.last_check.why, "never_rethinks");
  for (let i = 2; i < 88; ++i) b.think({}, i, [i % 2 ? "right" : "left"]);
  assert.equal(b.story.length, 64);
  assert.ok(b.trace.length > b.story.length);
  assert.deepEqual(b.story, b.trace.slice(-64));
  const saved = b.state();
  const fresh = new Brain(base, "easy", 77, null, null, profile);
  fresh.restore(saved);
  saved.story[0].text = "changed outside";
  if (profile) saved.story[0].raw.left = 14;
  assert.deepEqual(fresh.state(), b.state());
  const previous = fresh.state();
  for (const broken of [{rng: 0}, {rng: 1.25}, {rng: RNG_M}, {next_think: NaN}, {story: [null]}]) {
    assert.throws(() => fresh.restore({...previous, ...broken}));
    assert.deepEqual(fresh.state(), previous);
  }
  fresh.restore({...previous, current: "missing"});
  assert.equal(fresh.current, null);
}

const reserved = {
  format: FORMAT, features: ["bias", "toString"],
  options: Object.fromEntries(["__proto__", "constructor", "toString"].map(k => [k, [0, 1]])),
};
const special = new Brain(reserved, "normal", 1, null, null, neutral);
assert.equal(special.score({})["__proto__"], .5);
assert.equal(special.label("constructor"), "constructor");
special.set_extra({["__proto__"]: .2}, {["__proto__"]: {directive: .2}});
const specialReceipt = special.open({}, 0, ["__proto__"]);
assert.equal(specialReceipt.utility["__proto__"], .7);
assert.deepEqual(specialReceipt.adjust["__proto__"], {directive: .2});
special.set_extra(null);
assert.equal(special.utility(special.score({}))["__proto__"], .5);

for (const bad of [null, {}, {...wrapper, model: null}, {...base, options: {a: [1, NaN]}},
  {...base, kind: "advantage"}, {...base, pace: 0}, {...base, prior: {left: "1"}},
  {...base, format: "jac-game-brain/3"}, {...base, features: []}, {...base, labels: null}]) {
  assert.ok(check_model(bad).length);
  assert.throws(() => new Brain(bad));
}
for (const bad of [{}, {...neutral, traits: {risk: 2}}, {...neutral, timing: {commit: -1}},
  {...neutral, avoid: {left: 1}, prefer: {left: 0}}, {...neutral, memory_mode: "yes"},
  {...neutral, prefer: {absent: .4}}]) {
  assert.ok(check_profile(bad, new Set(["left", "right"])).length);
  assert.throws(() => new Brain(base, "normal", 0, null, null, bad));
}
assert.throws(() => new Brain(base, {}, 0, null, null, neutral));
assert.throws(() => tagged.score([1]));
for (const signal of [NaN, Infinity, true, null, "2"]) assert.throws(() => tagged.score({signal}));
const before = careful.state();
assert.throws(() => careful.think([1], 0));
assert.deepEqual(careful.state(), before);
assert.equal(seed_state(-3), seed_state(3));
assert.ok(seed_state(0) > 0);
assert.throws(() => new Rng(NaN));
assert.throws(() => new Rng(25).randi(0));
console.log("Decision boundary tests passed");

