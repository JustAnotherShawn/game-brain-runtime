// Verify a complete exchange through actual stdin and stdout without starting any service.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { Match, runPair, trainingLine, readDecisions } from '../index.mjs';

const get = file => JSON.parse(readFileSync(new URL(file,import.meta.url),'utf8'));
const spec = get('../starters/racing.json');
const model = get('../starters/models/racing.json');
const runner = fileURLToPath(new URL('../examples/racing-adapter.mjs',import.meta.url));
const hello = {type:'hello',protocol:'jac-game-adapter/1'};
function send(messages) {
  return spawnSync(process.execPath,[runner],{
    input:messages.map(x=>JSON.stringify(x)+'\n').join(''),encoding:'utf8',timeout:15000,windowsHide:true
  });
}
const matches = runPair(spec,7,[
  [{kind:'brain',model,profile:'aggressor',difficulty:'hard',seed:21}],
  [{kind:'brain',model,profile:'survivor',difficulty:'normal',seed:22}]
]);
assert.equal(matches[0].training.tags.pair,matches[1].training.tags.pair);
assert.notEqual(matches[0].training.match,matches[1].training.match);
let total=0;
for (const replay of matches) {
  assert.deepEqual(JSON.parse(trainingLine(replay)),replay.training);
  assert.ok(readDecisions(replay,{seat:'1:0'}).every(x=>x.seat==='1:0'));
  const response=send([hello,{type:'start',seed:7},...replay.ticks.map(t=>({type:'act',choices:t.choices}))]);
  assert.equal(response.status,0,response.stderr);
  const transcript=response.stdout.trim().split(/\r?\n/).map(s=>JSON.parse(s));
  const head=transcript.shift(),end=transcript.pop();
  assert.equal(head.type,'game');assert.equal(head.id,'racing');
  assert.deepEqual(head.options,Object.keys(spec.options).sort());
  assert.equal(end.type,'end');assert.equal(end.t,replay.result.length);
  assert.equal(end.winner,replay.result.winner);
  assert.deepEqual(end.scores,replay.result.scores);
  assert.deepEqual(end.log,replay.log);
  assert.equal(transcript.length,replay.ticks_played);
  const control=new Match(spec,7);
  for (const [i,t]of transcript.entries()){
    assert.equal(t.type,'observe');
    assert.equal(t.t,replay.ticks[i].t);
    assert.deepEqual(t.acting,control.acting());
    assert.deepEqual(t.seats,replay.ticks[i].inputs);
    control.step(replay.ticks[i].choices);total++;
  }
}
// A protocol error ends the adapter with exit code 2, as in the other runtimes' adapters.
assert.equal(send([{...hello,protocol:'unsupported'}]).status,2);
assert.equal(send([hello,{type:'start',seed:7},{type:'act',choices:{'9:0':'cruise'}}]).status,2);
// A choice the game does not allow is not a protocol error: the game refuses it, plays on, and the refusal is in
// the log the end message carries. Blank lines between messages are skipped.
{
  const control=new Match(spec,7);
  const first=control.acting().map(i=>i+':0');
  const bad=Object.fromEntries(first.map(seat=>[seat,'absent']));
  const acts=[{type:'act',choices:bad}];
  control.step(bad);
  while(!control.done&&acts.length<1000){
    const choices=Object.fromEntries(control.acting().map(i=>[i+':0',control.allowed(i)[0]]));
    acts.push({type:'act',choices});
    if(control.step(choices))break;
  }
  const raw=[hello,{type:'start',seed:7},...acts].map(x=>JSON.stringify(x)+'\n').join('\n');
  const response=spawnSync(process.execPath,[runner],{input:raw,encoding:'utf8',timeout:15000,windowsHide:true});
  assert.equal(response.status,0,response.stderr);
  const end=JSON.parse(response.stdout.trim().split(/\r?\n/).pop());
  assert.equal(end.type,'end');
  assert.deepEqual(end.log,control.log);
  assert.ok(end.log.some(entry=>JSON.stringify(entry).includes('absent')),'the refused choice is in the log');
}
console.log('Racing adapter verified',matches.length,'mirrored matches,',total,'ticks, two protocol errors, one refused choice played through');
