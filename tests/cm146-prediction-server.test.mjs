import test from 'node:test';
import assert from 'node:assert/strict';
import {createPredictionServer} from '../ops/universal-tournament/p07/predictionServer.ts';
const id='00000000-0000-0000-0000-000000000001',owner='00000000-0000-0000-0000-000000000002',player='00000000-0000-0000-0000-000000000003';
const future=new Date(Date.now()+3600_000).toISOString();
const a={publicId:'E1',displayName:'Alpha',platoId:'Alpha_ID'},b={publicId:'E2',displayName:'Beta',platoId:'Beta_ID'};
const rules={schema_version:1,rules_revision:1,game_code:'football',format:'groups_knockout',capacity_unit:'players',seeding:'random',
 group:{score:{min:0,max:3,winner_min:3,loser_max:2,allow_draw:false,winner_method:'score',no_show:'manual_review'},size:2,legs:1,qualifiers:1,points:{win:3,draw:0,loss:0},tie_breakers:['score_difference'],unresolved_tie:'hold'},
 knockout:{third_place:false,allow_bye:true,score:{min:0,max:3,winner_min:3,loser_max:2,allow_draw:false,winner_method:'score',no_show:'manual_review'},stage_scores:{}}};
const event={id,title:'Football',status:'ongoing',archived:false,public_bracket:true,locked:true,starts_at:future,rules};
const g={id:'g1',tournament_id:id,groupId:'G1',round:1,player_one_id:'p1',player_two_id:'p2',scheduled_at:future,player_one_score:null,player_two_score:null,winner_id:null,status:'scheduled',revision:0};
const doc={id,title:'Football',format:'groups_knockout',team:false,status:'ongoing',archived:false,revision:1,gameCode:'football',
 groups:[{id:'G1',entrants:[a,b]}],groupMatches:[{matchId:g.id,stage:'group',groupId:'G1',status:'scheduled',scheduledAt:future,slots:[{kind:'entrant',entrant:a},{kind:'entrant',entrant:b}]}]};
let actor,qs=[],answers=[],before,reward=null;
const connect=async()=>({release(){},async query(sql,v=[]){let rows=[];
 if(sql==='begin'){before=structuredClone(qs);actor=undefined;}
 else if(sql==='rollback')qs=before;
 else if(sql==='commit'){}
 else if(sql.includes('set_config'))actor=v[0];
 else if(sql.includes('private.has_role'))rows=[{owner:actor===owner}];
 else if(sql.includes('from private.p08_prediction_event'))rows=[{id,status:event.status}];
 else if(sql.includes('from private.p08_read_publication'))rows=[{document:doc}];
 else if(sql.includes('from public.tournaments t join private.p02_registration_config'))rows=[event];
 else if(sql.includes('from public.registrations r'))rows=[{id:'r1',player_id:'p1',display_name:'Alpha'},{id:'r2',player_id:'p2',display_name:'Beta'}];
 else if(sql.includes('from private.p03_group_stage'))rows=[{groups:[{id:'G1',entrants:[{...a,playerId:'p1'},{...b,playerId:'p2'}]}],revision:1,finalized:false}];
 else if(sql.includes('from public.matches m'))rows=[g];
 else if(sql.includes('from private.p03_group_audit')||sql.includes('from public.tournament_knockout_draws'))rows=[];
 else if(sql.includes('select settings,revision from private.p07_prediction_rewards'))rows=reward&&(actor===owner||qs.some(q=>q.status!=='draft'))?[reward]:[];
 else if(sql.includes('select exists(select from private.p07_question'))rows=[{locked:qs.some(q=>q.status!=='draft')}];
 else if(sql.includes('insert into private.p07_prediction_rewards')){reward={settings:JSON.parse(v[1]),revision:1};rows=[{revision:1}]}
 else if(sql.includes('update private.p07_prediction_rewards')){if(reward?.revision===v[3]){reward={settings:JSON.parse(v[1]),revision:reward.revision+1};rows=[{revision:reward.revision}]}}
 else if(sql.includes('private.p07_prediction_standings'))rows=[{ranking:{resolved:0,total:qs.filter(q=>q.status!=='draft').length,rows:[]}}];
 else if(sql.includes('left join private.p07_answer'))rows=qs.filter(q=>v[1]||q.status!=='draft').map(q=>({...q,is_open:q.status==='published'&&(!q.opens_at||Date.parse(q.opens_at)<=Date.now())&&Date.parse(q.closes_at)>Date.now(),is_scheduled:q.status==='published'&&q.opens_at&&Date.parse(q.opens_at)>Date.now(),own_answer:null}));
 else if(sql.includes('select * from private.p07_question where tournament_id'))rows=qs;
 else if(sql.includes('select * from private.p07_question where id='))rows=qs.filter(q=>q.id===v[0]);
 else if(sql.includes('insert into private.p07_question')){assert.equal(v.length,5,'production INSERT has no status grant');const q={id:'00000000-0000-0000-0000-'+String(100+qs.length).padStart(12,'0'),title:v[1],closes_at:v[2],spec:JSON.parse(v[3]),status:'draft',opens_at:v[4]??null};qs.push(q);rows=[q]}
 else if(sql.includes('update private.p07_question set opens_at=')){const q=qs.find(q=>q.id===v[0]&&q.status==='draft');if(q){q.opens_at=v[1];q.closes_at=v[2];rows=[q]}}
 else if(sql.includes("update private.p07_question set status='published'")){const q=qs.find(q=>q.id===v[0]);q.status='published';rows=[q]}
 else if(sql.includes('private.p08_prediction_open'))rows=[{allowed:true}];
 else if(sql.includes('insert into private.p07_answer')){answers.push(JSON.parse(v[2]));rows=[{question_id:v[0]}]}
 else throw Error('Unexpected '+sql);
 return {rows,rowCount:rows.length};
}});
const server=createPredictionServer(connect,req=>({auth:{getUser:async()=>({data:{user:req.headers.get('x-actor')?{id:req.headers.get('x-actor')}:null},error:null})}}),true);
function req(admin,actor,body){return new Request('https://fixture.invalid/api/universal-prediction'+(admin?'-admin':'')+'?id='+id,{method:body?'POST':'GET',headers:actor?{'x-actor':actor}:{},...(body?{body:JSON.stringify(body)}:{})})}
test('real prediction handler: owner suggested plan only, atomic save/publish, stale key, no duplicate, player score validation',async()=>{
 assert.equal((await server(req(true,player))).status,403);
 const p=await(await server(req(true,owner))).json();
 assert.equal(p.plan.items.length,3,JSON.stringify(p));assert.equal(qs.length,0);
 assert.equal((await server(req(true,owner,{kind:'publish-plan',key:'stale'}))).status,409);
 assert.equal(qs.length,0);
 const save=await server(req(true,owner,{kind:'save-plan',key:p.plan.key}));
 assert.equal(save.status,200,await save.clone().text());assert.equal(qs.length,3);
 assert.equal((await(await server(req(false,null))).json()).questions.length,0);
 const fresh=await(await server(req(true,owner))).json();
 assert.equal(fresh.plan.items.length,0);assert.equal(fresh.plan.drafts.length,3);
 const publish=await server(req(true,owner,{kind:'publish-plan',key:fresh.plan.key}));
 assert.equal(publish.status,200,await publish.clone().text());
 assert.equal((await publish.json()).published,3);
 assert.equal((await server(req(true,owner,{kind:'publish-plan',key:fresh.plan.key}))).status,409);
 assert.equal(qs.length,3);
 const score=qs.find(q=>q.spec.kind==='score');
 assert.equal((await server(req(false,player,{kind:'answer',question:score.id,answer:[3,3]}))).status,409);
 assert.equal((await server(req(false,player,{kind:'answer',question:score.id,answer:[3,1]}))).status,200);
 assert.equal(answers.length,1);
});

test('direct batch publication respects draft-only INSERT and existing publish UPDATE',async()=>{
 qs=[];answers=[];
 const plan=(await(await server(req(true,owner))).json()).plan;
 const result=await server(req(true,owner,{kind:'publish-plan',key:plan.key}));
 assert.equal(result.status,200,await result.clone().text());
 assert.equal((await result.json()).published,3);
 assert.equal(qs.filter(q=>q.status==='published').length,3);
});

test('owner cutoff preview is read-only, strict, bound to key; exact and winner share cutoff; canonical champion IDs',async()=>{
 qs=[];answers=[];
 const original=(await(await server(req(true,owner))).json()).plan;
 assert.deepEqual(original.items.find(i=>i.type==='champion').spec.options.map(o=>o.platoId),['Alpha_ID','Beta_ID']);
 const close=new Date(Date.now()+1800_000).toISOString();
 const overrides=[{key:'champion',close},{key:'group|'+g.id,close}];
 assert.equal((await server(req(true,player,{kind:'preview-plan',overrides}))).status,403);
 for(const invalid of [[{key:'champion',close:new Date(Date.now()-1000).toISOString()}],[{key:'group|'+g.id,close:new Date(Date.parse(future)+1000).toISOString()}],[{key:'bad',close}],[{key:'champion',close},{key:'champion',close}]]){
   assert.ok([400,409].includes((await server(req(true,owner,{kind:'preview-plan',overrides:invalid}))).status));
 }
 const result=await server(req(true,owner,{kind:'preview-plan',overrides}));
 assert.equal(result.status,200,await result.clone().text());
 const {plan}=await result.json();
 assert.equal(qs.length,0);assert.notEqual(plan.key,original.key);
 assert.ok(plan.items.every(i=>i.close===close&&i.latestClose===(i.type==='champion'?null:future)));
 assert.equal((await server(req(true,owner,{kind:'publish-plan',key:plan.key}))).status,409);
 assert.equal(qs.length,0);
 const save=await server(req(true,owner,{kind:'save-plan',key:plan.key,overrides:plan.overrides}));
 assert.equal(save.status,200,await save.clone().text());
 assert.ok(qs.every(q=>q.closes_at===close&&q.status==='draft'));
 const fresh=(await(await server(req(true,owner))).json()).plan;
 assert.equal(fresh.items.length,0);
 assert.equal((await server(req(true,owner,{kind:'publish-plan',key:fresh.key}))).status,200);
 assert.ok(qs.every(q=>q.closes_at===close&&q.status==='published'));
});

test('CM149: scoped save persists both timestamps; reopening and modifying a draft; scheduled response rejected',async()=>{
 qs=[];answers=[];
 const open=new Date(Date.now()+900_000).toISOString(),close=new Date(Date.now()+1800_000).toISOString();
 const overrides=[{key:'champion',open,close}];
 const preview=await server(req(true,owner,{kind:'preview-plan',overrides}));
 assert.equal(preview.status,200,await preview.clone().text());
 const {plan}=await preview.json();
 const saved=await server(req(true,owner,{kind:'save-window',key:plan.key,overrides}));
 assert.equal(saved.status,200,await saved.clone().text());
 assert.equal(qs.length,1);assert.equal(qs[0].opens_at,open);assert.equal(qs[0].closes_at,close);
 const refreshed=(await(await server(req(true,owner))).json()).plan;
 assert.equal(refreshed.editable.find(i=>i.type==='champion').open,open);
 const invalid=await server(req(true,owner,{kind:'preview-plan',overrides:[{key:'champion',open:close,close}]}));
 assert.equal(invalid.status,400);
 const adjusted=[{key:'champion',open:null,close}];
 const edited=(await(await server(req(true,owner,{kind:'preview-plan',overrides:adjusted}))).json()).plan;
 assert.equal((await server(req(true,owner,{kind:'save-window',key:edited.key,overrides:adjusted}))).status,200);
 assert.equal(qs.length,1);assert.equal(qs[0].opens_at,null);
 const q=qs[0];
 assert.equal((await server(req(true,owner,{kind:'update-window',question:q.id,open,close}))).status,200);
 assert.equal((await server(req(true,owner,{kind:'publish',question:q.id}))).status,200);
 const publicState=await(await server(req(false,player))).json();
 assert.equal(publicState.questions[0].is_scheduled,true);assert.equal(publicState.questions[0].is_open,false);
 assert.equal((await server(req(false,player,{kind:'answer',question:q.id,answer:'E1'}))).status,409);
 assert.equal((await server(req(true,owner,{kind:'update-window',question:q.id,open:null,close}))).status,409);
});

test('CM150 owner saves independent prize rules, revision protected, unpublished private, immutable after publication',async()=>{
 qs=[];answers=[];reward=null;
 const settings={points:{winner:2,score:5,champion:10,custom:1},overrides:[{matchKey:'group|'+g.id,winner:3,score:7}],prizes:[{rank:1,amount:5000,unit:'آیتم پلاتو'},{rank:2,amount:2000,unit:'آیتم پلاتو'}],minCorrectPercent:50,tiePolicy:'hold',conditions:'test',showLeaderboard:false};
 const body={kind:'save-reward-settings',settings,revision:0};
 assert.equal((await server(req(true,player,body))).status,403);
 assert.equal((await server(req(true,owner,{...body,settings:{...settings,overrides:[{matchKey:'unknown',winner:2,score:3}]}}))).status,400);
 assert.equal((await server(req(true,owner,{...body,settings:{...settings,prizes:[settings.prizes[0],settings.prizes[0]]}}))).status,400);
 assert.equal((await server(req(true,owner,body))).status,200);
 const saved=(await(await server(req(true,owner))).json()).reward;
 assert.deepEqual(saved.settings,settings);assert.equal(saved.revision,1);
 assert.equal((await(await server(req(false,null))).json()).reward.settings,null);
 assert.equal((await server(req(true,owner,body))).status,409);
 const next={...settings,points:{...settings.points,winner:4}};
 assert.equal((await server(req(true,owner,{...body,settings:next,revision:1}))).status,200);
 const plan=(await(await server(req(true,owner))).json()).plan;
 assert.equal((await server(req(true,owner,{kind:'publish-plan',key:plan.key}))).status,200);
 const shown=(await(await server(req(false,null))).json()).reward;
 assert.deepEqual(shown.settings,next);assert.equal(shown.locked,true);
 assert.equal((await server(req(true,owner,{...body,revision:2}))).status,409);
});

test('CM151: champion scope permits later than kickoff, persists after kickoff, and cannot bypass final or match deadline',async()=>{
 qs=[];answers=[];reward=null;
 const later=new Date(Date.parse(future)+48*3600_000).toISOString();
 const finalAt=new Date(Date.parse(later)+3600_000).toISOString();
 const before=new Date(Date.now()-1000).toISOString();
 const finalMatch={matchId:'F',stage:'final',slots:[{kind:'entrant',entrant:a},{kind:'entrant',entrant:b}],status:'scheduled',scheduledAt:finalAt};
 try{
  const open=new Date(Date.now()+60_000).toISOString();
  const overrides=[{key:'champion',open,close:later}];
  const p=await server(req(true,owner,{kind:'preview-plan',overrides}));
  assert.equal(p.status,200,await p.clone().text());
  const {plan}=await p.json();
  assert.equal((await server(req(true,owner,{kind:'save-window',key:plan.key,overrides}))).status,200);
  assert.equal(qs[0].closes_at,later);assert.equal(qs[0].opens_at,open);
  event.starts_at=before;
  const refreshed=(await(await server(req(true,owner))).json()).plan;
  assert.equal(refreshed.editable.find(i=>i.type==='champion').close,later);
  assert.equal(refreshed.editable.find(i=>i.type==='champion').latestClose,null);
  assert.equal((await server(req(true,owner,{kind:'preview-plan',overrides:[{key:'group|'+g.id,open:null,close:later}]}))).status,400);
  doc.knockoutMatches=[finalMatch];
  const bounded=(await(await server(req(true,owner))).json()).plan;
  assert.equal(bounded.editable.find(i=>i.type==='champion').latestClose,finalAt);
  const tooLate=[{key:'champion',open:null,close:new Date(Date.parse(finalAt)+1000).toISOString()}];
  assert.equal((await server(req(true,owner,{kind:'preview-plan',overrides:tooLate}))).status,400);
  assert.equal((await server(req(true,owner,{kind:'update-window',question:qs[0].id,...tooLate[0]}))).status,400);
  assert.equal((await server(req(true,owner,{kind:'create',type:'champion',title:'late',open:null,close:tooLate[0].close}))).status,400);
  assert.equal((await server(req(true,owner,{kind:'update-window',question:qs[0].id,open:null,close:later}))).status,200);
  assert.equal((await server(req(true,owner,{kind:'publish',question:qs[0].id}))).status,200);
  assert.equal((await server(req(false,player,{kind:'answer',question:qs[0].id,answer:'E1'}))).status,200);
  finalMatch.scheduledAt=before;
  assert.equal((await(await server(req(false,player))).json()).questions[0].is_open,false);
  assert.equal((await server(req(false,player,{kind:'answer',question:qs[0].id,answer:'E2'}))).status,409);
 }finally{event.starts_at=future;delete doc.knockoutMatches;qs=[];answers=[];}
});
test('CM151: no final schedule and kickoff passed requires explicit deadline, not silent publication',async()=>{
 qs=[];answers=[];reward=null;event.starts_at=new Date(Date.now()-1000).toISOString();
 try{
  const plan=(await(await server(req(true,owner))).json()).plan;
  const champ=plan.editable.find(i=>i.type==='champion');
  assert.equal(champ.close,'');assert.equal(champ.latestClose,null);
  assert.ok(!plan.items.some(i=>i.type==='champion'));
  assert.equal((await server(req(true,owner,{kind:'publish-plan',key:plan.key}))).status,200);
  assert.ok(!qs.some(q=>q.spec.kind==='champion'));
  const close=new Date(Date.now()+86400_000).toISOString();
  const overrides=[{key:'champion',open:null,close}];
  const p=(await(await server(req(true,owner,{kind:'preview-plan',overrides}))).json()).plan;
  assert.equal((await server(req(true,owner,{kind:'save-window',key:p.key,overrides}))).status,200);
  assert.equal(qs.find(q=>q.spec.kind==='champion').closes_at,close);
 }finally{event.starts_at=future;qs=[];answers=[];}
});
