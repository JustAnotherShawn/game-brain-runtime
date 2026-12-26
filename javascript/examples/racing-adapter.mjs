// Tournament adapter. Run only when selected by the host. One JSON message per line.
import { readFileSync } from 'node:fs';
import { createInterface } from 'node:readline';
import { Match, check_starter } from '../index.mjs';
const spec = JSON.parse(readFileSync(new URL('../starters/racing.json', import.meta.url), 'utf8'));
const errors = check_starter(spec);
if (errors.length) throw new Error(errors.join('; '));
const lines = createInterface({input:process.stdin,crlfDelay:Infinity});
const send = obj => process.stdout.write(JSON.stringify(obj) + '\n');
let phase = 'hello', game, count = 0;
try {
  for await (const line of lines) {
    if (line.length > 1048576) throw new Error('Oversized command');
    if (!line.trim()) continue; // a blank line is not a message
    const packet = JSON.parse(line);
    if (packet.type !== phase) throw new Error('Expected ' + phase);
    if (phase === 'hello') {
      if (packet.protocol !== 'jac-game-adapter/1') throw new Error('Unsupported adapter protocol');
      send({type:'game',id:spec.id,name:spec.name,sides:spec.sides,agents_per_side:1,
        options:Object.keys(spec.options).sort(),features:spec.observations.map(o=>o.feature),
        tick:spec.tick,length:spec.length});
      phase='start'; continue;
    }
    if (phase === 'start') {
      if (!Number.isSafeInteger(packet.seed)) throw new Error('Invalid seed');
      game = new Match(spec,packet.seed);
      phase='act';
    } else {
      if (++count > 1000) throw new Error('Tick limit exceeded');
      if (!packet.choices || Array.isArray(packet.choices) || typeof packet.choices !== 'object')
        throw new Error('Expected choices');
      // A seat that does not exist is a protocol error. A choice the game does not allow is the game's to judge:
      // it is passed on, and the game records the refusal in the log the end message carries.
      for (const seat of Object.keys(packet.choices)) {
        if (!/^[01]:0$/.test(seat)) throw new Error('Unknown seat ' + seat);
      }
      if (game.step(packet.choices)) {
        const result = game.result();
        send({type:'end',t:game.t,winner:result.winner,scores:result.scores,log:game.log});
        break;
      }
    }
    const acting=game.acting(),seats={};
    for (const i of acting) seats[i+':0']={features:game.observe(i),allowed:game.allowed(i)};
    send({type:'observe',t:game.t,acting,seats});
  }
} catch (e) {
  console.error(e.message); process.exitCode=2; // 2 is a protocol error, as in the other adapters
} finally { lines.close(); }
