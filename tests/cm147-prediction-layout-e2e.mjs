// Real React components, real production CSS, isolated synthetic tournament.
// No production sessions or network writes; fake publish and answer requests.
import assert from 'node:assert/strict';
import {writeFile,rm} from 'node:fs/promises';
import {createServer} from 'vite';
import {chromium,webkit} from 'playwright';
const html='cm147-layout-fixture.html',fixture='src/cm147-layout-fixture.tsx';
const source=String.raw`
import React from 'react';
import {createRoot} from 'react-dom/client';
import './styles.css';
import './admin-dashboard.css';
const params=new URLSearchParams(location.search);
const isPublic=params.has('public');
const single=params.has('single'),resolved=params.has('resolved'),guest=params.has('guest');
const getToken=async()=> guest?'':'synthetic-only';
const id='synthetic-football';
const event={id,title:'لیگ فوتبال مصنوعی',status:'published'};
const deadline='2027-01-02T17:30:00Z';
const roster=Array.from({length:32},(_,i)=>({publicId:'entrant-'+i,displayName:i%2?'بازیکن نمونه '+i:'Long_Mixed_Direction_Player_'+i,platoId:'player_'+i}));
const groups=Array.from({length:8},(_,i)=>({id:'G'+(i+1),entrants:roster.slice(i*4,i*4+4)}));
const groupMatches=groups.flatMap(g=>g.entrants.flatMap((first,i)=>g.entrants.slice(i+1).map(second=>({matchId:g.id+'-'+first.publicId+'-'+second.publicId,stage:'group',groupId:g.id,scheduledAt:deadline,status:'scheduled',slots:[{kind:'entrant',entrant:first},{kind:'entrant',entrant:second}]}))));
const knockoutMatches=Array.from({length:16},(_,i)=>({matchId:'future-'+i,stage:i<8?'R16':i<12?'R8':i<14?'R4':i===14?'final':'third_place',slots:[{kind:'unknown'},{kind:'unknown'}]}));
const doc={id,title:event.title,format:'groups_knockout',gameCode:'football',team:false,archived:false,status:'published',revision:1,roster,groups,groupMatches,knockoutMatches};
const question=(m,kind)=>({id:kind+'-'+m.matchId,title:(kind==='winner'?'برندهٔ ':'نتیجهٔ دقیق ')+m.groupId+' · '+m.slots.map(s=>s.entrant.displayName).join(' — '),status:'published',closes_at:deadline,spec:{kind,phase:'group',matchId:m.matchId,options:m.slots.map(s=>({id:s.entrant.publicId,label:s.entrant.displayName,platoId:s.entrant.platoId})),...(kind==='score'?{scoreRule:{min:0,max:3,allow_draw:false,winner_min:3,loser_max:2}}:{})},own_answer:null,is_open:true});
const champ={id:'champion',title:'قهرمان مسابقه',status:'published',closes_at:deadline,spec:{kind:'champion',options:roster.map(e=>({id:e.publicId,label:e.displayName,platoId:e.platoId}))},own_answer:null,is_open:true};
const questions:any[]=single?[{...champ,...(resolved?{own_answer:'entrant-1',official_answer:'entrant-1',is_open:false}:{})}]:[champ,...groupMatches.flatMap(m=>['winner','score'].map(k=>question(m,k)))];
const items=questions.map(q=>({type:q.spec.kind,title:q.title,close:q.closes_at,phase:q.spec.phase,matchId:q.spec.matchId,spec:q.spec,latestClose:q.spec.kind==='champion'?null:q.closes_at}));
const requests=[];(window as any).__cm147Requests=requests;
const savedIds=new Set<string>();
let published=false;
let rewardSettings:any=null;let rewardRevision=0;
let overrides:any[]=[];
const scopeKey=(i:any)=>i.type==='champion'?'champion':i.phase+'|'+i.matchId;
const adjustedPlan=()=>{
 const editable=published?[]:items.map((i,index)=>({...i,open:questions[index].opens_at??null,close:questions[index].closes_at,draftId:savedIds.has(questions[index].id)?questions[index].id:undefined,...overrides.find(o=>o.key===scopeKey(i))}));
 return {key:overrides.length?'adjusted-plan':'synthetic-plan',editable,items:editable.filter(i=>!i.draftId),drafts:[...savedIds],waiting:16,unscheduled:0,expired:0,overrides};
};
const nativeFetch=window.fetch.bind(window);
window.fetch=async (input,init)=>{
 const url=new URL(typeof input==='string'?input:input instanceof URL?input.href:input.url,location.href);
 const endpoint=url.pathname.split('/').pop();
 if(!['adaptive-tournament','universal-prediction-admin','universal-prediction','published-tournaments'].includes(endpoint??'')){
  if(url.origin===location.origin)return nativeFetch(input,init);
  throw Error('External requests forbidden');
 }
 const body=init?.method==='POST'?JSON.parse(String(init.body)):undefined;
 requests.push({endpoint,body,method:init?.method??'GET'});
 const response=(body:any)=>new Response(JSON.stringify(body),{status:200,headers:{'Content-Type':'application/json'}});
 if(endpoint==='adaptive-tournament'){
  if(!url.searchParams.get('id'))return response({events:[event],owner:true,readOnly:false,series:[]});
  return response({event,owner:true,permissions:['registrations'],rules:{format:'groups_knockout',rules_revision:1},registrationOpen:false,rosterLocked:true,publicBracket:true});
 }
 if(endpoint==='published-tournaments')return response(doc);
 if(body?.kind==='save-reward-settings'){rewardSettings=body.settings;rewardRevision++;return response({saved:true,revision:rewardRevision});}
 if(body?.kind==='preview-plan'){overrides=body.overrides;return response({plan:adjustedPlan()});}
 if(body?.kind==='save-window'||body?.kind==='save-plan'){
  let created=0,updated=0;
  for(const [index,q] of questions.entries()){const o=body.overrides?.find(o=>o.key===scopeKey(items[index]));if(body.kind==='save-window'&&!o)continue;if(o){q.opens_at=o.open;q.closes_at=o.close;}if(savedIds.has(q.id))updated++;else{savedIds.add(q.id);created++;}}
  overrides=[];return response({created,updated,published:0});
 }
 if(body?.kind==='publish-plan'){published=true;savedIds.clear();return response({created:97,published:97});}
 if(body?.kind==='answer'){const q=questions.find(q=>q.id===body.question);if(!q)throw Error('Unknown question');q.own_answer=body.answer;return response({ok:true});}
 if(body)throw Error('Unexpected mutation');
 if(isPublic)return response({questions,reward:{settings:{points:single?{winner:0,score:0,champion:1,custom:0}:{winner:2,score:5,champion:10,custom:1},overrides:[],prizes:[{rank:1,amount:single?50:5000,unit:single?"پیپ":"آیتم پلاتو"}],minCorrectPercent:single?0:50,tiePolicy:"hold",conditions:"",showLeaderboard:false},revision:1,locked:true,standings:{resolved:resolved?1:0,total:questions.length,final:resolved,rows:resolved?[{name:'بازیکن نمونه 1',platoId:'player_1',points:1,correct:1,submitted:1,rank:1,eligible:true,tied:false,mine:true}]:[]}}});
 return response({questions:published?questions:questions.filter(q=>savedIds.has(q.id)).map(q=>({...q,status:'draft',is_open:false})),plan:adjustedPlan(),reward:{settings:rewardSettings,revision:rewardRevision,locked:published}});
};
const [{default:AdaptiveTournamentAdmin},{default:UniversalPredictionPage}]=await Promise.all([import('./AdaptiveTournamentAdmin'),import('./UniversalPredictionPage')]);
createRoot(document.getElementById('root')!).render(<div className="app-shell">{isPublic?<UniversalPredictionPage getToken={getToken}/>:<AdaptiveTournamentAdmin getToken={getToken}/>}</div>);
`;
let server;
try{
 await writeFile(html,'<!doctype html><html lang="fa"><meta name="viewport" content="width=device-width, initial-scale=1"><div id="root"></div><script type="module" src="/'+fixture+'"></script></html>',{flag:'wx'});
 await writeFile(fixture,source,{flag:'wx'});
 process.env.VITE_P07_PREDICTIONS='true';process.env.VITE_P08_API_TRANSPORT='supabase';
 process.env.VITE_SUPABASE_URL='https://cm147-synthetic.invalid';process.env.VITE_SUPABASE_PUBLISHABLE_KEY='sb_publishable_cm147_synthetic_only';
 server=await createServer({server:{host:'127.0.0.1',port:4197,strictPort:true}});await server.listen();
 for(const [name,engine] of [['chromium',chromium],['webkit',webkit]]){
  const browser=await engine.launch({headless:true});
  try{
   for(const width of [320,375,390,430,1280]){
    const context=await browser.newContext({viewport:{width,height:844},isMobile:width<500,hasTouch:width<500,deviceScaleFactor:1});
    const page=await context.newPage();
    await context.route('**/*',route=>route.request().url().startsWith('http://127.0.0.1:4197/')?route.continue():route.abort());
    await page.goto('http://127.0.0.1:4197/'+html);
    await page.getByRole('button',{name:'پیش‌بینی‌ها',exact:true}).click();
    const root=page.locator('.p07-predictions');const plan=root.locator('.p07-plan');
    await plan.getByText('۹۷',{exact:true}).waitFor();await plan.getByText('۱۶ بازی در انتظار تعیین حریف').waitFor();
    await plan.getByRole('button',{name:/گروه A/}).click();
    assert.equal(await plan.locator('.p07-suggestion').count(),6);
    assert.equal(await plan.locator('.p07-tabs button').count(),9);
    assert.equal(await plan.locator('.p07-suggestion .p07-player small').count(),12);
    assert.equal(await plan.locator('.p07-suggestion time').count(),6);
    assert.equal(await plan.locator('.p07-window-preview>div').count(),12);
    const fit=async()=>assert.equal(await root.evaluate(el=>{
      const r=el.getBoundingClientRect();
      return el.scrollWidth<=el.clientWidth+1&&[...el.querySelectorAll('.p07-fixture,.p07-tab,.p07-player,.p07-confirm,.p07-manual-form input,.p07-manual-form select')].filter(n=>n.getBoundingClientRect().width>0).every(n=>{const b=n.getBoundingClientRect();return b.left>=r.left-1&&b.right<=r.right+1;});
    }),true);
    await fit();
    const rewards=root.locator('.p07-rewards');
    await rewards.getByLabel('برندهٔ بازی — امتیاز',{exact:true}).fill('2');
    await rewards.getByLabel('نتیجهٔ دقیق — امتیاز',{exact:true}).fill('5');
    await rewards.getByLabel('قهرمان مسابقه — امتیاز',{exact:true}).fill('10');
    await rewards.getByRole('button',{name:'+ افزودن جایزه'}).click();
    await rewards.getByLabel('مقدار جایزه 1').fill('5000');
    await rewards.getByLabel('واحد جایزه 1').fill('آیتم پلاتو');
    await rewards.getByLabel('حداقل درصد پاسخ صحیح').fill('50');
    await rewards.getByRole('button',{name:'ذخیره قوانین و جوایز'}).click();
    await rewards.getByText('قوانین و جوایز این مسابقه ذخیره شد.').waitFor();
    assert.equal(await rewards.getByLabel('مقدار جایزه 1').inputValue(),'5000');
    await fit();
    const checkbox=plan.locator('.p07-confirm input');const box=await checkbox.boundingBox();
    assert.ok(box.width>=16&&box.width<=30&&box.height>=16&&box.height<=30,JSON.stringify(box));
    const label=await plan.locator('.p07-confirm').boundingBox();assert.ok(label.height<110,JSON.stringify(label));
    const publish=plan.getByRole('button',{name:/انتشار ۹۷ پیش‌بینی/});assert.equal(await publish.isEnabled(),false);
    await checkbox.check();assert.equal(await publish.isEnabled(),true);
    await plan.getByRole('button',{name:/گروه H/}).click();assert.equal(await plan.locator('.p07-suggestion').count(),6);
    await plan.getByRole('button',{name:/قهرمان/}).click();assert.equal(await plan.locator('.p07-suggestion').count(),1);
    assert.equal(await plan.locator('.p07-candidate-grid .p07-candidate').count(),8);
    await plan.getByRole('searchbox').fill('player_31');await plan.getByText('player_31',{exact:true}).waitFor();
    await plan.getByRole('searchbox').fill('');
    await plan.getByLabel('اعمال مهلت برای').selectOption('champion');
    await plan.getByRole('button',{name:'تاریخ و ساعت مشخص',exact:true}).click();
    await plan.getByLabel('تاریخ شمسی شروع',{exact:true}).fill('1405/10/12');
    await plan.getByLabel('ساعت شروع',{exact:true}).fill('12:00');
    await plan.getByText('مهلت قهرمان مستقل از شروع مسابقات است.',{exact:false}).waitFor();
    await plan.getByRole('textbox',{name:'تاریخ شمسی مهلت'}).fill('1405/10/13');
    await plan.getByLabel('ساعت مهلت',{exact:true}).fill('19:30');
    assert.equal(await publish.isEnabled(),false);
    await plan.getByRole('button',{name:'ذخیره زمان‌بندی'}).click();
    await plan.getByText('۱ پیش‌نویس؛ زمان‌بندی ذخیره شد.').waitFor();
    assert.equal(await plan.getByLabel('ساعت شروع',{exact:true}).inputValue(),'12:00');
    assert.equal(await plan.getByLabel('ساعت مهلت',{exact:true}).inputValue(),'19:30');
    assert.equal(await plan.getByLabel('تاریخ شمسی مهلت',{exact:true}).inputValue(),'1405/10/13');
    await plan.getByLabel('اعمال مهلت برای').selectOption('group:A');
    await plan.getByLabel('ساعت مهلت',{exact:true}).fill('20:00');
    await plan.getByRole('button',{name:'ذخیره زمان‌بندی'}).click();
    await plan.getByText('۱۲ پیش‌نویس؛ زمان‌بندی ذخیره شد.').waitFor();
    await plan.getByLabel('اعمال مهلت برای').selectOption('champion');
    assert.equal(await plan.getByLabel('ساعت مهلت',{exact:true}).inputValue(),'19:30');
    assert.equal(await plan.getByLabel('تاریخ شمسی مهلت',{exact:true}).inputValue(),'1405/10/13');
    assert.equal(await plan.getByLabel('ساعت شروع',{exact:true}).inputValue(),'12:00');
    await plan.getByLabel('ساعت مهلت',{exact:true}).fill('19:00');
    await plan.getByRole('button',{name:'ذخیره زمان‌بندی'}).click();
    await plan.getByText('۱ پیش‌نویس؛ زمان‌بندی ذخیره شد.').waitFor();
    assert.equal(await plan.getByLabel('ساعت مهلت',{exact:true}).inputValue(),'19:00');

    await plan.getByRole('button',{name:/گروه A/}).click();
    const manual=root.locator('.p07-manual');assert.equal(await manual.evaluate(e=>e.open),false);
    await manual.locator('summary').click();await fit();
    if(width===390){await page.screenshot({path:'cm147-'+name+'-owner.png',fullPage:true});}
    await manual.locator('summary').click();
    await plan.getByRole('button',{name:'ذخیرهٔ همهٔ پیش‌نویس‌ها'}).click();
    await plan.getByText('۹۷',{exact:true}).waitFor();
    const saved=root.locator('.p07-round');await saved.getByRole('button',{name:/گروه A/}).click();assert.equal(await saved.locator('.p07-fixture').count(),6);
    assert.equal(await saved.locator('.p07-question').count(),12);
    assert.equal(await plan.getByRole('button',{name:/انتشار ۹۷ پیش‌بینی/}).isEnabled(),false);
    await plan.getByRole('checkbox').check();await plan.getByRole('button',{name:/انتشار ۹۷ پیش‌بینی/}).click();
    await root.getByText('97 پیش‌بینی منتشر شد.').waitFor();
    assert.deepEqual(await page.evaluate(()=>window.__cm147Requests.filter(r=>r.method==='POST').map(r=>r.body.kind)),['save-reward-settings','preview-plan','save-window','preview-plan','save-window','preview-plan','save-window','save-plan','publish-plan']);
    await page.goto('http://127.0.0.1:4197/'+html+'?public=1&id=synthetic-football');
    await root.locator('.p07-public-prize').getByText('۵٬۰۰۰ آیتم پلاتو',{exact:true}).waitFor();
    assert.equal(await root.locator('.p07-reward-points,.p07-public-standings,.p07-public-filters').count(),0);
    await root.locator('.p07-public-conditions summary').click();
    await root.getByText('حداقل پاسخ صحیح: ۵۰٪',{exact:true}).waitFor();
    await root.locator('.p07-public-conditions summary').click();
    await root.locator('.p07-round').getByRole('button',{name:/گروه A/}).click();
    const first=root.locator('.p07-fixture').first();assert.equal(await first.locator('.p07-question').count(),2);
    assert.equal(await first.locator('.p07-player small').count(),2);
    const radio=first.getByRole('radio').first();const radioBox=await radio.boundingBox();assert.ok(radioBox.width<=30&&radioBox.height<=30);
    await radio.check();await first.getByRole('button',{name:'ثبت پاسخ'}).first().click();await first.getByText(/پاسخ ثبت‌شده:/).waitFor();
    const scoreForm=first.locator('form.p07-answer');await scoreForm.locator('[name=first]').fill('3');await scoreForm.locator('[name=second]').fill('1');await scoreForm.getByRole('button',{name:'ثبت پاسخ'}).click();
    await first.getByText('پاسخ ثبت‌شده: 3 – 1').waitFor();
    assert.equal(await first.getByText(/پاسخ ثبت‌شده:/).count(),2);await fit();
    assert.equal(await root.locator('.p07-public-filters button').count(),3);
    await root.locator('.p07-public-filters button').filter({hasText:'ثبت‌شده'}).click();
    assert.equal(await root.locator('.p07-question').count(),2);
    await root.locator('.p07-public-filters').getByRole('button',{name:'همه',exact:true}).click();
    await root.locator('.p07-round').getByRole('button',{name:/قهرمان/}).click();assert.equal(await root.locator('.p07-candidate-grid .p07-choice').count(),8);
    await root.getByRole('searchbox').fill('player_31');
    await root.getByRole('radio').check();
    await root.getByRole('searchbox').fill('');
    await root.getByRole('button',{name:'ثبت پاسخ'}).click();
    await root.getByText('پاسخ ثبت‌شده: بازیکن نمونه 31').waitFor();
    assert.equal(await page.evaluate(()=>window.__cm147Requests.filter(r=>r.body?.kind==='answer').at(-1).body.answer),'entrant-31');
    if(width===390){await root.locator('.p07-round').getByRole('button',{name:/گروه A/}).click();await page.screenshot({path:'cm147-'+name+'-public.png',fullPage:true});}
    // One champion prediction: immediate entry, no empty dashboard, no duplicate tabs.
    await page.goto('http://127.0.0.1:4197/'+html+'?public=1&single=1&id=synthetic-football');
    await root.getByText('۵۰ پیپ',{exact:true}).waitFor();
    await root.getByRole('searchbox').waitFor();
    assert.equal(await root.locator('.p07-public-filters,.p07-tabs,.p07-section-heading,.p07-reward-points,.p07-public-standings').count(),0);
    assert.equal(await root.getByRole('heading',{name:'قهرمان مسابقه',exact:true}).count(),1);
    assert.equal(await root.getByText('امتیاز پاسخ صحیح',{exact:true}).count(),0);
    assert.equal(await root.getByText('شروع ثبت',{exact:true}).count(),0);
    assert.equal(await root.locator('.p07-public-conditions').evaluate(e=>e.open),false);
    await root.locator('.p07-public-conditions summary').click();
    await root.getByText('در امتیاز برابر، برنده پس از تصمیم نهایی یا قرعه‌کشی مشخص می‌شود.').waitFor();
    await root.locator('.p07-public-conditions summary').click();
    await fit();
    if(width===390)await page.screenshot({path:'cm147-'+name+'-single-public.png',fullPage:true});
    await root.getByRole('searchbox').fill('player_31');await root.getByRole('radio').check();
    await root.getByRole('button',{name:'ثبت پاسخ'}).click();
    await root.getByText('پاسخ ثبت‌شده: بازیکن نمونه 31').waitFor();
    assert.equal(await root.getByRole('searchbox').count(),0);
    assert.equal(await root.locator('.p07-public-filters,.p07-public-standings').count(),0);
    await page.goto('http://127.0.0.1:4197/'+html+'?public=1&single=1&resolved=1&id=synthetic-football');
    await root.getByText('امتیاز من',{exact:true}).waitFor();
    await root.locator('.p07-public-standings').getByText('۱ امتیاز',{exact:true}).waitFor();
    assert.equal(await root.getByRole('button',{name:'ثبت پاسخ'}).count(),0);
    await page.goto('http://127.0.0.1:4197/'+html+'?public=1&single=1&guest=1&id=synthetic-football');
    await root.getByRole('link',{name:'وارد حساب کاربری شوید.'}).waitFor();
    assert.equal(await root.getByRole('button',{name:'ثبت پاسخ'}).count(),0);
    await context.close();console.log('CM152_PASS',name,width,'owner workflow, multi-question filters, compact champion, confirmed answer, resolved standings, guest');
   }
  }finally{await browser.close();}
 }
}finally{await server?.close();await rm(html,{force:true});await rm(fixture,{force:true});}
