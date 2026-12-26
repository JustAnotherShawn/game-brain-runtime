// Just Another Classifier Game Brain. Interpreter for portable starter games.
import { Rng } from './brain.mjs';
import { slot_seed } from './roster.mjs';

export const STARTER_FORMAT = 'jac-game-starter/1';

const isObject = x => x !== null && typeof x === 'object' && !Array.isArray(x);
const has = (object, key) => Object.prototype.hasOwnProperty.call(object, key);
const read = (object, key) => has(object, key) ? object[key] : 0;
const table = (length, make) => Array.from({ length }, (_, i) => make(i));

// Event IDs and state names come from JSON. Treat even "__proto__" as data.
function put(record, name, value) {
  if (name === '__proto__') {
    Object.defineProperty(record, name, { value, writable: true, enumerable: true, configurable: true });
  } else {
    record[name] = value;
  }
}

function initialState(definitions) {
  return Object.fromEntries(Object.entries(definitions ?? {}).map(([k, def]) => [k, Number(def.init ?? 0)]));
}

export function upkeep_phases(spec) {
  const upkeep = spec.upkeep ?? [];
  if (!upkeep.length) return [];
  return Array.isArray(upkeep[0]) ? upkeep : [upkeep];
}

/** One starter game. Seats and agents are numbered from zero. */
export class Match {
  constructor(spec, seed) {
    this.spec = spec;
    this.n = spec.sides ?? 2;
    this.agents_per_side = spec.agents_per_side ?? 1;
    this.tick = spec.tick ?? 1;
    this.length = spec.length ?? 60;
    this.t = 0;
    this.turn = 0;
    this.over = false;
    this.winner = null;
    this.log = [];

    // Keep each seat's dice independent. The last stream of each kind is shared.
    this.streams = {};
    for (const kind of ['action', 'world', 'event']) {
      this.streams[kind] = table(this.n + 1, i =>
        new Rng(slot_seed(seed, `${kind}:${i === this.n ? 'shared' : i}`)));
    }
    this.kind = 'world';
    this.rng = this.streams.world[this.n];
    this.round_share = 0;
    this.round_winners = 0;
    this.side = table(this.n, () => initialState(spec.state));
    this.shared = initialState(spec.shared);
    this.cooldown = table(this.n, () => table(this.agents_per_side, () => ({})));
    this.choice = table(this.n, () => Array(this.agents_per_side).fill(null));
    this.submitted = this.choice.map(row => row.slice());
    this.events = {};

    this._apply(spec.setup_shared ?? [], 0, true);
    for (let i = 0; i < this.n; ++i) this._apply(spec.setup ?? [], i);
  }

  /** In multiplayer games the first highest-ranked opponent wins a tie here. */
  other_of(i) {
    if (this.n === 2) return 1 - i;
    const key = this.spec.leader_var;
    let best = null;
    for (let j = 0; j < this.n; ++j) {
      if (j === i) continue;
      if (best === null || read(this.side[j], key) > read(this.side[best], key)) best = j;
    }
    return best;
  }

  /** Evaluate one expression for side i. Only the evaluated branches draw dice. */
  ev(e, i) {
    if (typeof e === 'number') return e;
    if (typeof e === 'boolean') return Number(e);
    const keys = isObject(e) ? Object.keys(e) : [];
    if (keys.length !== 1) throw new TypeError('bad expression ' + repr(e));
    const op = keys[0], a = e[op];
    switch (op) {
      case 'var': return read(this.side[i], a);
      case 'other': return read(this.side[this.other_of(i)], a);
      case 'shared': return read(this.shared, a);
      case 'time': return this.t;
      case 'seat': return i;
      case 'round_share': return this.round_share;
      case 'round_winners': return this.round_winners;
      case 'add': {
        let v = 0;
        for (const term of a) v += this.ev(term, i);
        return v;
      }
      case 'mul': {
        let v = 1;
        for (const term of a) v *= this.ev(term, i);
        return v;
      }
      case 'sub': return this.ev(a[0], i) - this.ev(a[1], i);
      case 'div': {
        // The denominator is evaluated first, including when both sides draw.
        const d = this.ev(a[1], i);
        return d === 0 ? 0 : this.ev(a[0], i) / d;
      }
      case 'min':
      case 'max': {
        let v = this.ev(a[0], i);
        for (let j = 1; j < a.length; ++j) {
          const next = this.ev(a[j], i);
          if (op === 'min' ? next < v : next > v) v = next;
        }
        return v;
      }
      case 'clamp': {
        const v = this.ev(a[0], i), lo = this.ev(a[1], i), hi = this.ev(a[2], i);
        return v < lo ? lo : v > hi ? hi : v;
      }
      case 'gte': return Number(this.ev(a[0], i) >= this.ev(a[1], i));
      case 'lte': return Number(this.ev(a[0], i) <= this.ev(a[1], i));
      case 'gt': return Number(this.ev(a[0], i) > this.ev(a[1], i));
      case 'lt': return Number(this.ev(a[0], i) < this.ev(a[1], i));
      case 'eq': return Number(this.ev(a[0], i) === this.ev(a[1], i));
      case 'if': return this.ev(this.ev(a[0], i) !== 0 ? a[1] : a[2], i);
      case 'rand': {
        const lo = this.ev(a[0], i), hi = this.ev(a[1], i);
        return lo + (hi - lo) * this.rng.randf();
      }
      default: throw new RangeError('unknown expression ' + op);
    }
  }

  /** Side features only. Use observeAgent for individual teammates. */
  observe(i, k = 0) {
    const values = {};
    for (const item of this.spec.observations ?? []) put(values, item.feature, this.ev(item.expr, i));
    return values;
  }

  /**
   * Call for agents in index order with the choices being built this tick.
   * Earlier teammates have acted. Later teammates keep their last accepted pick.
   */
  observeAgent(i, k, choices = {}) {
    const values = this.observe(i, k);
    if (!this.spec.team_features || this.agents_per_side <= 1) return values;
    for (const id of Object.keys(this.spec.options).sort()) {
      let count = 0;
      for (let j = 0; j < this.agents_per_side; j++) {
        if (j === k) continue;
        const role = j < k ? choices?.[`${i}:${j}`] : this.submitted[i][j];
        if (role === id) count++;
      }
      values['mate_' + id] = count;
    }
    return values;
  }

  allowed(i, k = 0, taken = []) {
    if (!this.acting().includes(i)) return [];
    const options = this.spec.options;
    return Object.keys(options).sort().filter(id => {
      if (read(this.cooldown[i][k], id) > 0) return false;
      const option = options[id];
      if ((option.requires ?? []).some(x => this.ev(x, i) === 0)) return false;
      return !option.exclusive || !(taken instanceof Set ? taken.has(id) : taken.includes(id));
    });
  }

  acting() {
    if (this.spec.turn_based) return [this.turn % this.n];
    const first = Math.round(this.t / this.tick) % this.n;
    return table(this.n, j => (first + j) % this.n);
  }

  _apply(effects, i, shared = false) {
    this.rng = this.streams[this.kind][shared ? this.n : i];
    for (const effect of effects) {
      const target = effect.target ?? 'self';
      let stores;
      switch (target) {
        case 'self': stores = [this.side[i]]; break;
        case 'other': stores = [this.side[this.other_of(i)]]; break;
        case 'all_others': stores = this.side.filter((_, j) => i !== j); break;
        case 'shared': stores = [this.shared]; break;
        default: throw new RangeError('bad target ' + target);
      }
      const name = effect.var;
      const bounds = target === 'shared' ? this.spec.shared : this.spec.state;
      const def = bounds && has(bounds, name) ? bounds[name] : {};
      for (const store of stores) {
        const old = read(store, name);
        let value;
        if (has(effect, 'set')) value = this.ev(effect.set, i);
        else if (has(effect, 'add')) value = old + this.ev(effect.add, i);
        else if (has(effect, 'mul')) value = old * this.ev(effect.mul, i);
        else throw new TypeError('an effect needs set, add or mul');
        if (has(def, 'min') && value < def.min) value = def.min;
        if (has(def, 'max') && value > def.max) value = def.max;
        put(store, name, value);
      }
    }
  }

  /** Advance one tick using an object such as { '0:0': 'pass', '0:1': 'shoot' }. */
  step(choices) {
    if (this.over) return true;
    const spec = this.spec;
    const acting = this.acting();
    this.choice = table(this.n, () => Array(this.agents_per_side).fill(null));

    // Validate everyone's submitted choices before any effects change the board.
    for (let i = 0; i < this.n; ++i) {
      const taken = [];
      for (let k = 0; k < this.agents_per_side; ++k) {
        const seat = `${i}:${k}`;
        if (!has(choices, seat)) continue;
        const id = choices[seat];
        if (!acting.includes(i) || !this.allowed(i, k, taken).includes(id)) {
          this.log.push({ t: this.t, refused: seat, option: id });
          continue;
        }
        this.choice[i][k] = id;
        if (spec.options[id].exclusive) taken.push(id);
      }
    }

    // An accepted pick can fizzle during execution. Keep it for the next
    // observation, and leave a resting side's previous picks intact.
    for (const i of acting) this.submitted[i] = this.choice[i].slice();
    this.kind = 'action';
    for (const i of acting) {
      for (let k = 0; k < this.agents_per_side; ++k) {
        const id = this.choice[i][k];
        if (id === null) continue;
        const option = spec.options[id];
        if ((option.requires ?? []).some(x => this.ev(x, i) === 0)) {
          this.choice[i][k] = null;
          this.log.push({ t: this.t, fizzled: `${i}:${k}`, option: id });
          continue;
        }
        this._apply(option.effects ?? [], i);
        // The end-of-tick decrement applies to a newly started cooldown too.
        if (option.cooldown) put(this.cooldown[i][k], id, Math.trunc(option.cooldown) + 1);
      }
    }
    if (spec.missed_turn?.length) {
      for (const i of acting) {
        for (let k = 0; k < this.agents_per_side; ++k) {
          if (this.choice[i][k] !== null) continue;
          this._apply(spec.missed_turn, i);
          this.log.push({ t: this.t, missed_turn: `${i}:${k}` });
        }
      }
    }
    for (const rule of spec.interactions ?? []) {
      const [a, b] = rule.when;
      for (const i of acting) {
        if (!this.choice[i].includes(a)) continue;
        for (let j = 0; j < this.n; ++j) {
          if (i !== j && this.choice[j].includes(b)) this._apply(rule.effects ?? [], i);
        }
      }
    }

    this.kind = 'world';
    for (const phase of upkeep_phases(spec)) {
      for (let i = 0; i < this.n; ++i) this._apply(phase, i);
    }
    const round = spec.round;
    if (round && (Math.round(this.t / this.tick) + 1) % round.every === 0) this._showdown(round);

    this.kind = 'event';
    const dice = this.streams.event[this.n];
    for (const event of spec.events ?? []) {
      const id = event.id;
      if (read(this.events, id) > 0) {
        if (--this.events[id] === 0) this._apply(event.end ?? [], 0, true);
      } else if (dice.randf() < event.chance) {
        put(this.events, id, event.duration ?? 1);
        this._apply(event.start ?? [], 0, true);
      }
    }
    this.kind = 'world';
    for (const side of this.cooldown) {
      for (const timers of side) {
        for (const id of Object.keys(timers)) if (--timers[id] <= 0) delete timers[id];
      }
    }
    if (spec.turn_based) ++this.turn;
    this.t += this.tick;
    this._check_end();
    return this.over;
  }

  _showdown(round) {
    const winners = [];
    let best = -Infinity;
    for (let i = 0; i < this.n; ++i) {
      if (this.ev(round.eligible ?? 1, i) === 0) continue;
      const rank = this.ev(round.rank, i);
      if (rank > best) { best = rank; winners.length = 0; }
      if (rank === best) winners.push(i);
    }
    this.round_winners = winners.length;
    this.round_share = winners.length ? 1 / winners.length : 0;
    for (const i of winners) this._apply(round.award ?? [], i);
    this.log.push({ t: this.t, round_winners: winners });
    for (let i = 0; i < this.n; ++i) this._apply(round.reset ?? [], i);
    this._apply(round.reset_shared ?? [], 0, true);
    this.round_share = 0;
    this.round_winners = 0;
  }

  _check_end() {
    const end = this.spec.end ?? {};
    const seats = table(this.n, i => i);
    const won = seats.filter(i => (end.win_if ?? []).some(x => this.ev(x, i) !== 0));
    const lost = seats.filter(i => (end.lose_if ?? []).some(x => this.ev(x, i) !== 0));
    if (won.length) {
      this.over = true;
      this.winner = won.length === 1 ? won[0] : this._best(won);
    } else if (lost.length >= this.n - 1) {
      this.over = true;
      this.winner = seats.find(i => !lost.includes(i)) ?? null;
    } else if (this.t >= this.length) {
      this.over = true;
      this.winner = this._best(seats);
    }
  }

  _best(seats) {
    const score = this.spec.end?.score;
    if (score == null) return null;
    let best = -Infinity, winner = null;
    for (const i of seats) {
      const value = this.ev(score, i);
      if (value > best) { best = value; winner = i; }
      else if (value === best) winner = null;
    }
    return winner;
  }

  result() {
    const score = this.spec.end?.score;
    return {
      winner: this.winner,
      length: this.t,
      scores: table(this.n, i => score == null ? null : this.ev(score, i)),
      state: this.side.map(s => ({ ...s })),
      shared: { ...this.shared },
    };
  }
}


// Validation mirrors the reference diagnostic order so a game can use the same
// validation output on the desktop and in a browser.
const arity = {
  add: 1, mul: 1, min: 1, max: 1,
  sub: 2, div: 2, gte: 2, lte: 2, gt: 2, lt: 2, eq: 2, rand: 2,
  clamp: 3, if: 3,
};
const asObject = v => isObject(v) ? v : {};
const list = v => Array.isArray(v) ? v : [];

function repr(value) {
  if (value == null) return 'None';
  if (typeof value === 'boolean') return value ? 'True' : 'False';
  if (Array.isArray(value)) return '[' + value.map(repr).join(', ') + ']';
  if (isObject(value)) return '{' + Object.keys(value).map(k => repr(k) + ': ' + repr(value[k])).join(', ') + '}';
  if (typeof value !== 'string') return String(value);
  const quote = value.includes("'") && !value.includes('"') ? '"' : "'";
  const text = value.replaceAll('\\', '\\\\').replaceAll(quote, '\\' + quote)
    .replaceAll('\n', '\\n').replaceAll('\r', '\\r').replaceAll('\t', '\\t')
    .replace(/[\x00-\x1f\x7f-\x9f]/g, ch => '\\x' + ch.charCodeAt(0).toString(16).padStart(2, '0'));
  return quote + text + quote;
}

function hasRand(value) {
  if (Array.isArray(value)) return value.some(hasRand);
  return isObject(value) && (has(value, 'rand') || Object.values(value).some(hasRand));
}

function checkExpr(e, state, shared, where, problems) {
  if (typeof e === 'boolean' || Number.isFinite(e)) return;
  const keys = isObject(e) ? Object.keys(e) : [];
  if (keys.length !== 1) {
    problems.push(`${where}: an expression is a number or an object with one operation`);
    return;
  }
  const op = keys[0], args = e[op];
  if (op === 'var' || op === 'other' || op === 'shared') {
    const domain = op === 'shared' ? 'shared' : 'state';
    if (typeof args !== 'string' || !has(op === 'shared' ? shared : state, args)) {
      problems.push(`${where}: ${op} ${repr(args)} is not in ${domain}`);
    }
  } else if (['time', 'seat', 'round_share', 'round_winners'].includes(op)) {
    if (args !== true) problems.push(`${where}: ${op} takes true`);
  } else if (has(arity, op)) {
    const n = arity[op];
    // All four one-or-more operators are variadic. The others have a fixed arity.
    if (!Array.isArray(args) || (n === 1 ? args.length === 0 : args.length !== n)) {
      problems.push(`${where}: ${op} takes ${n === 1 ? '1 or more' : n} arguments`);
      return;
    }
    for (const term of args) checkExpr(term, state, shared, where, problems);
  } else {
    problems.push(`${where}: unknown operation ${repr(op)}`);
  }
}

function checkEffects(effects, state, shared, where, problems) {
  if (!Array.isArray(effects)) {
    problems.push(`${where}: effects must be a list`);
    return;
  }
  for (const f of effects) {
    if (!isObject(f)) {
      problems.push(`${where}: an effect must be an object`);
      continue;
    }
    const target = has(f, 'target') ? f.target : 'self';
    if (!['self', 'other', 'shared', 'all_others'].includes(target)) {
      problems.push(`${where}: target ${repr(target)} is not self, other, shared or all_others`);
      continue;
    }
    const useShared = target === 'shared';
    if (typeof f.var !== 'string' || !has(useShared ? shared : state, f.var)) {
      problems.push(`${where}: var ${repr(f.var)} is not in ${useShared ? 'shared' : 'state'}`);
    }
    const ops = ['set', 'add', 'mul'].filter(k => has(f, k));
    if (ops.length !== 1) {
      problems.push(`${where}: an effect needs exactly one of set, add or mul`);
      continue;
    }
    checkExpr(f[ops[0]], state, shared, where, problems);
  }
}

/** Return starter format problems in declaration order. Empty means no problems. */
export function check_starter(spec) {
  if (!isObject(spec)) return ['the specification is not an object'];
  const problems = [];
  const options = asObject(spec.options);
  const observations = list(spec.observations);
  const n = has(spec, 'sides') ? spec.sides : 2;
  if (spec.format !== STARTER_FORMAT) problems.push(`format is not ${STARTER_FORMAT}`);
  if (!Object.keys(options).length) problems.push('options must hold at least one option');
  if (!observations.length) problems.push('observations must name at least one feature');
  if (!Number.isInteger(n) || n < 2 || n > 8) problems.push('sides must be 2 to 8');
  for (const id of Object.keys(options)) {
    if (!/^[a-z0-9][a-z0-9_-]{0,63}$/.test(id)) {
      problems.push(`option id ${repr(id)} must be lower-case letters, digits, - or _ (up to 64)`);
    }
  }

  const round = asObject(spec.round), end = asObject(spec.end);
  function deterministic(where, value) {
    if (hasRand(value)) problems.push(`${where} must not draw random numbers (only effects, events and rounds may)`);
  }
  for (const o of Object.values(options)) if (isObject(o)) deterministic('requires', o.requires);
  deterministic('observations', observations.map(o => o?.expr));
  deterministic('end', [end.win_if, end.lose_if, end.score]);
  deterministic('round rank and eligible', [round.rank, round.eligible]);

  const state = asObject(spec.state), shared = asObject(spec.shared);
  const expr = (e, where) => checkExpr(e, state, shared, where, problems);
  const effects = (v, where) => checkEffects(v === undefined ? [] : v, state, shared, where, problems);
  for (const [name, def] of [...Object.entries(state), ...Object.entries(shared)]) {
    if (!isObject(def)) {
      problems.push(`state ${repr(name)} must be an object`);
      continue;
    }
    for (const key of ['init', 'min', 'max']) {
      if (has(def, key) && !Number.isFinite(def[key])) problems.push(`state ${repr(name)}: ${key} must be a number`);
    }
  }
  if (has(spec, 'leader_var') && (typeof spec.leader_var !== 'string' || !has(state, spec.leader_var))) {
    problems.push(`leader_var ${repr(spec.leader_var)} is not in state`);
  }
  for (const [id, option] of Object.entries(options)) {
    if (!isObject(option)) {
      problems.push(`option ${repr(id)} must be an object`);
      continue;
    }
    for (const r of list(option.requires)) expr(r, `option ${id} requires`);
    effects(option.effects, `option ${id}`);
    if (has(option, 'cooldown') && (!Number.isInteger(option.cooldown) || option.cooldown < 0)) {
      problems.push(`option ${id}: cooldown must be a whole number of ticks`);
    }
  }
  for (const rule of list(spec.interactions)) {
    const w = rule?.when;
    if (!Array.isArray(w) || w.length !== 2 || w.some(id => typeof id !== 'string' || !has(options, id))) {
      problems.push("an interaction's when must name two options");
      continue;
    }
    effects(rule.effects, `interaction ${w[0]}/${w[1]}`);
  }
  if (Array.isArray(spec.upkeep) && Array.isArray(spec.upkeep[0])) {
    spec.upkeep.forEach((phase, i) => effects(phase, `upkeep phase ${i + 1}`));
  } else effects(spec.upkeep, 'upkeep');
  for (const key of ['setup', 'missed_turn', 'setup_shared']) effects(spec[key], key);
  for (const event of list(spec.events)) {
    if (!isObject(event) || typeof event.id !== 'string') {
      problems.push('an event needs an id');
      continue;
    }
    if (!Number.isFinite(event.chance) || event.chance < 0 || event.chance > 1) {
      problems.push(`event ${event.id}: chance must be 0 to 1`);
    }
    if (has(event, 'duration') && (!Number.isInteger(event.duration) || event.duration < 1)) {
      problems.push(`event ${event.id}: duration must be a whole number of ticks, at least 1`);
    }
    for (const key of ['start', 'end']) effects(event[key], `event ${event.id} ${key}`);
  }
  if (spec.round != null) {
    if (!Number.isInteger(round.every) || round.every < 1) {
      problems.push('round.every must be a whole number of ticks, at least 1');
    } else {
      expr(round.rank, 'round rank');
      expr(has(round, 'eligible') ? round.eligible : 1, 'round eligible');
      for (const key of ['award', 'reset', 'reset_shared']) effects(round[key], `round ${key}`);
    }
  }
  for (const o of observations) {
    if (!isObject(o) || typeof o.feature !== 'string') problems.push('an observation needs a feature name');
    else expr(o.expr, `observation ${o.feature}`);
  }
  for (const key of ['win_if', 'lose_if']) {
    for (const condition of list(end[key])) expr(condition, `end ${key}`);
  }
  if (end.score != null) expr(end.score, 'end score');
  if (Number.isInteger(n) && n > 2 && !has(spec, 'leader_var')) problems.push('leader_var is required with more than two sides');
  for (const key of ['tick', 'length']) {
    if (has(spec, key) && (!Number.isFinite(spec[key]) || spec[key] <= 0)) problems.push(`${key} must be a positive number`);
  }
  return problems;
}

