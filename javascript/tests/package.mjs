// Node-only checks of explicit in-memory package loading. No files or game data needed.
import assert from "node:assert/strict";
import { Memory, preset } from "../src/brain.mjs";
import { loadRoster, modelData } from "../src/game.mjs";

const clone = value => JSON.parse(JSON.stringify(value));
const model = weight => ({
  format: "jac-game-brain/1", features: ["slope"],
  options: {climb: [weight], wait: [-weight]},
  tags: {climb: {risk: 0.75}, wait: {aggression: -1}},
});
const profile = patience => ({
  format: "jac-game-profile/1", id: "scout", traits: {patience},
});
const roster = {
  format: "jac-game-roster/1", id: "team", seed: 41, budget: 3,
  slots: [
    {slot: "captain", model: "sample", profile: {preset: "general"}, memory: "player"},
    {slot: "spotter", model: {model: "hill", version: 2},
      profile: {profile: "scout", version: 3}, memory: "player", fallback: "wait"},
    {slot: "guard", model: {model: "hill", version: 1}, profile: null},
  ],
  groups: [{group: "hikers", commander: "captain", members: ["spotter", "guard"],
    directives: {climb: {spotter: {prefer: {climb: 0.5}}}}}],
};
const models = {sample: model(2), "hill-v1": model(-3), "hill-v2": model(4)};
const profiles = {general: preset("general"), "scout-v1": profile(0.1), "scout-v3": profile(0.8)};
const player = new Memory({matches: 4, traits: {rushed: 0.7}});
const assets = {models, profiles, memories: {player}};
const original = clone({roster, assets});
const team = await loadRoster(roster, assets);
const {captain, spotter, guard} = team.slots;
assert.deepEqual(captain.brain.profile, profiles.general);
assert.deepEqual(spotter.brain.profile, profiles["scout-v3"]);
assert.deepEqual(spotter.brain.tags, models["hill-v2"].tags);
assert.equal(guard.brain.profile.id, "neutral");
assert.equal(guard.brain.memory, null);
assert.deepEqual(spotter.brain.memory.to_dict(), player.to_dict());
assert.notEqual(spotter.brain.memory, captain.brain.memory);
spotter.brain.memory.remember({rushed: 0});
assert.equal(spotter.brain.memory.matches, 5);
assert.equal(captain.brain.memory.matches, 4);
assert.equal(player.matches, 4);
const obs = Object.fromEntries(roster.slots.map(({slot}) => [slot, {features: {slope: 1}}]));
const opening = team.step(0, obs);
assert.deepEqual(Object.fromEntries(opening.decisions.map(d => [d.slot, d.current])),
  {captain: "climb", spotter: "climb", guard: "wait"});
assert.deepEqual(opening.decisions.find(d => d.slot === "spotter").directive,
  {from: "captain", directive: "climb"});
assert.deepEqual(clone({roster, assets}), original, "loading or stepping modified the caller's data");

// The binding is portable JSON. It identifies inputs without copying weights into the save.
const save = clone(team.state());
assert.match(save.binding.digest, /^[0-9a-f]{64}$/);
assert.equal(JSON.stringify(save.binding).includes("options"), false);
const again = await loadRoster(clone(roster), clone(assets));
again.restore(save);
assert.deepEqual(again.state(), save);
assert.deepEqual(again.step(10, obs), team.step(10, obs));
for (const change of [
  a => a.models["hill-v2"].options.climb[0]++,
  a => a.models["hill-v1"].tags.wait.aggression = 0.5,
  a => a.profiles["scout-v3"].traits.patience = 0.25,
  a => a.counters = {guard: [{trait: "rushed", options: ["wait"]}]},
]) {
  const other = clone(assets);
  change(other);
  const target = await loadRoster(roster, other);
  assert.throws(() => target.restore(save), /incompatible save/);
}
const reassigned = clone(roster);
reassigned.slots[0].memory = "different-player";
const guest = await loadRoster(reassigned, assets);
assert.equal(guest.slots.captain.brain.memory, null);
assert.throws(() => guest.restore(save), /incompatible save/);

// An unpinned project reference is usable when the package provides just one version.
const single = slot => ({format: "jac-game-roster/1", slots: [{slot: "one", ...slot}]});
const free = single({model: {model: "hill"}, profile: {profile: "scout"}});
const one = await loadRoster(free, {
  models: {"hill-v2": models["hill-v2"]}, profiles: {"scout-v3": profiles["scout-v3"]},
});
assert.deepEqual(one.slots.one.brain.model, models["hill-v2"]);
assert.deepEqual(one.slots.one.brain.profile, profiles["scout-v3"]);
const fallback = await loadRoster(single({model: "sample", profile: {preset: "general"}}), {models});
assert.deepEqual(fallback.slots.one.brain.profile, preset("general"));

// The loader also accepts a wrapped document and starter model stems supplied by the host.
const tags = {wait: {risk: -1}};
const wrapper = {format: "jac-game-brain/2", model: model(1), provenance: {tags}};
assert.deepEqual(modelData(wrapper), {model: wrapper.model, tags});
const starter = await loadRoster(single({model: {starter: "racing"}}), {models: {"starter-racing": wrapper}});
assert.deepEqual(starter.slots.one.brain.tags, tags);

// Explicit and implicit references to the same files are equivalent. New versions
// must reject an old save even when the exported data is byte-for-byte unchanged.
const compatible = (modelVersion, profileVersion) => loadRoster(single({
  model: {model: "hill", version: modelVersion},
  profile: {profile: "scout", version: profileVersion},
}), {
  models: {"hill-v1": model(4), "hill-v2": model(4)},
  profiles: {"scout-v1": profile(0.8), "scout-v3": profile(0.8)},
});
const explicit = await compatible(2, 3);
assert.deepEqual(explicit.binding, one.binding);
explicit.restore(one.state());
for (const pair of [[1, 3], [2, 1]]) {
  const other = await compatible(...pair);
  assert.throws(() => other.restore(one.state()), /incompatible save/);
}

// A saved item can share an id with the built-in sample or a preset.
const names = {
  models: {sample: model(1), "sample-v2": model(-4)},
  profiles: {rival: preset("rival"), "rival-v3": {...profile(0.75), id: "rival"}},
  memories: {one: player},
};
const named = single({model: {model: "sample"}, profile: {profile: "rival"}});
const user = await loadRoster(named, names);
assert.deepEqual(user.slots.one.brain.model, names.models["sample-v2"]);
assert.deepEqual(user.slots.one.brain.profile, names.profiles["rival-v3"]);
assert.equal(user.slots.one.brain.memory, null, "slot id must not select another player's memory");
const builtIn = await loadRoster(single({model: "sample", profile: {preset: "rival"}}), names);
assert.deepEqual(builtIn.slots.one.brain.model, names.models.sample);
assert.deepEqual(builtIn.slots.one.brain.profile, names.profiles.rival);

const sample = {format: "jac-game-brain/1", features: ["slope"],
  options: {rush: [1], air: [1], armor: [1], balanced: [1], boom: [1], turtle: [1]}};
const sampleRoster = single({model: "sample"});
const classic = await loadRoster(sampleRoster, {models: {sample}});
assert.deepEqual(classic.slots.one.brain.tags, {
  rush: {aggression: 1, risk: 0.6}, air: {aggression: 0.5, risk: 0.3}, armor: {aggression: 0.4, risk: 0},
  balanced: {}, boom: {aggression: -0.5, risk: 0.5}, turtle: {aggression: -1, risk: -0.8},
});
const custom = await loadRoster(sampleRoster, {models: {sample: {...sample, tags: {rush: {risk: 0}}}}});
assert.deepEqual(custom.slots.one.brain.tags, {rush: {risk: 0}});
const unrelated = await loadRoster(single({model: {model: "other"}}), {models: {"other-v1": sample}});
assert.deepEqual(unrelated.slots.one.brain.tags, {});

for (const directives of [
  {fly: {spotter: {prefer: {climb: 0.5}}}},
  {climb: {spotter: {prefer: {fly: 0.5}}}},
  {climb: {spotter: {avoid: {fly: 0.5}}}},
]) {
  const bad = clone(roster);
  bad.groups[0].directives = directives;
  await assert.rejects(loadRoster(bad, assets), /Unknown .* option/);
}

const pinned = {model: "hill", version: 2};
const refusals = [
  [{}, assets],
  [{model: "sample"}, {}],
  [{model: {model: "hill"}}, assets],
  [{model: {model: "hill", version: 99}}, assets],
  [{model: {model: "hill", version: 0}}, assets],
  [{model: {model: "hill", version: "2"}}, assets],
  [{model: pinned, profile: {profile: "scout"}}, assets],
  [{model: pinned, profile: {profile: "scout", version: 2}}, assets],
  [{model: pinned, profile: {profile: "scout", version: 1.5}}, assets],
  [{model: pinned, profile: {preset: "not-a-preset"}}, assets],
  [{model: {starter: "missing"}}, assets],
  [{model: "sample"}, {models: {sample: {}}}],
  [{model: {model: "sample"}}, assets],
  [{model: pinned, profile: {profile: "general"}}, assets],
  [{model: {model: "sample", version: null}}, names],
  [{model: "sample", profile: {profile: "rival", version: null}}, names],
  [{model: {...pinned, project: "other"}}, assets],
  [{model: {...pinned, starter: "racing"}}, assets],
  [{model: pinned, profile: {preset: "general", profile: "scout"}}, assets],
  [{model: pinned, profile: {preset: "general", version: 1}}, assets],
  [{model: pinned, profile: {profile: "scout", version: 1, other: true}}, assets],
  [{model: pinned, profile: {preset: "scout"}}, {models, profiles: {scout: profile(0.5)}}],
  [{model: pinned, profile: {profile: "scout"}}, {models, profiles: {"scout-v2": null}}],
  [{model: pinned, fallback: "fly"}, assets],
  [{model: pinned, memory: 1}, assets],
];
for (const [slot, data] of refusals) {
  await assert.rejects(loadRoster(single(slot), data), Error, JSON.stringify(slot));
}
console.log("Package loader passed. Checked pinned and unique versions, tags, presets, memory, continuation,"
  + " changed inputs and " + refusals.length + " invalid inputs and 3 invalid directives.");
