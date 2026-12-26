import { Match, createBrain, decide, PRESET_IDS, REPLAY_FORMAT } from '../index.mjs';

const byId = id => document.getElementById(id);
const put = (id,text) => { byId(id).textContent = text; };
const percent = x => (100*x).toFixed(1)+'%';
const cap = id => id[0].toUpperCase() + id.slice(1);
const path = byId('circuit'), length = path.getTotalLength();
const reduced = matchMedia('(prefers-reduced-motion: reduce)');
const download = (name,text) => {
  const link = document.createElement('a');
  link.href = URL.createObjectURL(new Blob([text],{type:'application/json'}));
  link.download = name;
  link.click();
  setTimeout(()=>URL.revokeObjectURL(link.href),2000);
};

function position(i,fraction) {
  const s = Math.max(0,Math.min(1,fraction))*length;
  const p = path.getPointAtLength(s);
  const q = path.getPointAtLength((s+1)%length);
  const angle = Math.atan2(q.y-p.y,q.x-p.x);
  const lane = i ? -15 : 15;
  byId('driver'+i).setAttribute('transform','translate('+(p.x-Math.sin(angle)*lane)+' '+(p.y+Math.cos(angle)*lane)+') rotate('+(180*angle/Math.PI)+')');
}
for(const [x,y] of [[20,27],[56,35],[98,22],[30,78],[410,37],[448,59],[475,18],[723,54],[738,90],[720,359],[686,382],[740,400],[64,391],[28,374],[25,328],[203,225],[230,240],[550,213],[583,188]]){
  const tree=document.createElementNS('http://www.w3.org/2000/svg','use');
  tree.setAttribute('href','#tree');tree.setAttribute('x',x);tree.setAttribute('y',y);
  byId('trees').append(tree);
}

export function start(spec,model) {
  const name = id => spec.options[id]?.label ?? 'Wait';
  const button = (text,onClick) => {
    const b=document.createElement('button');
    b.type='button';b.textContent=text;b.addEventListener('click',onClick);
    return b;
  };
  for (const id of PRESET_IDS) byId('profile').add(new Option(cap(id),id));
  byId('profile').value='rival';
  let game,opponent,seed,style,level,frames,receipts,rows,view,timer,animation,round=0;
  const actions = {};
  for (const id of ['push','cruise','defend','overtake','pit']) {
    actions[id]=button(name(id),()=>advance(id));
    byId('moves').append(actions[id]);
  }
  function stop() {
    clearInterval(timer);timer=null;
    put('auto','Auto drive');
  }
  function reset() {
    stop();cancelAnimationFrame(animation);
    seed=Number(byId('seed').value);
    if (!Number.isInteger(seed) || seed<1 || seed>9999999) {
      seed=7;byId('seed').value=seed;put('notice','Use a whole seed from 1 to 9999999. This race uses 7.');
    } else put('notice','');
    style=byId('profile').value;
    level=byId('level').value;
    opponent=createBrain(model,{profile:style,difficulty:level,seed:seed+11,trace:true});
    game=new Match(spec,seed);
    round++;frames=[];receipts=[];rows=[[],[]];view=0;
    draw(false);
  }
  function stopAndSeek(tick) {
    stop();view=Math.max(0,Math.min(tick,frames.length));
    draw(false);
  }
  function draw(animate) {
    const f=frames[view-1];
    const reviewing=view!==frames.length;
    const finished=game.over && !reviewing;
    const state=f?.state ?? [{speed:.5,tyre:1,progress:0},{speed:.5,tyre:1,progress:0}];
    const prior=frames[view-2]?.state;
    const wet=Boolean(f?.shared.wet ?? spec.shared.wet.init);
    const now=view*spec.tick;
    const allowed=reviewing||finished ? [] : game.allowed(0);
    cancelAnimationFrame(animation);
    const timestamp=performance.now();
    function paint(stamp) {
      const x=!animate || reduced.matches ? 1 : Math.max(0,Math.min(1,(stamp-timestamp)/300));
      const blend=x*x*(3-2*x);
      for (let i=0;i<2;i++) {
        const p=prior?.[i].progress??0;
        position(i,p+(state[i].progress-p)*blend);
      }
      if (x<1) animation=requestAnimationFrame(paint);
    }
    paint(timestamp);
    for(let i=0;i<2;i++) put('p'+i,Math.min(100,Math.round(state[i].progress*100))+'%');
    put('time',now+' / '+spec.length+' s');
    put('weather',wet?'Wet':'Dry');
    byId('rainy').setAttribute('opacity',wet?'1':'0');
    const winner=finished ? game.result().winner : null;
    put('clock',finished?(winner===0?'You win':winner===1?'Bot wins':'Draw'):
      !f?'Ready':state[0].progress>state[1].progress?'You lead':
      state[0].progress===state[1].progress?'Level':'Bot leads');
    put('sub',finished?'FINISH':reviewing?'REPLAY':!f?'ONE LAP':'SECOND '+now);
    put('moveTitle',reviewing?'Reviewing the race':finished?'Race complete':'Your next move');
    put('tires','Speed '+Math.round(state[0].speed*100)+'%   /   Tires '+Math.round(state[0].tyre*100)+'%');
    for(const [id,el]of Object.entries(actions)){
      el.disabled=!allowed.includes(id)||!!timer;
      el.title=el.disabled?'Unavailable this turn':name(id);
    }
    byId('auto').disabled=finished||reviewing;
    byId('auto').textContent=timer?'Pause':'Auto drive';
    const last=f?'You chose '+name(f.choices['0:0'])+'. The bot chose '+name(f.choices['1:0'])+'.':'Push for speed or Cruise to preserve your tires.';
    put('hint',reviewing?last+' Select Latest to return.':finished?last+' Restart to race again.':last);
    byId('seek').disabled=!frames.length;
    byId('seek').max=frames.length;
    byId('seek').value=view;
    byId('live').disabled=!reviewing;
    put('frame',view+' / '+frames.length);
    for (const id of ['replay','log']) byId(id).disabled=!game.over;
    const history=receipts.filter(d=>d.tick<view);
    const event=history.at(-1);
    const reasonByMethod={
      top:'Highest adjusted score',weighted_draw:'Seeded draw below the top score',wildcard:'Wildcard among reachable options',
      variety:'Opening variety',counter:'Counter from memory'
    };
    const why = d => d.receipt.kind==='forced'?'Previous move became illegal':
      d.receipt.kind==='switch'?'Switched for a better score':reasonByMethod[d.selection]??'No legal move';
    put('stamp',event?'At '+event.t+' s':'Start');
    put('choice',event?name(event.receipt.option)+' · '+cap(style):cap(style)+' opponent');
    put('reason',event?why(event)+'. '+cap(event.receipt.text):'Choose your first move. When the bot changes plan, its reason and scores will appear here.');
    const tbody=byId('scores');tbody.replaceChildren();
    if(event){
      const rec=event.receipt;
      for (const id of Object.keys(rec.raw??{}).sort((a,b)=>rec.utility[b]-rec.utility[a])){
        const tr=document.createElement('tr');
        if (id===rec.option)tr.className='highlight';
        for(const value of [(id===rec.option?'✓ ':'')+name(id),percent(rec.raw[id]),percent(rec.utility[id])]){
          const td=document.createElement('td');td.textContent=value;tr.append(td);
        }
        tbody.append(tr);
      }
    }
    put('count',receipts.length+' decision'+(receipts.length===1?'':'s'));
    const list=byId('events');list.replaceChildren();
    for (const q of receipts.slice().reverse()){
      const b=button(q.t+' s · '+name(q.receipt.option),()=>stopAndSeek(q.tick+1));
      const tag=document.createElement('span');tag.textContent=cap(q.receipt.kind);b.append(tag);
      if(q===event)b.setAttribute('aria-current','true');
      list.append(b);
    }
  }
  function advance(explicit=null) {
    if (game.over || view!==frames.length) return;
    const allowed=game.allowed(0);
    if (explicit && !allowed.includes(explicit)) return;
    const prefer=game.shared.wet?['cruise','defend','overtake','pit','push']:['push','overtake','defend','cruise','pit'];
    const mine=explicit??prefer.find(id=>allowed.includes(id));
    const now=game.t;
    const inputs={
      '0:0':{features:game.observe(0),allowed},
      '1:0':{features:game.observe(1),allowed:game.allowed(1)}
    };
    const turn=decide(opponent,inputs['1:0'].features,now,inputs['1:0'].allowed);
    const choices={};
    if (mine)choices['0:0']=mine;
    if (turn.action && inputs['1:0'].allowed.includes(turn.action))choices['1:0']=turn.action;
    if(turn.receipt)receipts.push({tick:view,t:now,seat:'1:0',receipt:turn.receipt,selection:turn.selection,
      check:turn.check,features:inputs['1:0'].features,allowed:inputs['1:0'].allowed,unscored:[]});
    const before=game.log.length;
    game.step(choices);
    const fizzled=game.log.slice(before).filter(x=>x.fizzled).map(x=>x.fizzled);
    for (const i of [0,1]) {
      const key=i+':0';
      if(choices[key]&&!fizzled.includes(key))rows[i].push({t:now,option:choices[key],x:{...inputs[key].features,bias:1}});
    }
    frames.push({tick:view,t:now,inputs,choices,fizzled,state:game.side.map(x=>({...x})),shared:{...game.shared}});
    view=frames.length;
    if (game.over)stop();
    draw(true);
  }
  byId('auto').onclick=()=>{
    if (timer) {stop();draw(false);return;}
    timer=setInterval(()=>advance(),455);advance();
  };
  byId('seek').oninput=e=>stopAndSeek(Number(e.target.value));
  byId('live').onclick=()=>stopAndSeek(frames.length);
  for (const id of ['level','profile','seed'])byId(id).onchange=reset;
  byId('reset').onclick=reset;
  function buildReplay(){
    const agents=[0,1].map(i=>{
      const seat=i+':0',history=[],usage={};let reversals=0,bounced=0;
      for (const frame of frames){
        if(frame.fizzled.includes(seat))bounced++;
        const choice=frame.choices[seat];if(!choice)continue;
        usage[choice]=1+(usage[choice]??0);
        if(choice!==history.at(-1)){if(choice===history.at(-2))reversals++;history.push(choice);}
      }
      return {seat,switches:Math.max(0,history.length-1),reversals,usage,
        ticks_with_choice:Object.values(usage).reduce((a,b)=>a+b,0),fizzled:bounced};
    });
    return {format:REPLAY_FORMAT,game:{id:spec.id,name:spec.name},seed,sides:2,agents_per_side:1,
      ticks_played:frames.length,result:game.result(),agents,log:game.log,ticks:frames,decisions:receipts};
  }
  byId('replay').onclick=()=>{
    if (game.over) download('race-replay.json',JSON.stringify(buildReplay(),null,2)+'\n');
  };
  const session=crypto.randomUUID?.() ?? String(Date.now());
  byId('log').onclick=()=>{
    if (!game.over)return;
    const winner=game.result().winner;
    const log={match:'race-'+seed+'-'+session+'-'+round,winner:winner==null?null:'seat'+winner,
      length:game.t,sides:rows.map((moves,i)=>({team:'seat'+i,rows:moves})),tags:{pair:'race-'+seed}};
    download('race-log.jsonl',JSON.stringify(log)+'\n');
  };
  reset();
}

async function main(){
  async function json(name){
    const response=await fetch(new URL('../starters/'+name+'.json',import.meta.url));
    if (!response.ok)throw new Error('Missing '+name);
    return response.json();
  }
  const [spec,model]=await Promise.all([json('racing'),json('models/racing')]);
  start(spec,model);
}
main().catch(e=>{put('notice','Open with node serve.mjs from the JavaScript folder. '+e.message);});
