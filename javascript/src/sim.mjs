// Portable starter simulator, replay and training log writer. Only the game calls step().
import { Brain, Rng, preset, selection_of } from './brain.mjs';
import { slot_seed } from './roster.mjs';
import { Match, check_starter } from './starter.mjs';

export const REPLAY_FORMAT = 'jac-game-replay/1';

const sigNumber = n => Number(n).toFixed(6);
const pairs = values => Object.keys(values ?? {}).sort().map(key => key + '=' + sigNumber(values[key])).join(',');
const team = i => 'seat' + i;
const seatName = (i, k) => i + ':' + k;

export function profile_sig(profile) {
  if (!profile) return 'none';
  const p = typeof profile === 'string' ? preset(profile) : profile;
  return [p.id ?? '', pairs(p.traits), pairs(p.prefer), pairs(p.avoid), pairs(p.timing),
    p.memory_mode ?? 'auto'].join('/');
}

export function model_sig(model) {
  const m = model?.model ?? model;
  const ids = Object.keys(m.options).sort();
  let total = 0;
  for (const id of ids) for (const weight of m.options[id]) total += weight;
  return ids.length + 'x' + m.features.length + ':' + sigNumber(total);
}

export class Agent {
  constructor(kind, config = {}) {
    if (!['brain', 'fixed', 'random', 'explorer'].includes(kind))
      throw new TypeError('Unknown agent kind: ' + kind);
    this.kind = kind;
    this.kw = { ...config };
  }
  label() {
    const k = this.kw;
    if (this.kind === 'brain') return ['b', k.difficulty ?? 'normal', k.seed ?? 1, k.fallback || '-',
      profile_sig(k.profile), model_sig(k.model)].join(':');
    if (this.kind === 'fixed') return 'f:' + k.option;
    if (this.kind === 'random') return 'r:' + k.seed;
    return ['e', k.seed, sigNumber(k.switch ?? 0.25), Math.trunc(k.every ?? 1)].join(':');
  }
}

export function default_match_id(game, seed, seats) {
  const labels = seats.flat().map(a => a.label()).join('|');
  return game + '-s' + seed + '-' + slot_seed(seed, labels);
}

function runner(agent, spec, record) {
  const { kind, kw } = agent;
  const seed = kw.seed ?? 1;
  if (!Number.isSafeInteger(seed)) throw new TypeError('An agent seed must be a safe integer.');
  if (kind === 'brain') {
    const model = kw.model?.model ?? kw.model;
    if (!model?.options) throw new TypeError('A brain seat needs a model.');
    for (const id of Object.keys(model.options)) {
      if (!Object.hasOwn(spec.options, id)) throw new RangeError('Option ' + id + ' is missing from ' + spec.id);
    }
    const profile = typeof kw.profile === 'string' ? preset(kw.profile) : kw.profile ?? null;
    const tags = kw.tags ?? kw.model?.provenance?.tags ?? model.tags ?? null;
    const brain = new Brain(model, kw.difficulty ?? 'normal', seed, kw.memory ?? null,
      kw.counters ?? null, profile, tags, kw.fallback ?? null, record);
    return { kind, brain, profile };
  }
  if (kind === 'fixed') return { kind, option: kw.option };
  return { kind, rng: new Rng(seed), every: Math.max(1, Math.trunc(kw.every ?? 1)),
    chance: kw.switch ?? 0.25, current: null };
}

function select(r, features, time, allowed, tick) {
  if (r.kind === 'brain') {
    // Plain brains require a legal opening. Empty actions are owned by the host.
    if (!allowed.length && !r.profile) return [null, null];
    const receipt = r.brain.current == null
      ? r.brain.open(features, time, allowed)
      : r.brain.think(features, time, allowed, true);
    return [allowed.includes(r.brain.current) ? r.brain.current : null, receipt];
  }
  if (!allowed.length) return [null, null];
  if (r.kind === 'fixed') return [allowed.includes(r.option) ? r.option : null, null];
  if (r.kind === 'random') return [allowed[r.rng.randi(allowed.length)], null];
  if (!allowed.includes(r.current) || (tick % r.every === 0 && r.rng.randf() < r.chance)) {
    r.current = allowed[r.rng.randi(allowed.length)];
  }
  return [r.current, null];
}

function buildLog(spec, seed, seats, result, trackers, id, pair) {
  const sides = seats.map((side, i) => {
    const fixed = [];
    let rows = [];
    for (const [k, agent] of side.entries()) {
      if (agent.kind === 'fixed') fixed.push(agent.kw.option);
      else rows.push(...trackers[i][k].rows);
    }
    rows.sort((a, b) => a.t - b.t || a.actor - b.actor);
    if (side.length === 1) rows = rows.map(({ actor, ...rest }) => rest);
    const item = { team: team(i), rows };
    if (fixed.length === side.length) {
      item.learn = false;
      if (new Set(fixed).size === 1) item.fixed = fixed[0];
      else item.fixed_team = fixed.sort();
    }
    return item;
  });
  return {
    match: id || default_match_id(spec.id, seed, seats),
    winner: result.winner == null ? null : team(result.winner),
    length: Math.max(result.length, spec.tick ?? 1), sides, tags: { pair: pair || spec.id + '-s' + seed }
  };
}

/** Play one match. Use log_every > 0 for a trainer-compatible record. */
export function play(spec, seed, agents, record = false, log_every = 0, max_ticks = 100000, match_id = null, pair = null) {
  if (!Number.isSafeInteger(seed)) throw new TypeError('Use an integer seed.');
  if (!Number.isSafeInteger(max_ticks) || max_ticks < 1 || !Number.isSafeInteger(log_every) || log_every < 0)
    throw new RangeError('Invalid tick limit or log interval.');
  const problems = check_starter(spec);
  if (problems.length) throw new TypeError(problems.join('\n'));
  const n = spec.sides ?? 2, size = spec.agents_per_side ?? 1;
  if (!Array.isArray(agents) || agents.length !== n ||
      agents.some(side => !Array.isArray(side) || side.length !== size))
    throw new RangeError('Expected ' + n + ' sides with ' + size + ' agents per side.');
  const seats = agents.map(side => side.map(a => a instanceof Agent ? a : new Agent(a.kind, a)));
  const ids = Object.keys(spec.options).sort();
  const match = new Match(spec, seed);
  const trackers = seats.map(side => side.map(a => ({
    runner: runner(a, spec, record), history: [], rows: [], usage: Object.create(null),
    last: null, turns: 0, switches: 0, reversals: 0, fizzled: 0
  })));
  const ticks = [], decisions = [];
  let turn = 0;
  while (true) {
    if (turn >= max_ticks) throw new RangeError('Match exceeded ' + max_ticks + ' ticks.');
    const t = match.t, inputs = {}, choices = {}, pending = [];
    for (const i of match.acting()) {
      const observed = match.observe(i), taken = [];
      for (const [k, tracker] of trackers[i].entries()) {
        const allowed = match.allowed(i, k, taken);
        const features = { ...observed };
        const seat = seatName(i, k);
        if (spec.team_features && size > 1) {
          for (const id of ids) {
            let count = 0;
            for (let j = 0; j < size; j++) {
              if (j === k) continue;
              const previous = j < k ? choices[seatName(i, j)] : trackers[i][j].last;
              if (previous === id) count++;
            }
            features['mate_' + id] = count;
          }
        }
        if (record) inputs[seat] = { features: { ...features }, allowed: [...allowed] };
        const [option, receipt] = select(tracker.runner, features, t, allowed, turn);
        if (record && receipt != null) {
          const b = tracker.runner.brain;
          decisions.push({ tick: turn, t, seat, receipt, check: b.last_check ?? null, features: { ...features },
            allowed: [...allowed], unscored: allowed.filter(id => !b.ids.includes(id)) });
        }
        if (option != null) {
          const h = tracker.history;
          if (!h.length || h.at(-1) !== option) {
            if (h.length) tracker.switches++;
            if (h.length >= 2 && h.at(-2) === option) tracker.reversals++;
            h.push(option);
          }
          tracker.usage[option] = 1 + (tracker.usage[option] ?? 0);
          if (spec.options[option]?.exclusive) taken.push(option);
          choices[seat] = option;
          if (log_every && tracker.turns % log_every === 0) {
            pending.push({ tracker, seat, row: { t, option, x: { ...features, bias: 1 }, actor: k } });
          }
        }
        tracker.turns++;
      }
      for (const [k, tr] of trackers[i].entries()) tr.last = choices[seatName(i, k)] ?? null;
    }
    const before = match.log.length;
    const done = match.step(choices);
    const fizzled = match.log.slice(before).filter(event => Object.hasOwn(event, 'fizzled')).map(event => event.fizzled);
    for (const { tracker, seat, row } of pending) if (!fizzled.includes(seat)) tracker.rows.push(row);
    for (const seat of fizzled) {
      const [i, k] = seat.split(':').map(Number);
      trackers[i][k].fizzled++;
    }
    if (record) ticks.push({ tick: turn, t, inputs, choices, fizzled,
      state: match.side.map(s => ({ ...s })), shared: { ...match.shared } });
    turn++;
    if (done) break;
  }
  const result = match.result();
  const summary = trackers.flatMap((team, i) => team.map((a, k) => ({
    seat: seatName(i, k), switches: a.switches, reversals: a.reversals,
    usage: Object.fromEntries(Object.entries(a.usage).sort(([a], [b]) => a < b ? -1 : a > b ? 1 : 0)),
    ticks_with_choice: Object.values(a.usage).reduce((sum, x) => sum + x, 0), fizzled: a.fizzled
  })));
  const output = { format: REPLAY_FORMAT, game: { id: spec.id, name: spec.name ?? '' },
    seed, sides: n, agents_per_side: size, ticks_played: turn, result, agents: summary, log: match.log };
  if (record) Object.assign(output, { ticks, decisions });
  if (log_every) output.training = buildLog(spec, seed, seats, result, trackers, match_id, pair);
  return output;
}

/** Interpret current receipt labels even on older recordings. Never modify the stored replay. */
export function readDecisions(replay, {seat = null, from = 0, through = Infinity} = {}) {
  if (replay?.format !== REPLAY_FORMAT || !Array.isArray(replay.decisions))
    throw new TypeError('Expected a recorded jac-game-replay/1 file.');
  return replay.decisions.filter(d => d.tick >= from && d.tick <= through && (seat === null || d.seat === seat))
    .map(d => ({ ...d, selection: selection_of(d.receipt) ?? d.selection ?? null }));
}

export function trainingLine(record) {
  if (!record?.training?.match || !record.training.sides) throw new Error('Enable logging with log_every > 0.');
  return JSON.stringify(record.training) + '\n';
}
