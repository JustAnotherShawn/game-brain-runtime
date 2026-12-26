// Personality changes how a bot uses estimates. Difficulty supplies the base clocks.
export const PROFILE_FORMAT = "jac-game-profile/1";
export const NEUTRAL = Object.freeze({
  aggression: .5, risk: .5, patience: .5, adaptability: .5,
  switching: .5, variety: .5, memory: 0, counter_strength: .5,
});
export const TRAITS = Object.freeze(Object.keys(NEUTRAL));
export const LEAN = Object.freeze({aggression: .2, risk: .15});
export const PREFER_MAX = .15;

const traits = (aggression, risk, patience, adaptability, switching, variety, memory, counter_strength) =>
  Object.freeze({aggression, risk, patience, adaptability, switching, variety, memory, counter_strength});

export const PRESETS = Object.freeze({
  aggressor: Object.freeze({name: "Aggressor",
    summary: "Commits early to attacking plans and presses its advantage.",
    traits: traits(.9, .65, .3, .5, .6, .4, 0, .5)}),
  strategist: Object.freeze({name: "Strategist",
    summary: "Weighs the long game, holds a plan and changes only for a clear gain.",
    traits: traits(.5, .35, .8, .7, .3, .3, .3, .5)}),
  survivor: Object.freeze({name: "Survivor",
    summary: "Plays safe, protects what it has and avoids risky plans.",
    traits: traits(.15, .1, .65, .55, .5, .3, 0, .5)}),
  gambler: Object.freeze({name: "Gambler",
    summary: "Takes long shots, varies its openings and switches on a hunch.",
    traits: traits(.6, .95, .25, .4, .75, .95, 0, .5)}),
  rival: Object.freeze({name: "Rival",
    summary: "Learns the player's habits (memory the game keeps) and opens with counters.",
    traits: traits(.55, .5, .5, .85, .6, .5, 1, .85)}),
  general: Object.freeze({name: "General", coordinates: true,
    summary: "Balanced commander that sets directives for specialist roles.",
    traits: traits(.5, .45, .6, .6, .45, .35, .2, .5)}),
});
export const PRESET_IDS = Object.freeze(Object.keys(PRESETS));

const own = (map, id) => Object.prototype.hasOwnProperty.call(map, id);
const object = value => value !== null && typeof value === "object" && !Array.isArray(value);
const unit = n => Number.isFinite(n) && n >= 0 && n <= 1;

export function preset(pid) {
  if (!PRESET_IDS.includes(pid)) throw new RangeError("unknown personality " + pid + ": use " + PRESET_IDS.join(", "));
  const p = PRESETS[pid];
  const out = {format: PROFILE_FORMAT, id: pid, name: p.name, base: pid,
    traits: {...p.traits}, prefer: {}, avoid: {}, timing: {}};
  if (p.coordinates) out.coordinates = true;
  return out;
}

export function check_profile(profile, option_ids = null) {
  if (!object(profile)) return ["the profile is not an object"];
  const problems = [];
  if (profile.format !== PROFILE_FORMAT) problems.push("format is not " + PROFILE_FORMAT);
  const {traits = {}, prefer = {}, avoid = {}, timing = {}, memory_mode = "auto"} = profile;
  if (!object(traits)) return [...problems, "traits must be an object"];
  for (const [k, value] of Object.entries(traits)) {
    if (!TRAITS.includes(k)) problems.push("unknown trait " + k);
    else if (!unit(value)) problems.push("trait " + k + " must be a number from 0 to 1");
  }
  const ids = option_ids === null ? null : new Set(
    object(option_ids) && !option_ids[Symbol.iterator] ? Object.keys(option_ids) : option_ids);
  for (const [name, map] of [["prefer", prefer], ["avoid", avoid]]) {
    if (!object(map)) {
      problems.push(name + " must map options to strengths from 0 to 1");
      continue;
    }
    for (const [id, v] of Object.entries(map)) {
      if (!unit(v)) problems.push(name + " strength for " + id + " must be a number from 0 to 1");
      else if (ids && !ids.has(id)) problems.push(name + " names " + id + ", which the model does not have");
    }
  }
  if (object(prefer) && object(avoid)) {
    for (const id of Object.keys(prefer).sort()) {
      if (own(avoid, id)) problems.push(id + " is both preferred and avoided: keep it in one list");
    }
  }
  if (!["auto", "on", "off"].includes(memory_mode)) problems.push("memory_mode must be auto, on or off");
  if (!object(timing)) problems.push("timing must be an object");
  else for (const [k, v] of Object.entries(timing)) {
    if (!["rethink_every", "commit"].includes(k)) problems.push("unknown timing " + k + ": use rethink_every or commit");
    else if (v !== null && (!Number.isFinite(v) || v < 0)) problems.push("timing " + k + " must be a number of seconds, 0 or more");
  }
  return problems;
}

export function traits_of(profile) {
  const out = {...NEUTRAL};
  for (const [k, v] of Object.entries(profile.traits ?? {})) {
    if (TRAITS.includes(k)) out[k] = v;
  }
  return out;
}

// Base times have already been pace-scaled. Explicit overrides are absolute seconds.
export function apply_profile(base_style, profile, difficulty_memory) {
  const t = traits_of(profile);
  const st = {...base_style};
  st.rethink_every *= 1.5 - t.adaptability;
  st.commit *= .25 + 1.5 * t.patience;
  st.margin *= .2 + 1.6 * (1 - t.switching);
  st.wildcard = Math.min(.9, st.wildcard * 2 * t.variety);
  st.temperature *= .5 + t.variety;
  st.memory = profile.memory_mode === "off" ? false :
    profile.memory_mode === "on" || Boolean(difficulty_memory) || t.memory > 0;
  for (const k of ["rethink_every", "commit"]) {
    st[k] = Math.max(0, profile.timing?.[k] ?? st[k]);
  }
  st.margin = Math.max(0, st.margin);
  st.temperature = Math.max(.0001, st.temperature);
  return st;
}

export function adjustments(profile, tags, ids) {
  const t = traits_of(profile);
  const {prefer = {}, avoid = {}} = profile;
  return Object.fromEntries(Array.from(ids, id => {
    const tag = tags && own(tags, id) ? tags[id] : {};
    const parts = {};
    for (const k of ["aggression", "risk"]) {
      const lean = tag[k] ?? 0;
      const delta = LEAN[k] * (t[k] - .5) * 2 * lean;
      if (delta !== 0) parts[k] = delta;
    }
    if (own(prefer, id)) parts.prefer = PREFER_MAX * prefer[id];
    if (own(avoid, id)) parts.avoid = -PREFER_MAX * avoid[id];
    return [id, {total: Object.values(parts).reduce((a, b) => a + b, 0), parts}];
  }));
}

