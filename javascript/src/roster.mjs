// Just Another Classifier Game Brain. One deterministic roster per running team.
import { Brain, Memory, Rng, preset, check_profile, RNG_M, TIME_EPS } from "./brain.mjs";

export const ROSTER_FORMAT = "jac-game-roster/1";
export const STATE_FORMAT = "jac-game-team-state/1";
export const UNITS = 1_000_000;
export const LIMIT = 1_000_000_000;
export const DIRECTIVE_MAX = 0.25;

const object = value => value !== null && typeof value === "object" && !Array.isArray(value);
const has = (map, key) => map != null && Object.prototype.hasOwnProperty.call(map, key);
const get = (map, key) => has(map, key) ? map[key] : null;
const finite = Number.isFinite;
const budgetInRange = value => Number.isInteger(value) && value >= 0 && value <= LIMIT;
const wholeBudget = "budget must be a whole number from 0 to 1000000000 (0 means no limit)";
const describe = value => value == null ? "None" : value === true ? "True" : value === false ? "False" : String(value);
const utf8 = new TextEncoder();

// The reference sorts slot IDs by Unicode code point, independent of the browser locale.
function compareId(a, b) {
  if (a === b) return 0;
  let i = 0;
  while (i < a.length && i < b.length) {
    const x = a.codePointAt(i), y = b.codePointAt(i);
    if (x !== y) return x - y;
    i += x > 0xffff ? 2 : 1;
  }
  return a.length - b.length;
}

function copy(value) {
  if (Array.isArray(value)) return value.map(copy);
  if (!object(value)) return value;
  return Object.fromEntries(Object.entries(value).map(([key, v]) => [key, copy(v)]));
}

function equal(a, b) {
  if (a === b) return true;
  if (Array.isArray(a)) return Array.isArray(b) && a.length === b.length && a.every((v, i) => equal(v, b[i]));
  if (!object(a) || !object(b)) return false;
  const keys = Object.keys(a);
  return keys.length === Object.keys(b).length && keys.every(k => has(b, k) && equal(a[k], b[k]));
}

/** The same slot gets the same seed even when the host reorders its roster. */
export function slot_seed(roster_seed, slot) {
  const n = Math.trunc(Number(roster_seed));
  if (!Number.isSafeInteger(n)) throw new TypeError("roster seed must be a safe integer");
  let h = 7;
  for (const byte of utf8.encode(`${n}:${slot}`)) h = (h * 131 + byte) % RNG_M;
  return h % 2_000_000_000 + 1;
}

// All debits are integral millionths. The permitted range keeps those integers exact.
export function units(v) { return Math.floor(v * UNITS + 0.5); }
export function counted(v) { return units(v) / UNITS; }
export function whole_units(v) {
  return finite(v) && Math.abs(v - counted(v)) <= Math.abs(v) * 2.5e-16;
}

export function request_problem(rq) {
  if (!object(rq) || typeof rq.slot !== "string" || typeof rq.resource !== "string") return "invalid_request";
  const a = rq.amount;
  if (!finite(a) || a < 0 || a > LIMIT || !whole_units(a)) return "invalid_amount";
  const p = has(rq, "priority") ? rq.priority : 0;
  return finite(p) && p >= 0 ? null : "invalid_priority";
}

/** Returns problems in validation order. An empty list means the roster is usable. */
export function check_roster(roster) {
  if (!object(roster)) return ["the roster is not an object"];
  const problems = [];
  if (roster.format !== ROSTER_FORMAT) problems.push(`format is not ${ROSTER_FORMAT}`);
  if (!Array.isArray(roster.slots) || !roster.slots.length) {
    return [...problems, "slots must list at least one slot"];
  }
  const ids = new Set();
  for (const s of roster.slots) {
    if (!object(s) || typeof s.slot !== "string" || !s.slot) {
      problems.push("every slot needs a slot id");
      continue;
    }
    if (ids.has(s.slot)) problems.push(`slot ${s.slot} appears twice`);
    ids.add(s.slot);
    if (has(s, "difficulty") && !["easy", "normal", "hard"].includes(s.difficulty)) {
      problems.push(`slot ${s.slot}: difficulty must be easy, normal or hard`);
    }
    for (const k of ["every", "priority"]) {
      if (has(s, k) && (!finite(s[k]) || s[k] < 0)) problems.push(`slot ${s.slot}: ${k} must be a number, 0 or more`);
    }
    if (has(s, "seed") && !Number.isSafeInteger(s.seed)) problems.push(`slot ${s.slot}: seed must be a whole number`);
  }
  if (roster.budget != null && (!budgetInRange(roster.budget) || roster.budget === 0)) {
    problems.push("budget must be a whole number from 1 to 1000000000");
  }
  const resources = roster.resources ?? {};
  if (!object(resources)) problems.push("resources must map names to {per_step}");
  else for (const id of Object.keys(resources).sort(compareId)) {
    const rate = resources[id]?.per_step;
    if (!finite(rate) || rate < 0 || rate > LIMIT) {
      problems.push(`resource ${id}: per_step must be a number from 0 to 1000000000`);
    } else if (!whole_units(rate)) problems.push(`resource ${id}: per_step must be a whole number of millionths`);
  }
  const groups = roster.groups ?? [];
  if (!Array.isArray(groups)) return [...problems, "groups must be a list"];
  const names = new Set(), parents = new Map(), membership = new Map();
  for (const g of groups) {
    if (!object(g)) {
      problems.push("every group needs a name");
      continue;
    }
    const name = describe(g.group), commander = g.commander;
    if (typeof g.group !== "string" || !g.group) problems.push("every group needs a name");
    else if (names.has(g.group)) problems.push(`group ${name} appears twice`);
    names.add(g.group);
    if (!ids.has(commander)) {
      problems.push(`group ${name}: commander ${describe(commander)} is not a slot`);
      continue;
    }
    if (g.members != null && !Array.isArray(g.members)) {
      problems.push(`group ${name}: members must be a list`);
      continue;
    }
    const members = g.members ?? [];
    for (const m of members) {
      if (!ids.has(m)) problems.push(`group ${name}: member ${describe(m)} is not a slot`);
      else if (m === commander) problems.push(`group ${name}: ${m} cannot command itself`);
      else if (parents.has(m) && parents.get(m) !== commander) {
        problems.push(`${m} has two commanders (${parents.get(m)} and ${commander})`);
      } else if (membership.has(m)) problems.push(`${m} is in two groups (${membership.get(m)} and ${name})`);
      else {
        parents.set(m, commander);
        membership.set(m, name);
      }
    }
    for (const [directive, per] of Object.entries(g.directives ?? {})) {
      for (const [member, lean] of Object.entries(per ?? {})) {
        if (!members.includes(member)) {
          problems.push(`group ${name}: directive ${directive} names ${member}, who is not a member`);
        }
        for (const k of ["prefer", "avoid"]) {
          for (const [option, v] of Object.entries(lean?.[k] ?? {})) {
            if (!finite(v) || v < 0 || v > 1) {
              problems.push(`group ${name}: ${k} ${option} for ${member} must be 0 to 1`);
            }
          }
        }
      }
    }
  }
  for (const start of [...parents.keys()].sort(compareId)) {
    const seen = new Set([start]);
    let id = start;
    while (parents.has(id)) {
      id = parents.get(id);
      if (seen.has(id)) {
        problems.push("command cycle: " + [...seen, id].join(" -> "));
        break;
      }
      seen.add(id);
    }
  }
  return problems;
}

/** Validate the complete slot before changing a running brain or its memory. */
export function slot_problem(s) {
  if (!object(s)) return "the record is not an object";
  if (!finite(s.next)) return "next is not a number";
  if (s.due_since != null && !finite(s.due_since)) return "due_since is not a number";
  const b = s.brain;
  if (!object(b)) return "there is no brain state";
  if (b.current != null && typeof b.current !== "string") return "the brain's current option is not text";
  if (!finite(b.last_switch)) return "the brain's last_switch is not a number";
  if (!finite(b.next_think)) return "the brain's next_think is not a number";
  if (!Number.isInteger(b.rng) || b.rng < 1 || b.rng >= RNG_M) {
    return "the brain's rng is not a whole number from 1 to 2147483646";
  }
  if (!Array.isArray(b.story)) return "the brain's story is not a list";
  for (const entry of b.story) if (!object(entry)) return "the brain's story has an entry that is not an object";
  const mem = s.memory;
  if (mem != null) {
    if (!object(mem)) return "memory is not an object";
    if (has(mem, "matches") && (!Number.isSafeInteger(mem.matches) || mem.matches < 0)) {
      return "memory matches is not a whole number";
    }
    if (has(mem, "traits")) {
      if (!object(mem.traits)) return "memory traits is not an object";
      if (Object.values(mem.traits).some(v => !finite(v) || v < 0 || v > 1)) {
        return "a memory trait is not a number from 0 to 1";
      }
    }
  }
  return null;
}

/**
 * One game in progress. Supply a model per slot and optional maps of profiles,
 * option tags, memories and counter rules. Time values use the game's clock.
 * A budget of zero in this constructor or in a save means unlimited work.
 */
export class Team {
  constructor(roster, models, profiles = null, tags = null, memories = null, counters = null, budget = null) {
    const problems = check_roster(roster);
    if (problems.length) throw new Error("unusable roster: " + problems.join("; "));
    if (budget != null && !budgetInRange(budget)) throw new RangeError(wholeBudget);
    this.roster = roster;
    this.budget_given = budget != null;
    this.budget = budget === 0 ? null : (budget ?? roster.budget ?? null);
    const teamSeed = has(roster, "seed") ? roster.seed : 1;
    this.slots = Object.fromEntries(roster.slots.map(spec => {
      const sid = spec.slot;
      const model = get(models, sid);
      if (model == null) throw new Error(`no model for slot ${sid}`);
      const profile = get(profiles, sid);
      const neutral = {format: "jac-game-profile/1", id: "neutral", traits: {}};
      const personality = typeof profile === "string" ? preset(profile) :
        profile == null || (object(profile) && !Object.keys(profile).length) ? neutral : profile;
      const memory = get(memories, sid);
      const emptyMemory = memory == null || (object(memory) && !Object.keys(memory).length);
      const brain = new Brain(model, spec.difficulty ?? "normal", spec.seed ?? slot_seed(teamSeed, sid),
        emptyMemory ? null : new Memory(memory), get(counters, sid), personality,
        get(tags, sid), spec.fallback ?? null, true);
      return [sid, {spec, brain, next: 0, due_since: null}];
    }));
    this.parent = Object.create(null);
    this.group_of = Object.create(null);
    for (const group of roster.groups ?? []) {
      for (const member of group.members ?? []) {
        this.parent[member] = group.commander;
        this.group_of[member] = group;
      }
    }
    this.directive = Object.create(null);
    this.binding = null;
    this.t = 0;
    this.obs = {};
  }

  depth(sid) {
    let n = 0;
    while (has(this.parent, sid)) {
      ++n;
      sid = this.parent[sid];
    }
    return n;
  }

  _apply_directive(member) {
    const brain = this.slots[member].brain;
    const extra = Object.fromEntries(brain.ids.map(o => [o, 0]));
    const parts = Object.fromEntries(brain.ids.map(o => [o, {}]));
    const commander = this.parent[member];
    const plan = this.slots[commander].brain.current;
    const obs = get(this.obs, commander);
    let info = null;
    if (obs == null) info = {from: commander, expired: "commander_not_observed"};
    else if (plan == null) info = {from: commander, expired: "commander_has_no_plan"};
    else if (obs.allowed != null && !obs.allowed.includes(plan)) {
      info = {from: commander, expired: "commander_option_not_allowed"};
    } else {
      const target = get(get(this.group_of[member].directives, plan), member);
      if (target && Object.keys(target).length) {
        for (const k of ["prefer", "avoid"]) {
          for (const [option, weight] of Object.entries(target[k] ?? {})) {
            if (!has(extra, option)) continue;
            extra[option] += (k === "prefer" ? 1 : -1) * DIRECTIVE_MAX * weight;
            parts[option].directive = extra[option];
          }
        }
        info = {from: commander, directive: plan};
      }
    }
    // Replacing every option's lean also clears a previous order that expired.
    brain.set_extra(extra, parts);
    this.directive[member] = info;
  }

  /** Resolve forced changes first. The optional work queue ages across steps. */
  step(now, obs, requests = null) {
    this.t = now;
    this.obs = obs;
    const out = {t: now, decisions: [], overdue: [], skipped: [], grants: [], refused: []};
    const forced = [], due = [];
    for (const sid of Object.keys(this.slots).sort(compareId)) {
      const st = this.slots[sid];
      const input = get(obs, sid);
      if (input == null) {
        out.skipped.push(sid);
        continue;
      }
      const cur = st.brain.current;
      if (cur != null && input.allowed != null && !input.allowed.includes(cur)) {
        forced.push(sid);
      } else if (now + TIME_EPS >= st.next) {
        st.due_since ??= now;
        due.push(sid);
      }
    }
    const order = (a, b) => this.depth(a) - this.depth(b)
      || (this.slots[b].spec.priority ?? 0) - (this.slots[a].spec.priority ?? 0)
      || compareId(a, b);
    forced.sort(order);
    due.sort((a, b) => this.slots[a].due_since - this.slots[b].due_since || order(a, b));
    const limit = this.budget ?? due.length;
    for (const sid of due.slice(limit)) out.overdue.push({slot: sid, due_since: this.slots[sid].due_since});
    const run = forced.concat(due.slice(0, limit));
    for (let i = 0; i < run.length; ++i) {
      const slot = run[i];
      const input = obs[slot];
      const st = this.slots[slot];
      if (has(this.parent, slot)) this._apply_directive(slot);
      const b = st.brain;
      const receipt = b.think(input.features, now, input.allowed ?? null, input.can_switch ?? true);
      st.next = now + (st.spec.every ?? 0);
      st.due_since = null;
      out.decisions.push({slot, receipt: receipt ?? null, check: b.last_check ?? null, current: b.current ?? null,
        forced: i < forced.length, directive: this.directive[slot] ?? null});
    }
    [out.grants, out.refused] = this._grant(requests ?? []);
    return out;
  }

  _grant(requests) {
    const left = new Map(Object.entries(this.roster.resources ?? {}).map(([k, v]) => [k, units(v.per_step)]));
    const grants = [], refused = [], valid = [];
    for (const [index, rq] of requests.entries()) {
      const reason = request_problem(rq);
      if (reason) refused.push(object(rq) ? {...rq, reason} : {request: rq, reason});
      else valid.push({rq, amount: units(rq.amount), index});
    }
    valid.sort((a, b) => (b.rq.priority ?? 0) - (a.rq.priority ?? 0)
      || compareId(a.rq.slot, b.rq.slot) || compareId(a.rq.resource, b.rq.resource)
      || a.amount - b.amount || a.index - b.index);
    for (const {rq, amount} of valid) {
      const available = left.get(rq.resource);
      if (available === undefined) refused.push({...rq, reason: "unknown_resource"});
      else if (!has(this.slots, rq.slot)) refused.push({...rq, reason: "unknown_slot"});
      else if (amount <= available) {
        left.set(rq.resource, available - amount);
        grants.push({...rq, amount: amount / UNITS});
      } else refused.push({...rq, reason: "budget_spent", left: available / UNITS});
    }
    return [grants, refused];
  }

  /** Detached JSON data. Hosts may assign a binding to pin the inputs they loaded. */
  state() {
    const slots = Object.fromEntries(Object.keys(this.slots).sort(compareId).map(sid => {
      const {brain, next, due_since} = this.slots[sid];
      return [sid, {brain: brain.state(), next, due_since, memory: brain.memory?.to_dict() ?? null}];
    }));
    return {format: STATE_FORMAT, t: this.t, budget: this.budget ?? 0, binding: copy(this.binding), slots};
  }

  restore_problem(d) {
    if (!object(d) || d.format !== STATE_FORMAT) return `not a ${STATE_FORMAT} save`;
    const saved = object(d.slots) ? Object.keys(d.slots).sort(compareId) : [];
    const missing = Object.keys(this.slots).filter(sid => !has(d.slots, sid)).sort(compareId);
    const extra = saved.filter(sid => !has(this.slots, sid));
    if (missing.length || extra.length || !object(d.slots)) {
      return `the save has different slots (missing: ${missing.join(", ") || "none"}; not in this roster: ${extra.join(", ") || "none"})`;
    }
    if (this.binding != null && !equal(d.binding, this.binding)) {
      return "the save was made with other versions of this team's models, personalities or memories";
    }
    if (!finite(d.t)) return "the save's time is not a number";
    if (!budgetInRange(d.budget)) return "the save's budget is not a whole number from 0 to 1000000000 (0 means no limit)";
    for (const sid of saved) {
      const record = d.slots[sid];
      const problem = slot_problem(record);
      if (problem) return `slot ${sid}: ${problem}`;
      const cur = record.brain.current;
      if (cur != null && !this.slots[sid].brain.ids.includes(cur)) {
        return `slot ${sid}: the saved current option ${cur} is not an option of this slot's model`;
      }
    }
    return null;
  }

  restore(d) {
    const problem = this.restore_problem(d);
    if (problem) throw new Error("incompatible save: " + problem);
    this.t = d.t;
    if (!this.budget_given) this.budget = d.budget === 0 ? null : d.budget;
    for (const [sid, record] of Object.entries(d.slots)) {
      const st = this.slots[sid];
      st.brain.restore(record.brain);
      st.next = record.next;
      st.due_since = record.due_since ?? null;
      st.brain.memory = record.memory == null ? null : new Memory(record.memory);
    }
  }
}
