import assert from 'node:assert/strict';
import {test} from 'node:test';
import {renderCenterReport,telegramPages} from '../src/telegramCenterReports.ts';
import {createCentralTelegramServer} from '../ops/universal-tournament/telegram/centerServer.ts';
const uid='11111111-1111-1111-1111-111111111111',event='22222222-2222-2222-2222-222222222222';
const spec={kind:'champion',options:[{id:'E1',label:'Player One',platoId:'One_1'},{id:'E2',label:'Player Two',platoId:'Two_2'}]};
const q=(status='published',extra={})=>({title:'قهرمان',status,is_open:true,closes_at:'2030-01-01T16:30:00Z',spec,...extra});
const settings={points:{winner:0,score:0,champion:1,custom:0},prizes:[{rank:1,amount:50,unit:'پیپ'}],conditions:'',showLeaderboard:false};
test('published predictions contain actual name, Plato ID, deadline and prizes, not drafts',()=>{
 const report=renderCenterReport('predictions',event,{title:'Football'},{questions:[q(),q('draft',{title:'PRIVATE DRAFT'})],reward:{settings}}).join('\n');
 assert.match(report,/Player One.*One_1/);assert.match(report,/Player Two.*Two_2/);assert.match(report,/۵۰ پیپ/);assert.match(report,/مهلت/);assert.doesNotMatch(report,/PRIVATE DRAFT/);assert.match(report,/platoland\.ir\/universal-prediction/);
});
test('results protect hidden leaderboard and never announce prize delivery',()=>{
 const reward={settings,standings:{resolved:1,total:1,final:true,rows:[{rank:1,name:'PRIVATE',platoId:'PRIVATE_ID',points:1,tied:false}]}};
 const questions=[q('closed',{is_open:false,official_answer:'E1'}),q('draft',{is_open:false,official_answer:'E2',title:'PRIVATE DRAFT'})];
 const hidden=renderCenterReport('prediction_results',event,{title:'Football'},{questions,reward}).join('\n');
 assert.match(hidden,/Player One/);assert.doesNotMatch(hidden,/PRIVATE/);
 reward.settings={...settings,showLeaderboard:true};
 assert.match(renderCenterReport('prediction_results',event,{title:'Football'},{questions,reward}).join('\n'),/PRIVATE_ID/);
});
test('active IDs are case-insensitively deduplicated; no unrelated input',()=>{
 const report=renderCenterReport('active_ids','1405-10-01',{reportCount:2,date:'1405-10-01',ids:['ABC','abc','def','bad value']}).join('\n');
 assert.match(report,/منحصربه‌فرد: ۲/);assert.doesNotMatch(report,/bad value|• abc/);
});
test('registration uses details; club excludes actual cost; only same-origin public image links',()=>{
 assert.match(renderCenterReport('registration',event,{title:'Cup',capacity:32,prize:'۱۰ کا',registrationOpen:true}).join('\n'),/۱۰ کا/);
 assert.doesNotMatch(renderCenterReport('club_rewards','',{rewards:[{name:'Prize',points:50,unit_cost:123456}]}).join('\n'),/123456/);
 assert.doesNotMatch(renderCenterReport('news',event,{title:'News',body:'Text',image:'https://elsewhere.example/private'}).join('\n'),/elsewhere/);
});
test('long reports paginate within transport limits including emoji',()=>{
 const pages=telegramPages('Test',['😀'.repeat(9000),'x'.repeat(5000)],'https://platoland.ir/');
 assert.ok(pages.length>5);for(const p of pages){assert.ok(p.length<3900);assert.match(p,/platoland\.ir/);assert.doesNotMatch(p,/[\ud800-\udbff](?![\udc00-\udfff])/u)}
});
function fixture({owner=true,identity=uid,fail=false}={}){
 const rows=[];let title='Cup',sent=0;
 const connect=async()=>({release(){},async query(sql,args=[]){
   if(sql.includes('private.has_role'))return {rows:[{owner}]};
   if(sql.includes('telegram_center_source'))return {rows:[{source:{title,registrationOpen:true}}]};
   if(sql.includes('insert into private.telegram_center_delivery')){
    if(rows.some(r=>r.digest===args[2]&&r.part===args[3]&&r.destination===args[4]))return {rows:[],rowCount:0};
    rows.push({digest:args[2],part:args[3],destination:args[4],state:'reserved'});return {rows:[],rowCount:1};
   }
   if(sql.includes('update private.telegram_center_delivery')){rows.find(r=>r.digest===args[2]&&r.part===args[3]&&r.destination===args[4]).state=args[5];return {rows:[],rowCount:1}}
   if(sql.includes('select digest'))return {rows};
   return {rows:[]};
 }});
 const handler=createCentralTelegramServer(connect,()=>({auth:{getUser:async()=>({data:{user:identity?{id:identity}:null},error:null})}}),undefined,{destinations:['main_channel','test_group'],send:async()=>{sent++;if(fail)throw Error('uncertain')}});
 const call=(body)=>handler(new Request('https://platoland.ir/api/tournament-announcements?center=registration&selector='+event,body?{method:'POST',body:JSON.stringify(body)}:undefined));
 return {call,rows,get sent(){return sent},change(){title='Changed'}};
}
test('unauthenticated and non-owner cannot preview or send',async()=>{
 assert.equal((await fixture({identity:null}).call()).status,401);
 assert.equal((await fixture({owner:false}).call()).status,403);
});
test('explicit confirmation, digest check, destination allowlist and duplicate reservation',async()=>{
 const f=fixture(),p=await (await f.call()).json();const command={kind:'send',confirmed:true,part:0,destination:'main_channel',key:p.key};
 assert.equal((await f.call({...command,confirmed:false})).status,400);
 assert.equal((await f.call({...command,destination:'unknown'})).status,400);
 assert.equal((await f.call(command)).status,200);
 assert.equal((await f.call(command)).status,409);
 assert.equal(f.sent,1);
 assert.equal((await f.call({...command,destination:'test_group'})).status,200);
 assert.equal(f.sent,2);
 const changed=fixture();const old=await (await changed.call()).json();changed.change();
 assert.equal((await changed.call({...command,key:old.key})).status,409);
 assert.equal(changed.sent,0);
});
test('ambiguous delivery remains blocked, no retry',async()=>{
 const f=fixture({fail:true}),p=await (await f.call()).json();
 const command={kind:'send',confirmed:true,part:0,destination:'main_channel',key:p.key};
 assert.equal((await f.call(command)).status,502);assert.equal(f.rows[0].state,'unconfirmed');
 assert.equal((await f.call(command)).status,409);assert.equal(f.sent,1);
});

import {clubSelector,validClubSelector,presetRange,iranToday,clubLines} from '../src/telegramCenterClub.ts';
test('Tehran day, Jalali month, Saturday week and bounded canonical selectors',()=>{
 assert.equal(iranToday(new Date('2026-12-27T21:00:00Z')),'2026-12-28');
 assert.deepEqual(presetRange('week','2026-12-28'),['2026-12-26','2026-12-28']);
 assert.deepEqual(presetRange('month','2026-12-28'),['2026-12-22','2026-12-28']);
 assert.equal(clubSelector('2026-12-27','2026-12-27',2047,true,'2026-12-28'),'2026-12-27:2026-12-27:2047:1');
 for(const bad of ['2026-02-30:2026-03-01:1:0','2026-12-28:2026-12-27:1:0','2026-01-01:2026-12-28:1:0','2026-12-27:2026-12-28:01:0','2026-12-27:2026-12-29:1:0','2026-12-27:2026-12-28:2048:0'])assert.equal(validClubSelector(bad,'2026-12-28'),false);
});
test('combined report distinguishes event and posting; no arbitrary identity or private fields',()=>{
 const s={start:'2026-12-27',end:'2026-12-27',mask:1025,detail:true,asOfToday:false,activity:{players:3,events:3,points:30},posting:[{kind:'daily_activity',count:1,players:1,points:10}],points:[],challenges:[],competitions:[],members:{},referrals:{},scan:{},ranking:[],bingo:{},rewards:[],fulfillment:{},private:'SECRET'};
 const text=clubLines(s).join('\n');
 assert.match(text,/۳۰/);assert.match(text,/تاریخ واقعی ثبت/);assert.doesNotMatch(text,/SECRET|جوایز قابل دریافت/);
 assert.equal(renderCenterReport('club_report','',{club:s}).length,1);
});
test('canonical event filter only applies to relevant block and contributes to selector',()=>{
 const f='c'+'a'.repeat(32),today='2026-12-28';
 assert.ok(validClubSelector(clubSelector('2026-12-27','2026-12-27',4,true,today,f),today));
 assert.equal(clubSelector('2026-12-27','2026-12-27',8,true,today,f),'');
});

 test('closed ballot report displays choices and evaluation, never open or draft votes',()=>{
 const closed=q('closed',{id:'closed',is_open:false,official_answer:'E1'}); const open=q('published',{id:'open'}); const draft=q('draft',{id:'draft',is_open:false});
 const ballot=(questionId,name,answer)=>({questionId,name,platoId:name,answer});
 const p={questions:[closed,open,draft],closedBallots:[ballot('closed','RealOne','E1'),ballot('closed','RealTwo','E2'),ballot('open','SecretOpen','E1'),ballot('draft','SecretDraft','E2')]};
 const report=renderCenterReport('prediction_ballots',event,{title:'Football'},p).join('\n');
 assert.match(report,/RealOne.*Player One.*صحیح/); assert.match(report,/RealTwo.*Player Two.*نادرست/); assert.doesNotMatch(report,/SecretOpen|SecretDraft/);
 closed.official_answer=undefined; assert.match(renderCenterReport('prediction_ballots',event,{title:'Football'},p).join('\n'),/در انتظار نتیجه رسمی/);
 assert.deepEqual(renderCenterReport('prediction_ballots',event,{title:'Football'},{questions:[open,draft],closedBallots:p.closedBallots}),[]);
 });

test('closed custom ballot uses owner-authorized key',()=>{
 const custom=q('closed',{id:'custom',is_open:false,spec:{kind:'custom',options:[{id:'one',label:'Option One'},{id:'two',label:'Option Two'}]}});
 const report=renderCenterReport('prediction_ballots',event,{title:'Cup'},{questions:[custom],closedBallots:[{questionId:'custom',name:'Player',platoId:'Player',answer:'one',officialAnswer:'two'}]}).join('\n');
 assert.match(report,/Player.*Option One.*نادرست/);
});
