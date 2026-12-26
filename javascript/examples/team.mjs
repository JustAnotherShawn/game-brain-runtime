// Build a small three-role squad. Inputs, model assignment and resources belong to your game.
import {readFileSync} from 'node:fs';
import {loadRoster, Memory} from '../index.mjs';
const model=JSON.parse(readFileSync(new URL('../starters/models/strategy.json',import.meta.url)));
const player=new Memory();
player.remember({rushed:.9});
const roster={
  format:'jac-game-roster/1',id:'squad',seed:8,budget:2,
  slots:[
    {slot:'general',model:{model:'lead',version:1},profile:{preset:'general'}},
    {slot:'guard',model:{model:'shared',version:1},profile:{preset:'rival'},memory:'visitor'},
    {slot:'scout',model:{model:'shared',version:1},profile:{preset:'aggressor'}}
  ],
  groups:[{group:'orders',commander:'general',members:['guard','scout'],
    directives:{armor:{guard:{prefer:{turtle:1}},scout:{prefer:{rush:1}}}}}],
  resources:{gold:{per_step:10}}
};
const files={models:{'lead-v1':model,'shared-v1':model},memories:{visitor:player.to_dict()}};
const team=await loadRoster(roster,files);
const observations={
  general:{features:{army_share:.6},allowed:['armor']},
  guard:{features:{army_share:.4},allowed:['balanced','turtle']},
  scout:{features:{army_share:.5},allowed:['rush','armor']}
};
const requests=[{slot:'guard',resource:'gold',amount:6},{slot:'scout',resource:'gold',amount:6}];
console.log(JSON.stringify(team.step(0,observations,requests)));
const save=JSON.parse(JSON.stringify(team.state()));
const restored=await loadRoster(roster,files);
restored.restore(save);
const resumed=restored.step(10,observations,requests);
if(JSON.stringify(resumed)!==JSON.stringify(team.step(10,observations,requests)))throw Error('State mismatch');
console.log(JSON.stringify(resumed));
