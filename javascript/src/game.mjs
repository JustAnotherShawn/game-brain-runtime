// High-level helpers. A player owns memory; the host decides when to change it.
import { Brain, Memory, check_model, preset } from './brain.mjs';
import { Team, check_roster } from './roster.mjs';
import { Agent, play, default_match_id } from './sim.mjs';

export function modelData(document) {
  const problems = check_model(document);
  if (problems.length) throw new TypeError(problems.join('; '));
  const wrapped = document.format === 'jac-game-brain/2';
  const model = wrapped ? document.model : document;
  return { model, tags: (wrapped ? document.provenance?.tags : null) ?? model.tags ?? {} };
}

export function createBrain(document, {
  difficulty = 'normal', seed = 1, profile = null, memory = null, counters = null,
  tags = null, fallback = null, trace = false
} = {}) {
  return new Brain(document, difficulty, seed, memory, counters, profile, tags, fallback, trace);
}

function lookup(index, name, what) {
  if (!Object.hasOwn(index, name)) throw new Error('Missing ' + what + ' ' + name);
  return index[name];
}

function referenceName(ref, kind, canPin = false) {
  const id = ref?.[kind];
  if (!ref || typeof ref !== 'object' || Array.isArray(ref) || !Object.hasOwn(ref, kind)
      || typeof id !== 'string' || !/^[a-z0-9][a-z0-9-]{0,63}$/.test(id))
    throw new TypeError('Missing or invalid ' + kind + ' reference');
  for (const key of Object.keys(ref)) {
    if (key !== kind && !(canPin && key === 'version'))
      throw new TypeError('Unexpected ' + key + ' in ' + kind + ' reference');
  }
  return id;
}

// Bare names belong to the sample and presets. A saved item always has a versioned file stem.
// Keep the selected pin even for an implicit reference so a change of version invalidates a save.
function resolve(index, ref, kind) {
  const id = referenceName(ref, kind, true);
  const prefix = id + '-v';
  let version;
  if (Object.hasOwn(ref, 'version')) version = ref.version;
  else {
    const matches = Object.keys(index).filter(k => k.startsWith(prefix) && /^[1-9][0-9]*$/.test(k.slice(prefix.length)));
    if (matches.length !== 1) throw new Error('Select exactly one version for ' + kind + ' ' + id);
    version = Number(matches[0].slice(prefix.length));
  }
  if (!Number.isSafeInteger(version) || version < 1) throw new RangeError('Invalid ' + kind + ' version');
  return {ref: {[kind]: id, version}, document: lookup(index, prefix + version, kind)};
}

function resolveModel(models, ref) {
  if (ref === 'sample') return {ref, document: lookup(models, 'sample', 'model')};
  if (ref && Object.hasOwn(ref, 'starter')) {
    const id = referenceName(ref, 'starter');
    return {ref, document: lookup(models, 'starter-' + id, 'model')};
  }
  return resolve(models, ref, 'model');
}

function resolveProfile(profiles, ref) {
  if (ref == null) return {ref: null, document: null};
  if (!Object.hasOwn(ref, 'preset')) return resolve(profiles, ref, 'profile');
  const name = referenceName(ref, 'preset');
  const builtIn = preset(name);
  return {ref, document: Object.hasOwn(profiles, name) ? profiles[name] : builtIn};
}

// The built-in six-plan sample can be exported without its option tags.
// Supply the same interpretation as the app only for that untagged sample.
function sampleTags(model) {
  const defaults = {
    rush: {aggression: 1, risk: 0.6}, air: {aggression: 0.5, risk: 0.3},
    armor: {aggression: 0.4, risk: 0}, balanced: {},
    boom: {aggression: -0.5, risk: 0.5}, turtle: {aggression: -1, risk: -0.8}
  };
  const ids = Object.keys(model.options);
  return ids.length === 6 && ids.every(id => Object.hasOwn(defaults, id)) ? defaults : {};
}

function checkDirectives(roster, models) {
  for (const group of roster.groups ?? []) {
    for (const [plan, members] of Object.entries(group.directives ?? {})) {
      if (!Object.hasOwn(models[group.commander].options, plan))
        throw new Error('Unknown commander option ' + plan + ' in group ' + group.group);
      for (const [member, lean] of Object.entries(members ?? {})) {
        for (const kind of ['prefer', 'avoid']) {
          for (const option of Object.keys(lean?.[kind] ?? {})) {
            if (!Object.hasOwn(models[member].options, option))
              throw new Error('Unknown ' + kind + ' option ' + option + ' for ' + member);
          }
        }
      }
    }
  }
}

function canonical(value) {
  if (Array.isArray(value)) return '[' + value.map(canonical).join(',') + ']';
  if (value && typeof value === 'object') {
    const keys = Object.keys(value).filter(k => value[k] !== undefined).sort();
    return '{' + keys.map(k => JSON.stringify(k) + ':' + canonical(value[k])).join(',') + '}';
  }
  return JSON.stringify(value);
}

async function fingerprint(value) {
  let subtle = globalThis.crypto?.subtle;
  if (!subtle && typeof process !== 'undefined' && process.versions?.node)
    subtle = (await import('node:crypto')).webcrypto.subtle;
  if (!subtle) throw new Error('Roster binding needs Web Crypto. Use localhost or HTTPS.');
  const bytes = new TextEncoder().encode(canonical(value));
  const hash = await subtle.digest('SHA-256', bytes);
  return Array.from(new Uint8Array(hash), b => b.toString(16).padStart(2, '0')).join('');
}

/**
 * Load a roster from explicitly supplied JSON objects. No implicit file or network access.
 * The binding for this high-level loader identifies actual resolved inputs, without embedding model weights.
 */
export async function loadRoster(roster, { models = {}, profiles = {}, memories = {}, counters = {}, budget = null } = {}) {
  const problems = check_roster(roster);
  if (problems.length) throw new TypeError(problems.join('; '));
  const slots = Object.create(null), styles = Object.create(null), tags = Object.create(null);
  const memory = Object.create(null), resolved = [];
  for (const slot of roster.slots) {
    const id = slot.slot;
    const model = resolveModel(models, slot.model);
    const data = modelData(model.document);
    slots[id] = data.model;
    tags[id] = model.ref === 'sample' && data.model.tags == null && model.document.provenance?.tags == null
      ? sampleTags(data.model) : data.tags;
    if (slot.fallback != null && (typeof slot.fallback !== 'string' || !Object.hasOwn(data.model.options, slot.fallback)))
      throw new Error('Unknown fallback option for ' + id);
    const style = resolveProfile(profiles, slot.profile);
    if (style.ref !== null) {
      if (style.document?.format !== 'jac-game-profile/1') throw new Error('Invalid personality for ' + id);
      styles[id] = style.document;
    }
    const key = slot.memory;
    if (key != null) {
      if (typeof key !== 'string' || !key) throw new TypeError('Invalid memory reference for ' + id);
      if (Object.hasOwn(memories, key))
        memory[id] = memories[key] instanceof Memory ? memories[key].to_dict() : memories[key];
    }
    const setup = { ...slot, model: model.ref, profile: style.ref };
    resolved.push({ setup, model: data.model, tags: tags[id], profile: style.document });
  }
  checkDirectives(roster, slots);
  const instance = new Team(roster, slots, styles, tags, memory, counters, budget);
  instance.binding = { format:'jac-js-inputs/1', digest: await fingerprint({
    ...roster, slots:resolved, counters
  }) };
  return instance;
}

/** Compare a pair of two-side matches with identical world seed and swapped starts. */
export function runPair(spec, seed, sides, { logEvery = 1, maxTicks = 100000 } = {}) {
  if ((spec.sides ?? 2) !== 2 || !Array.isArray(sides) || sides.length !== 2)
    throw new RangeError('runPair requires two sides. Use play with rotated seats for multiplayer.');
  const pair = default_match_id(spec.id, seed, sides.map(side => side.map(a => a instanceof Agent ? a : new Agent(a.kind, a))));
  return [sides, [sides[1], sides[0]]].map((lineup, index) =>
    play(spec, seed, lineup, true, logEvery, maxTicks, pair + '-r' + index, pair));
}
