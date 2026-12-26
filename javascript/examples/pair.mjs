// node examples/pair.mjs racing 7 > race.jsonl
import { readFile } from 'node:fs/promises';
import { Agent, default_match_id, play, trainingLine } from '../index.mjs';

const name = process.argv[2] ?? 'racing';
if (!['racing', 'strategy', 'sports', 'survival', 'cards', 'trading', 'rpg'].includes(name))
  throw new Error('Unknown starter. Choose racing, strategy, sports, survival, cards, trading or rpg.');
const seed = Number(process.argv[3] ?? 7);
if (!Number.isSafeInteger(seed)) throw new Error('Use an integer seed.');
const read = async file => JSON.parse(await readFile(new URL('../starters/' + file + '.json', import.meta.url), 'utf8'));
const spec = await read(name);
const model = await read('models/' + name);
const profiles = ['survivor','aggressor','strategist'];
const agents = Array.from({length:spec.sides}, (_,side) =>
  Array.from({length:spec.agents_per_side ?? 1}, (_,k) => ({
    kind:'brain', model, profile:profiles[side], difficulty:'normal', seed:100 + side * 10 + k
  })));
for (let rotation=0; rotation<agents.length; rotation++) {
  const seats = [...agents.slice(rotation), ...agents.slice(0,rotation)];
  const id = default_match_id(name, seed, agents.map(team => team.map(a => new Agent(a.kind, a))));
  const replay = play(spec, seed, seats, true, 1, 100000, id + '-r' + rotation, id);
  process.stdout.write(trainingLine(replay));
  console.error('Rotation', rotation, 'winner', replay.result.winner ?? 'draw', 'scores', replay.result.scores);
}
