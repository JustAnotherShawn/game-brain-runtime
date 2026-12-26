// node examples/use-model.mjs game-brain-model.json observations.json rival
// No file arguments uses the included Racing model and four observations.
import {readFileSync} from 'node:fs';
import {createBrain, decide, Memory} from '../index.mjs';

const read = file => JSON.parse(readFileSync(file,'utf8').replace(/^\uFEFF/,''));
const source = read(process.argv[2] ?? new URL('../starters/models/racing.json',import.meta.url));
const model = source.model ?? source;
const steps = process.argv[3] ? read(process.argv[3]) : process.argv[2] ?
  [{t:0,features:{},allowed:Object.keys(model.options)}] : [
    {t:0,features:{speed:.8,gap:.1,leading:1,tyre:.65,wet:0,time:.4},allowed:['push','cruise','defend']},
    {t:1,features:{speed:.8,gap:.1,leading:1,tyre:.65,wet:1,time:.4},allowed:[]},
    {t:2,features:{speed:.7,gap:.08,leading:1,tyre:.6,wet:1,time:.45},allowed:['cruise']},
    {t:8,features:{speed:.5,gap:.04,leading:1,tyre:.5,wet:0,time:.62},allowed:['push','cruise','defend']}
  ];
const memory = new Memory();
const profile = process.argv[4] ?? 'rival';
const brain = createBrain(source,{profile,difficulty:'hard',seed:7,memory});
if (!Array.isArray(steps)) throw new TypeError('Supply a JSON array of observations.');
let last = -Infinity;
for (const {t,features,allowed=null,can_switch=true} of steps) {
  if (!Number.isFinite(t)||t<last) throw new RangeError('Use times in order.');
  last=t;
  const result=decide(brain,features,t,allowed,can_switch);
  console.log(JSON.stringify({t,scores:brain.score(features,allowed),...result}));
}
