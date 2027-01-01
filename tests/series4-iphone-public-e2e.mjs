import { spawn } from 'node:child_process';
import { access, mkdir, rm, writeFile } from 'node:fs/promises';
import { setTimeout as delay } from 'node:timers/promises';
import { createHash, randomUUID } from 'node:crypto';

const base = new URL(process.env.SERIES4_PREVIEW_URL || 'https://work5-r138-series4-completio.plato-land-preview.pages.dev');
const outDir = process.env.E2E_ARTIFACT_DIR || 'artifacts/series4-iphone';
const profile = `/tmp/plato-series4-guest-${process.pid}-${randomUUID()}`;
const chromeCandidates = ['/usr/bin/google-chrome', '/usr/bin/google-chrome-stable', '/opt/google/chrome/chrome', '/usr/bin/chromium', '/usr/bin/chromium-browser'];
let chromePath;
for (const path of chromeCandidates) { try { await access(path); chromePath = path; break; } catch {} }
if (!chromePath) throw new Error(`No preinstalled Chrome/Chromium found; checked ${chromeCandidates.join(', ')}`);
await mkdir(outDir, { recursive: true });
let sessionId;
const report={chrome:chromePath,viewport:{width:390,height:844,deviceScaleFactor:3,isMobile:true},guestProfile:true,checks:[],screenshots:[],console:[],failedRequests:[],httpResponses:[],apiRequests:[]};
const requestUrls=new Map();
const child = spawn(chromePath, ['--headless=new','--no-sandbox','--disable-gpu','--disable-dev-shm-usage','--remote-debugging-pipe',`--user-data-dir=${profile}`,'about:blank'], { stdio:['ignore','ignore','pipe','pipe','pipe'] });
let stderr = '';
child.stderr.setEncoding('utf8'); child.stderr.on('data', chunk => { stderr += chunk; });
let pipeBuffer=''; const pending=new Map(); const events=[];
child.stdio[4].setEncoding('utf8');
child.stdio[4].on('data',chunk=>{pipeBuffer+=chunk;let end;while((end=pipeBuffer.indexOf('\0'))>=0){const raw=pipeBuffer.slice(0,end);pipeBuffer=pipeBuffer.slice(end+1);if(!raw)continue;let msg;try{msg=JSON.parse(raw);}catch{continue;}if(msg.id&&pending.has(msg.id)){const p=pending.get(msg.id);pending.delete(msg.id);msg.error?p.reject(new Error(msg.error.message)):p.resolve(msg.result);}else {events.push(msg);if(sessionId&&msg.sessionId===sessionId&&msg.method==='Network.requestWillBeSent'){const u=new URL(msg.params.request.url);if(u.hostname.endsWith('.supabase.co')){const safe={host:u.hostname,path:u.pathname,method:msg.params.request.method};requestUrls.set(msg.params.requestId,{...safe,select:u.searchParams.get('select'),visible:u.searchParams.get('visible')});report.apiRequests.push({...safe,status:'pending'});}}if(sessionId&&msg.sessionId===sessionId&&msg.method==='Network.loadingFailed'){const req=requestUrls.get(msg.params.requestId);if(req)report.failedRequests.push({...req,errorText:msg.params.errorText});}if(sessionId&&msg.sessionId===sessionId&&msg.method==='Network.responseReceived'){const req=requestUrls.get(msg.params.requestId);if(req){const hit={...req,status:msg.params.response.status};report.httpResponses.push(hit);const pendingEntry=report.apiRequests.findLast(x=>x.path===req.path&&x.status==='pending');if(pendingEntry)pendingEntry.status=hit.status;}}if(sessionId&&msg.sessionId===sessionId&&msg.method==='Runtime.consoleAPICalled'&&msg.params.type==='error')report.console.push('console error');}}});
if(!child.stdio[3]||!child.stdio[4]){child.kill('SIGTERM');throw new Error('Chrome did not expose DevTools pipe descriptors');}
let id=0;
function cdp(method,params={},sessionId) { const requestId=++id; return new Promise((resolve,reject)=>{ pending.set(requestId,{resolve,reject}); child.stdio[3].write(JSON.stringify({id:requestId,method,params,...(sessionId?{sessionId}:{})})+'\0'); setTimeout(()=>{if(pending.has(requestId)){pending.delete(requestId);reject(new Error(`CDP timeout: ${method}`));}},method==='Page.navigate'?60000:20000).unref?.(); }); }
async function evaluate(expression) { const result=await cdp('Runtime.evaluate',{expression,returnByValue:true,awaitPromise:true},sessionId); if(result.exceptionDetails) throw new Error(result.exceptionDetails.text || 'Runtime evaluation failed'); return result.result.value; }
async function navigate(url) { events.length=0; try { const result=await cdp('Page.navigate',{url},sessionId); if(result?.errorText) throw new Error(result.errorText); } catch(error) { throw new Error(`Guest navigation failed for ${new URL(url).pathname}: ${error.message}`); } const until=Date.now()+45000; while(Date.now()<until){ if(events.some(e=>e.method==='Page.loadEventFired'&&e.sessionId===sessionId)) break; await delay(100); } }
async function waitForLoaded() { const until=Date.now()+45000; let state; while(Date.now()<until){ state=await evaluate(`(()=>({title:document.title,text:document.body?.innerText||'',ready:document.readyState}))()`); if(/اطلاعات مسابقه ناموفق بود/.test(state.text)||(/گروه A/.test(state.text)&&/جدول/.test(state.text))) return state; await delay(250); } return state; }
async function screenshot(name) { const shot=await cdp('Page.captureScreenshot',{format:'png',captureBeyondViewport:false,fromSurface:true},sessionId); const path=`${outDir}/${name}.png`; await writeFile(path,Buffer.from(shot.data,'base64')); return path; }
try {
 const created=await cdp('Target.createTarget',{url:'about:blank'});const attached=await cdp('Target.attachToTarget',{targetId:created.targetId,flatten:true});sessionId=attached.sessionId;
 const readonlyGuard=`(()=>{const original=window.fetch.bind(window);const safe=new Set(['plato_temp_public_series4_active','plato_temp_public_series4_archive','plato_public_prediction_archive','plato_public_prediction_series_status','plato_temp_public_archive_status','series4_public_prediction_campaigns','plato_temp_public_series3_active','tournament_knockout_public_index','tournament_public_experience','weekly_game_poll_get','rewards_challenge_public','plato_king_public_summary']);window.__r140BlockedWrites=[];window.fetch=(input,init={})=>{const u=new URL(typeof input==='string'?input:input.url,location.href);const method=String(init.method||(input instanceof Request?input.method:'GET')).toUpperCase();const rpc=u.pathname.match(/\\/rpc\\/([^/]+)$/)?.[1];if(u.hostname.endsWith('.supabase.co')&&!['GET','HEAD','OPTIONS'].includes(method)&&!(method==='POST'&&((rpc&&safe.has(rpc))||u.pathname==='/storage/v1/object/list/series3-slides'))){window.__r140BlockedWrites.push({method,path:u.pathname});return Promise.reject(new Error('R140 read-only browser guard blocked '+method+' '+u.pathname));}return original(input,init)}})()`;
 await cdp('Page.addScriptToEvaluateOnNewDocument',{source:readonlyGuard},sessionId);
 await cdp('Page.enable',{},sessionId); await cdp('Runtime.enable',{},sessionId); await cdp('Network.enable',{},sessionId);
 await cdp('Emulation.setDeviceMetricsOverride',{width:390,height:844,deviceScaleFactor:3,mobile:true,screenWidth:390,screenHeight:844},sessionId);
 const s3=new URL('/series3/',base); await navigate(s3.href); let s3State=await waitForLoaded();
 report.screenshots.push(await screenshot('series3-iphone-390x844'));
 report.series3={title:s3State?.title,visibleText:s3State?.text?.slice(0,1500)};
 const home=new URL('/#temporary-competition-entry',base); await navigate(home.href);
 // Compare rendered cards with the actual public, read-only GET responses.
 // An empty announcements table is valid; a failed GET or missing card is not.
 async function directoryRows(path, matchesQuery){
  const deadline=Date.now()+15000;
  while(Date.now()<deadline){
   const hits=events.filter(event=>event.method==='Network.responseReceived'&&
    requestUrls.get(event.params.requestId)?.path===path&&requestUrls.get(event.params.requestId)?.method==='GET'&&matchesQuery(requestUrls.get(event.params.requestId))&&event.params.response.status===200);
   for(const hit of hits.reverse()){
    if(!events.some(event=>event.method==='Network.loadingFinished'&&event.params.requestId===hit.params.requestId))continue;
    try{
     const payload=await cdp('Network.getResponseBody',{requestId:hit.params.requestId},sessionId);
     const rows=JSON.parse(payload.base64Encoded?Buffer.from(payload.body,'base64').toString('utf8'):payload.body);
     if(Array.isArray(rows))return rows;
    }catch{}
   }
   await delay(200);
  }
  return null;
 }
 const sourceTournamentRows=await directoryRows('/rest/v1/tournaments',req=>['id','status','game_type','starts_at'].every(field=>req.select?.split(',').includes(field)));
 const series4Lifecycle=await publicRpcPayload('plato_temp_public_archive_status');
 if(typeof series4Lifecycle?.series4!=='boolean')throw Error('Missing Series 4 public archive status');
 const menchId='d0c00d7d-c544-42d7-9bc6-a49163f3d430';
 const manchRecord=sourceTournamentRows?.find(row=>row.id===menchId);
 const expectedMenchTab=manchRecord?.status==='completed'?'archive':
  ['published','ongoing'].includes(manchRecord?.status)?'active':null;
 const expectedMenchStates=manchRecord?.status==='completed'?['archive']:
  manchRecord?.status==='ongoing'?['active']:manchRecord?.status==='published'?['published','registration']:[];
 if(expectedMenchTab) await evaluate(`(()=>document.querySelector('#temporary-tab-${expectedMenchTab}')?.click())()`);
 let manch=null, menchCards=[];
 const manchDeadline=Date.now()+15000;
 while(Date.now()<manchDeadline){
  if(expectedMenchTab==='archive')await evaluate("(()=>{const archive=document.querySelector('details#temporary-archive');if(archive&&!archive.open)archive.querySelector('summary')?.click()})()");
  menchCards=await evaluate(`(()=>[...document.querySelectorAll('.tournament-directory__card')].flatMap(card=>{
   const a=[...card.querySelectorAll('a[href]')].find(a=>new URL(a.href).searchParams.get('tournament')==='${menchId}');
   return a?[{text:card.innerText,href:a.getAttribute('href'),status:card.querySelector('.tournament-directory__status')?.innerText,
    state:card.dataset.state,tab:card.closest('[role=tabpanel]')?.id||card.closest('details#temporary-archive')?.id,visible:!card.closest('[role=tabpanel]')?.hidden&&(!card.closest('details')||card.closest('details').open)&&card.getClientRects().length>0}]:[];
  }))()`);
  manch=menchCards.length===1&&menchCards[0].tab==='temporary-'+expectedMenchTab&&menchCards[0].visible&&expectedMenchStates.includes(menchCards[0].state)?menchCards[0]:null;
  if(manch||!expectedMenchTab)break;
  await delay(200);
 }
 report.manchPublishedCard=manch;
 const seriesOneBackgammon=await evaluate(`(()=>{
  const normalize=value=>value.normalize('NFKC').toLowerCase().replace(/[يى]/g,'ی').replace(/ك/g,'ک').replace(/[\\u200c_-]/g,' ');
  const seriesOne=/(?:سری\\s+(?:اول|[۱1])|series\\s+(?:one|1)\\b)/;
  const backgammon=/(?:تخته\\s*نرد|backgammon)/;
  return [...document.querySelectorAll('#temporary-active .tournament-directory__card')].filter(card=>{
    const title=normalize(card.querySelector('h3')?.textContent||'');
    const game=normalize(card.querySelector('.tournament-directory__meta')?.textContent||'');
    return seriesOne.test(title)&&backgammon.test(game+' '+title);
  }).map(card=>card.querySelector('h3')?.innerText);
 })()`);
 report.checks.push({name:'Series One backgammon is excluded from the active public tournament list',pass:seriesOneBackgammon.length===0,detail:{unexpectedCards:seriesOneBackgammon}});
 report.checks.push({name:'Mench has exactly one visible card in the tab matching its real public lifecycle',pass:!!manch,detail:{sourceStatus:manchRecord?.status??null,expectedTab:expectedMenchTab,actual:menchCards.map(c=>({tab:c.tab,state:c.state,visible:c.visible}))}});
 if(manch){
  await navigate(new URL(manch.href,base).href);
  const detailDeadline=Date.now()+15000;
  while(Date.now()<detailDeadline){
   if(await evaluate("document.body.innerText.includes('شروع مسابقه')||document.body.innerText.includes('دریافت وضعیت مسابقه ناموفق بود')"))break;
   await delay(250);
  }
  await evaluate(`(()=>{const rules=[...document.querySelectorAll('details')].find(x=>x.querySelector('summary')?.innerText==='قوانین مسابقه');if(rules)rules.open=true;})()`);
  const manchDetails=await evaluate(`(()=>({text:document.body?.innerText||'',url:location.href,registerAction:[...document.querySelectorAll('a,button')].some(x=>/رفتن به صفحهٔ ثبت‌نام|ثبت‌نام در این مسابقه/.test(x.innerText||''))}))()`);
  const detailEvent=[...events].reverse().find(event=>event.method==='Network.responseReceived'&&requestUrls.get(event.params.requestId)?.path==='/rest/v1/rpc/tournament_public_experience'&&event.params.response.status===200);
  let experience=null;
  if(detailEvent){
   const response=await cdp('Network.getResponseBody',{requestId:detailEvent.params.requestId},sessionId);
   experience=JSON.parse(response.base64Encoded?Buffer.from(response.body,'base64').toString('utf8'):response.body);
  }
  const tehran=new Intl.DateTimeFormat('fa-IR-u-ca-persian',{timeZone:'Asia/Tehran',dateStyle:'medium',timeStyle:'short'});
  const displayedTime=(label,date)=>!!date&&manchDetails.text.includes(label+tehran.format(new Date(date)));
  const registrationMatches=experience?.registration_upcoming
   ? displayedTime('شروع ثبت‌نام: ',experience.registration_starts_at)
   : !manchDetails.text.includes('شروع ثبت‌نام: ');
  report.manchDetails=manchDetails;
  report.checks.push({name:'Mench detail matches public lifecycle, Tehran schedule and preserved rules with registration unavailable',
   pass:experience?.status===manchRecord?.status&&experience?.registration_available===false&&displayedTime('شروع مسابقه: ',experience.starts_at)&&registrationMatches&&manchDetails.text.includes('ستاره خاموش')&&!manchDetails.registerAction,
   detail:{upcoming:experience?.registration_upcoming,available:experience?.registration_available,text:manchDetails.text.slice(0,1200)}});
 }
 // Start a real new document even when the previous route was already home.
 if(await evaluate('location.href')===home.href){events.length=0;await cdp('Page.reload',{ignoreCache:true},sessionId);}else await navigate(home.href);
 const [announcementRows,tournamentRows]=await Promise.all([
   directoryRows('/rest/v1/plato_temp_upcoming_announcements',req=>req.visible==='eq.true'&&req.select?.split(',').includes('id')),
   directoryRows('/rest/v1/tournaments',req=>['id','status','game_type','starts_at'].every(field=>req.select?.split(',').includes(field)))
  ]);
  const expectedAnnouncements=announcementRows?.map(row=>String(row.id)).sort();
  const expectedFootball=tournamentRows?.filter(row=>row.status==='published'&&
   /فوتبال|football|soccer/i.test(row.game_type||'')&&Date.parse(row.starts_at)>Date.now()).map(row=>String(row.id)).sort();
  let activeFootball=[];
  const footballDeadline=Date.now()+10000;
  while(Date.now()<footballDeadline){
   activeFootball=await evaluate(`(()=>[...document.querySelectorAll('#temporary-active .tournament-directory__card a[href]')].map(a=>new URL(a.href).searchParams.get('tournament')).filter(Boolean))()`);
   if(expectedFootball&&expectedFootball.every(id=>activeFootball.includes(id)))break;
   await delay(200);
  }
  report.checks.push({name:'published future football tournaments remain visible in the active directory',
   pass:Array.isArray(expectedFootball)&&expectedFootball.every(id=>activeFootball.includes(id)),
   detail:{expected:expectedFootball?.length??null,visible:expectedFootball?.filter(id=>activeFootball.includes(id)).length??null}});
  await evaluate(`(()=>document.querySelector('#temporary-tab-upcoming')?.click())()`);
  let actualAnnouncements=[], actualUpcomingTournaments=[], unknownUpcomingCards=[], upcomingSelected=false, emptyState=false;
  const expectedFutureTournamentIds=tournamentRows?.filter(row=>row.status==='published'&&Date.parse(row.starts_at)>Date.now()).map(row=>String(row.id));
  const upcomingPanelMatches=()=>upcomingSelected&&Array.isArray(expectedAnnouncements)&&Array.isArray(expectedFutureTournamentIds)&&JSON.stringify(actualAnnouncements)===JSON.stringify(expectedAnnouncements)&&unknownUpcomingCards.length===0&&actualUpcomingTournaments.every(id=>expectedFutureTournamentIds.includes(id))&&(expectedAnnouncements.length>0||actualUpcomingTournaments.length>0||emptyState);
  const announcementsDeadline=Date.now()+10000;
  while(Date.now()<announcementsDeadline){
   const upcomingLinks=await evaluate(`(()=>[...document.querySelectorAll('#temporary-upcoming .tournament-directory__card a[href]')].map(a=>{const url=new URL(a.href);return {announcement:url.searchParams.get('upcoming'),tournament:url.searchParams.get('tournament')}}))()`);
   actualAnnouncements=upcomingLinks.map(link=>link.announcement).filter(Boolean).sort();
   actualUpcomingTournaments=upcomingLinks.map(link=>link.tournament).filter(Boolean).sort();
   unknownUpcomingCards=upcomingLinks.filter(link=>Boolean(link.announcement)===Boolean(link.tournament));
   upcomingSelected=await evaluate(`document.querySelector('#temporary-tab-upcoming')?.getAttribute('aria-selected')==='true'&&!document.querySelector('#temporary-upcoming')?.hidden`);
   emptyState=await evaluate(`document.querySelector('#temporary-upcoming')?.innerText.includes('فعلاً مسابقه‌ای برای این بخش اعلام نشده است.')`);
   if(upcomingPanelMatches())break;
   await delay(200);
  }
  report.upcomingAnnouncements=actualAnnouncements;
  report.checks.push({name:'upcoming announcement cards match the visible public announcement records',
   pass:upcomingPanelMatches(),
   detail:{expected:expectedAnnouncements?.length??null,visible:actualAnnouncements.length,canonicalFutureCards:actualUpcomingTournaments.length,unknownCards:unknownUpcomingCards.length,emptyState,upcomingSelected}});
  await evaluate(`(()=>document.querySelector('#temporary-tab-active')?.click())()`); await delay(300);
  await navigate(home.href); await delay(700);
 // Series 4 is a live lifecycle, not permanently active. Compare against its public read-only archive status.
 async function publicRpcPayload(name){
  const deadline=Date.now()+15000;
  while(Date.now()<deadline){
   const hit=[...events].reverse().find(e=>e.method==='Network.responseReceived'&&requestUrls.get(e.params.requestId)?.path==='/rest/v1/rpc/'+name&&requestUrls.get(e.params.requestId)?.method==='POST'&&e.params.response.status===200&&events.some(f=>f.method==='Network.loadingFinished'&&f.params.requestId===e.params.requestId));
   if(hit){try{const p=await cdp('Network.getResponseBody',{requestId:hit.params.requestId},sessionId);return JSON.parse(p.base64Encoded?Buffer.from(p.body,'base64').toString('utf8'):p.body)}catch{}}
   await delay(200);
  }
  throw Error('Missing public read-only RPC: '+name);
 }
 if(series4Lifecycle.series4){
  // R11 moved the archives from a tab to a collapsed, separate details section.
  // Retain compatibility with the earlier live layout and actually open the section.
  await evaluate("document.querySelector('#temporary-tab-archive')?.click()");
  let card=null;
  for(let i=0;i<60;i++){
   await evaluate("(()=>{const archive=document.querySelector('details#temporary-archive');if(archive&&!archive.open)archive.querySelector('summary')?.click()})()");
   card=await evaluate("(()=>{const cards=[...document.querySelectorAll('.tournament-directory__card')].filter(c=>/سری چهارم/.test(c.textContent));const c=cards.find(c=>c.closest('#temporary-archive'));return c?{count:cards.length,href:c.querySelector('a[href]')?.getAttribute('href'),visible:!c.closest('[role=tabpanel]')?.hidden&&(!c.closest('details')||c.closest('details').open)&&c.getClientRects().length>0}:null})()");
   if(card?.visible)break;await delay(200);
  }
  report.checks.push({name:'Series 4 archive card matches actual public lifecycle',pass:card?.count===1&&card?.visible&&card?.href==='/series4-archive/',detail:card});
  if(!card||card.href!=='/series4-archive/')throw Error('Missing canonical archived Series 4 card');
  await evaluate("(()=>{const c=[...document.querySelectorAll('#temporary-archive .tournament-directory__card')].find(x=>/سری چهارم/.test(x.innerText));c?.querySelector('a[href]')?.click()})()");
  await delay(700);
  report.checks.push({name:'archive card navigation',pass:await evaluate("location.pathname==='/series4-archive/'")});
  await navigate(new URL('/series4-archive/',base).href);
  async function awaitArchive(){
   for(let i=0;i<80;i++){if(await evaluate("!!document.querySelector('#series4-knockout .tarchive-scored-match')"))return;await delay(200)}
   throw Error('Series 4 archive did not render knockout scores');
  }
  await awaitArchive();const first=await evaluate('location.pathname');
  events.length=0;await cdp('Page.reload',{ignoreCache:true},sessionId);await delay(400);await awaitArchive();
  const archive=await publicRpcPayload('plato_temp_public_series4_archive');
  const actual=await evaluate("(()=>{const root=document.querySelector('#series4-knockout');root.querySelectorAll('details').forEach(d=>d.open=true);return {knockout:[...root.querySelectorAll('li.tarchive-scored-match')].map(li=>({a:li.querySelectorAll('bdi')[0]?.textContent,b:li.querySelectorAll('bdi')[1]?.textContent,scores:[...li.querySelectorAll('.tarchive-match-player strong')].map(s=>s.textContent)})),groups:document.querySelectorAll('#series4-groups .tarchive-matches li').length,podium:[...document.querySelectorAll('#series4-podium bdi')].map(x=>x.textContent),route:location.pathname,back:document.querySelector('a[href=\"/#temporary-archive\"]')?.getAttribute('href'),fits:document.documentElement.scrollWidth<=document.documentElement.clientWidth}})()");
  const {bracket,scores,groups}=archive;
  const known=new Set(groups.flatMap(g=>[g.player_a,g.player_b]));
  const results=new Map(scores.map(r=>[r.match_id,r]));
  const entrants=new Map(),expected=[];
  const matchById=new Map();
  const decided=(id,loser=false)=>{const a=entrants.get(id),r=results.get(id);return a&&r&&r.score_a!==r.score_b?a[(r.score_a>r.score_b)!==loser?0:1]:null};
  for(const [i,round] of [bracket.firstRound,...bracket.laterRounds,[bracket.thirdPlace]].entries())for(const m of round){
   const pair=i===0?[m.a.plato_id,m.b.plato_id]:[decided(m.fromA,m.id.startsWith('THIRD')),decided(m.fromB,m.id.startsWith('THIRD'))];
   entrants.set(m.id,pair);const r=results.get(m.id);if(!r)throw Error('Missing archived score '+m.id);
   expected.push({a:pair[0],b:pair[1],scores:[r.score_a,r.score_b]});matchById.set(m.id,pair);
  }
  const parseNum=s=>Number(s.replace(/[۰-۹]/g,c=>'۰۱۲۳۴۵۶۷۸۹'.indexOf(c)).replace(/[٠-٩]/g,c=>'٠١٢٣٤٥٦٧٨٩'.indexOf(c)));
  const normalize=list=>list.map(x=>JSON.stringify([x.a,x.b,...x.scores.map(v=>typeof v==='string'?parseNum(v):v)])).sort();
  const final=bracket.laterRounds.at(-1)[0].id,third=bracket.thirdPlace.id;
  const pod=[decided(final),decided(final,true),decided(third)];
  report.checks.push({name:'archived Series 4 direct access and reload',pass:first==='/series4-archive/'&&actual.route==='/series4-archive/'&&actual.back==='/#temporary-archive'&&actual.fits});
  report.checks.push({name:'all archived knockout identities, oriented scores and podium match actual public source',pass:expected.length===16&&actual.knockout.length===16&&expected.every(x=>known.has(x.a)&&known.has(x.b))&&JSON.stringify(normalize(actual.knockout))===JSON.stringify(normalize(expected))&&JSON.stringify(actual.podium)===JSON.stringify(pod)&&actual.groups===groups.length&&groups.length===48,detail:{expected:expected.length,rendered:actual.knockout.length,groups:actual.groups,podium:actual.podium.length}});
  report.screenshots.push(await screenshot('series4-archive-iphone-390x844'));
 }else{
 let link=null;const homeDeadline=Date.now()+20000;while(Date.now()<homeDeadline){link=await evaluate(`(()=>{const card=[...document.querySelectorAll('.tournament-directory__card')].find(x=>/سری چهارم/.test(x.innerText));const a=card?.querySelector('a[href]');return a?{text:a.innerText.trim(),href:a.getAttribute('href')}:null})()`);if(link)break;await delay(250);}
 report.activeCard=link;
 if(!link) report.checks.push({name:'home active series 4 card',pass:false,detail:'No visible Series 4 card in guest home'});
 else {
  report.checks.push({name:'home active series 4 card',pass:true});
  if(link.href!=='/series4/') report.checks.push({name:'card destination',pass:false,detail:link.href});
  else { report.checks.push({name:'card destination',pass:true}); await cdp('Page.getNavigationHistory',{},sessionId).then(async h=>{report.historyBeforeCardClick=h}); await evaluate(`(()=>{const card=[...document.querySelectorAll('.tournament-directory__card')].find(x=>/سری چهارم/.test(x.innerText));card?.querySelector('a[href]')?.click()})()`); await delay(700); const clickUrl=await evaluate('location.href');report.checks.push({name:'card navigation',pass:new URL(clickUrl).pathname==='/series4/',detail:clickUrl});const history=await cdp('Page.getNavigationHistory',{},sessionId);if(history.entries[history.currentIndex-1]){await cdp('Page.navigateToHistoryEntry',{entryId:history.entries[history.currentIndex-1].id},sessionId);await delay(400);const backUrl=await evaluate('location.href');report.checks.push({name:'browser back returns to competition list',pass:backUrl.includes('#temporary-competition-entry'),detail:backUrl});} }
 }
 await navigate(new URL('/series4/',base).href); const page=await waitForLoaded(); await delay(400);
 const initialRoute=await evaluate('location.pathname');await cdp('Page.reload',{ignoreCache:true},sessionId);const refreshedPage=await waitForLoaded();const refreshedRoute=await evaluate('location.pathname');
 report.checks.push({name:'direct /series4/ access and refresh in blank guest profile',pass:initialRoute==='/series4/'&&refreshedRoute==='/series4/'&&/گروه A/.test(refreshedPage?.text||''),detail:{initialRoute,refreshedRoute,loaded:/گروه A/.test(refreshedPage?.text||'')}});

 report.screenshots.push(await screenshot('series4-iphone-390x844'));
 const dom=await evaluate(`(()=>{const text=document.body?.innerText||'';const tables=[...document.querySelectorAll('table')].map(t=>({scrollWidth:t.scrollWidth,clientWidth:t.clientWidth,headers:[...t.querySelectorAll('th')].map(x=>({text:x.innerText,visible:x.getBoundingClientRect().width>0}))}));const root=document.documentElement;const body=document.body;return {url:location.href,title:document.title,viewport:{innerWidth,innerHeight,dpr:devicePixelRatio},page:{scrollWidth:root.scrollWidth,clientWidth:root.clientWidth,bodyScrollWidth:body.scrollWidth,bodyClientWidth:body.clientWidth},text:text.slice(0,24000),tables,tabLabels:[...document.querySelectorAll('[role=tab]')].map(x=>x.innerText.trim()),headings:[...document.querySelectorAll('h2')].map(x=>x.innerText.trim()),sections:[...document.querySelectorAll('.series4-section-list > section')].map(x=>x.innerText.slice(0,160)),guest:{hasCookie:document.cookie.length>0,localStorageKeyCount:Object.keys(localStorage).length,sessionStorageKeyCount:Object.keys(sessionStorage).length}}})()`);
 report.page=dom;
 const failed=/اطلاعات مسابقه ناموفق بود/.test(dom.text);
 if(failed){ report.checks.push({name:'guest data load',pass:false,detail:'Candidate rendered the data-load error state'}); }
 else {
  report.checks.push({name:'guest data load',pass:/گروه A/.test(dom.text)&&/جدول/.test(dom.text)});
  report.checks.push({name:'summary tab removed',pass:!dom.tabLabels.some(x=>x.includes('خلاصه'))&&!dom.text.includes('خلاصهٔ مسابقه')});
  report.checks.push({name:'no page horizontal overflow at iPhone viewport',pass:dom.page.scrollWidth<=dom.page.clientWidth,detail:dom.page});
  report.checks.push({name:'all group table columns visible without horizontal overflow',pass:dom.tables.length===8&&dom.tables.every(t=>t.scrollWidth<=t.clientWidth&&t.headers.length>=7&&t.headers.every(h=>h.visible)),detail:dom.tables});
  await evaluate(`(()=>{const b=[...document.querySelectorAll('[role=tab]')].find(x=>x.innerText.includes('برنامه و نتایج'));b?.click()})()`);await delay(150);
  const closedDays=await evaluate(`(()=>[...document.querySelectorAll('button.series4-round-heading')].filter(x=>x.innerText.includes('مرحلهٔ گروهی')).map(x=>({expanded:x.getAttribute('aria-expanded'),label:x.innerText,hidden:document.getElementById(x.getAttribute('aria-controls'))?.hidden})))()`);
  report.checks.push({name:'guest day cards expose date/count while closed',pass:closedDays.length===3&&closedDays.every(x=>x.expanded==='false'&&x.hidden&&/روز/.test(x.label)&&/مسابقه/.test(x.label)&&x.label.includes('آذر')&&x.label.includes('۱۴۰۵')),detail:closedDays});
  await evaluate(`(()=>[...document.querySelectorAll('button.series4-round-heading')].filter(x=>x.innerText.includes('مرحلهٔ گروهی')).forEach(x=>x.click()))()`);await delay(150);
  await evaluate("(()=>{const b=[...document.querySelectorAll('[role=tab]')].find(x=>x.innerText.includes('گروه‌ها'));b?.click()})()");
  await delay(150);
  const qualifierState=await evaluate("(()=>{const parseNum=raw=>{const ascii=String(raw||'').trim().replace(/[۰-۹]/g,c=>String('۰۱۲۳۴۵۶۷۸۹'.indexOf(c))).replace(/[٠-٩]/g,c=>String('٠١٢٣٤٥٦٧٨٩'.indexOf(c)));const n=Number(ascii);return Number.isFinite(n)?n:null};const groups={};for(const section of document.querySelectorAll('.series4-section-list > section')){const match=section.querySelector('h2')?.innerText.match(/گروه\\s+([A-H])/);if(!match)continue;const rows=[...section.querySelectorAll('.series4-standings tbody tr')].map(row=>{const cells=[...row.querySelectorAll('td')];return {rank:parseNum(cells[0]?.innerText),id:cells[1]?.querySelector('bdi')?.innerText.trim(),played:parseNum(cells[2]?.innerText)}}).filter(row=>row.id);groups[match[1]]=rows}const entries=Object.entries(groups);const topQualifiers=entries.flatMap(([,rows])=>rows.filter(row=>row.rank!==null&&row.rank<=2).map(row=>row.id));const allGroupGamesComplete=entries.length===8&&entries.every(([,rows])=>rows.length===4&&rows.every(row=>row.played===3));const rankCounts=Object.fromEntries(entries.map(([group,rows])=>[group,{1:rows.filter(row=>row.rank===1).length,2:rows.filter(row=>row.rank===2).length}]));return {groups,topQualifiers,allGroupGamesComplete,rankCounts}})()");
  report.qualifierState=qualifierState;
  await evaluate("(()=>{const b=[...document.querySelectorAll('[role=tab]')].find(x=>x.innerText.includes('برنامه و نتایج'));b?.click()})()");
  await delay(150);
  const scheduleText=await evaluate('document.body.innerText');report.scheduleText=scheduleText.slice(0,16000);
  const groupsSchedule=await evaluate(`(()=>({dayHeadings:[...document.querySelectorAll('.series4-round-heading')].map(x=>x.innerText.trim()).filter(x=>x.includes('مرحلهٔ گروهی')),dates:[...new Set([...document.querySelectorAll('time[datetime]')].map(x=>x.getAttribute('datetime')))].sort(),groupFixtureCount:[...document.querySelectorAll('.series4-section-list > section')].filter(section=>section.querySelector('button.series4-round-heading')?.innerText.includes('مرحلهٔ گروهی')).reduce((n,section)=>n+section.querySelectorAll('.series4-fixture').length,0),expanded:[...document.querySelectorAll('button.series4-round-heading')].filter(x=>x.innerText.includes('مرحلهٔ گروهی')).map(x=>x.getAttribute('aria-expanded'))}))()`);
  report.groupsSchedule=groupsSchedule;report.checks.push({name:'group fixtures grouped by three actual dates',pass:['روز ۱ مرحلهٔ گروهی','روز ۲ مرحلهٔ گروهی','روز ۳ مرحلهٔ گروهی'].every(x=>groupsSchedule.dayHeadings.some(y=>y.includes(x)))&&JSON.stringify(groupsSchedule.expanded)===JSON.stringify(['true','true','true'])&&groupsSchedule.dates.length===3,detail:groupsSchedule});
  report.checks.push({name:'group stage fixture count',pass:groupsSchedule.groupFixtureCount===48,detail:groupsSchedule.groupFixtureCount});
  report.checks.push({name:'knockout schedule stages separated',pass:['یک‌هشتم نهایی','یک‌چهارم نهایی','نیمه‌نهایی','رده‌بندی','فینال'].every(x=>scheduleText.includes(x))});
  const scheduleSlots=await evaluate("(()=>{const section=[...document.querySelectorAll('.series4-section-list > section')].find(s=>s.querySelector('h2')?.innerText.includes('یک‌هشتم نهایی'));return [...(section?.querySelectorAll('article.series4-fixture')||[])].map(article=>[...article.querySelectorAll('.series4-contestants bdi')].map(slot=>slot.innerText.trim()))})()");
  const qualifierIds=new Set(qualifierState.topQualifiers);
  const placeholder=/^نفر\s+(?:اول|دوم)\s+گروه\s+[A-H]$/;
  const slotValid=slot=>{if(placeholder.test(slot)){const match=slot.match(/گروه\s+([A-H])/);const rank=/نفر\s+دوم/.test(slot)?2:/نفر\s+اول/.test(slot)?1:null;const group=match?.[1];const groupComplete=!!group&&qualifierState.groups[group]?.length===4&&qualifierState.groups[group].every(row=>row.played===3);if(groupComplete&&rank&&qualifierState.rankCounts[group]?.[rank]===1)return false;return true;}return qualifierIds.has(slot)};
  const scheduleFlat=scheduleSlots.flat();
  const scheduleValid=scheduleSlots.length===8&&scheduleSlots.every(pair=>pair.length===2)&&scheduleFlat.every(slotValid);
  const completedUniqueGroups=qualifierState.allGroupGamesComplete&&Object.values(qualifierState.rankCounts).every(x=>x[1]===1&&x[2]===1);
  const resolvedStateValid=!completedUniqueGroups||(scheduleFlat.length===16&&scheduleFlat.every(slot=>!placeholder.test(slot))&&new Set(scheduleFlat).size===16&&new Set(scheduleFlat).size===qualifierIds.size&&[...qualifierIds].every(id=>scheduleFlat.includes(id)));
  report.series4QualifierState={scheduleSlots,qualifierState,completedUniqueGroups,scheduleValid,resolvedStateValid};
  report.checks.push({name:'saved qualifier slots reflect current standings or remain structurally pending',pass:scheduleValid&&resolvedStateValid,detail:report.series4QualifierState});
  report.checks.push({name:'schedule has all 16 knockout fixtures incl THIRD-1',pass:['R16-1','R16-8','R8-1','R8-4','R4-1','R4-2','R2-1','THIRD-1'].every(x=>scheduleText.includes(x))});
  await evaluate(`(()=>{const b=[...document.querySelectorAll('[role=tab]')].find(x=>x.innerText.includes('مسیر تا قهرمانی'));b?.click()})()`);await delay(150);const bracketText=await evaluate('document.body.innerText');report.bracketText=bracketText.slice(0,16000);
  const bracketCounts=await evaluate(`(()=>[...document.querySelectorAll('.series4-section-list > section')].map(s=>({stage:s.querySelector('.series4-round-heading')?.innerText.split('\\n')[0],count:s.querySelectorAll('.series4-knockout-list article').length})).filter(x=>x.count))()`);
  report.bracketCounts=bracketCounts;report.checks.push({name:'public bracket renders the five required stages and 16 matches',pass:JSON.stringify(bracketCounts.map(x=>x.count))===JSON.stringify([8,4,2,1,1]),detail:bracketCounts});report.checks.push({name:'public bracket displays all five stages',pass:['یک‌هشتم نهایی','یک‌چهارم نهایی','نیمه‌نهایی','رده‌بندی','فینال'].every(x=>bracketText.includes(x))});
  const bracketSlots=await evaluate("(()=>{const section=[...document.querySelectorAll('.series4-section-list > section')].find(s=>s.querySelector('h2')?.innerText.includes('یک‌هشتم نهایی'));return [...(section?.querySelectorAll('.series4-knockout-list article')||[])].map(article=>[...article.querySelectorAll('.series4-side bdi')].map(slot=>slot.innerText.trim()))})()");
  const publicRpcEvent=[...events].reverse().find(event=>event.method==='Network.responseReceived'&&requestUrls.get(event.params.requestId)?.path==='/rest/v1/rpc/plato_temp_public_series4_active'&&event.params.response.status===200);
  let publicData=null;
  if(publicRpcEvent){
   const response=await cdp('Network.getResponseBody',{requestId:publicRpcEvent.params.requestId},sessionId);
   const body=response.base64Encoded?Buffer.from(response.body,'base64').toString('utf8'):response.body;
   let decoded=JSON.parse(body);
   if(Array.isArray(decoded)&&decoded.length===1)decoded=decoded[0];
   if(typeof decoded==='string')decoded=JSON.parse(decoded);
   publicData=decoded;
  }
  const bracketFlat=bracketSlots.flat();
  const viewsMatch=JSON.stringify(scheduleSlots)===JSON.stringify(bracketSlots);
  const bracketValid=bracketSlots.length===8&&bracketSlots.every(pair=>pair.length===2)&&bracketFlat.every(slotValid)&&(!completedUniqueGroups||(bracketFlat.length===16&&bracketFlat.every(slot=>!placeholder.test(slot))&&new Set(bracketFlat).size===16&&[...qualifierIds].every(id=>bracketFlat.includes(id))));
  const graph=publicData?.bracket;
  const firstRound=graph?.firstRound||[];
  const laterRounds=graph?.laterRounds||[];
  const laterMatches=laterRounds.flat();
  const laterById=new Map(laterMatches.map(match=>[match.id,match]));
  const firstIds=Array.from({length:8},(_,i)=>'R16-'+(i+1));
  const laterIds=[...Array.from({length:4},(_,i)=>'R8-'+(i+1)),...Array.from({length:2},(_,i)=>'R4-'+(i+1)),'R2-1'];
  const graphIdsValid=firstRound.length===8&&firstIds.every((id,i)=>firstRound[i]?.id===id)&&laterMatches.length===7&&laterIds.every(id=>laterById.has(id))&&graph?.thirdPlace?.id==='THIRD-1';
  const edge=(match,a,b)=>!!match&&match.fromA===a&&match.fromB===b;
  const sourceEdgesValid=Array.from({length:4},(_,i)=>edge(laterById.get('R8-'+(i+1)),'R16-'+(i*2+1),'R16-'+(i*2+2))).every(Boolean)&&
   Array.from({length:2},(_,i)=>edge(laterById.get('R4-'+(i+1)),'R8-'+(i*2+1),'R8-'+(i*2+2))).every(Boolean)&&
   edge(laterById.get('R2-1'),'R4-1','R4-2')&&edge(graph?.thirdPlace,'R4-1','R4-2');
  const sections=await evaluate("(()=>[...document.querySelectorAll('.series4-section-list > section')].map(section=>({heading:section.querySelector('h2')?.innerText.trim(),rows:[...section.querySelectorAll('.series4-knockout-list article')].map(article=>[...article.querySelectorAll('.series4-side bdi')].map(slot=>slot.innerText.trim()))})))()");
  const headingToStage={'یک‌هشتم نهایی':'R16','یک‌چهارم نهایی':'R8','نیمه‌نهایی':'R4','رده‌بندی':'THIRD','فینال':'R2'};
  const visibleByStage=Object.fromEntries(sections.map(section=>[headingToStage[section.heading],section.rows]));
  const scores=new Map((publicData?.scores||[]).map(score=>[score.match_id,score]));
  const participants=new Map();
  const unresolvedPlaceholder=/^نفر\s+(?:اول|دوم)\s+گروه\s+[A-H]$/;
  firstRound.forEach((match,index)=>{
   const pair=bracketSlots[index]||[];
   participants.set(match.id,[pair[0]&&!unresolvedPlaceholder.test(pair[0])?pair[0]:null,pair[1]&&!unresolvedPlaceholder.test(pair[1])?pair[1]:null]);
  });
  const resolvedFeederSlots=[];
  const unresolvedFeederSlots=[];
  const sourceMatchesSlots=(matches,stage,isLoser=false)=>{
   const visible=visibleByStage[stage]||[];
   if(visible.length!==matches.length)return false;
   let allMatch=true;
   matches.forEach((match,index)=>{
    const sourceIds=[match.fromA,match.fromB];
    const expected=sourceIds.map(sourceId=>{
     const pair=participants.get(sourceId);
     const score=scores.get(sourceId);
     let player=null;
     if(pair&&score&&pair[0]&&pair[1]&&score.score_a!==score.score_b){
      const aWon=score.score_a>score.score_b;
      player=pair[(aWon!==isLoser)?0:1];
     }
     if(player)resolvedFeederSlots.push({sourceId,player});
     else unresolvedFeederSlots.push(sourceId);
     return player||((isLoser?'بازندهٔ بازی ':'برندهٔ بازی ')+sourceId);
    });
    const actual=visible[index]||[];
    if(actual.length!==2||actual[0]!==expected[0]||actual[1]!==expected[1])allMatch=false;
    // Store A/B participants in slot order. Source scores are applied exactly
    // once, when a downstream winner or loser is requested.
    participants.set(match.id,expected.map(label=>label.startsWith('برندهٔ بازی ')||label.startsWith('بازندهٔ بازی ')?null:label));
   });
   return allMatch;
  };
  const laterByStage={R8:laterMatches.filter(match=>match.id.startsWith('R8-')),R4:laterMatches.filter(match=>match.id.startsWith('R4-')),R2:laterMatches.filter(match=>match.id.startsWith('R2-'))};
  const stageChecks=[
   sourceMatchesSlots(laterByStage.R8,'R8'),
   sourceMatchesSlots(laterByStage.R4,'R4'),
   sourceMatchesSlots(laterByStage.R2,'R2'),
   sourceMatchesSlots(graph?.thirdPlace?[graph.thirdPlace]:[],'THIRD',true),
  ];
  const sourceSlotsMatch=stageChecks.every(Boolean);
  const feederCountValid=resolvedFeederSlots.length+unresolvedFeederSlots.length===16;
  const feederCheck=graphIdsValid&&sourceEdgesValid&&sourceSlotsMatch&&feederCountValid;
  report.series4BracketState={graphIdsValid,sourceEdgesValid,sourceSlotsMatch,feederCountValid,stageChecks,resolvedFeederSlotCount:resolvedFeederSlots.length,unresolvedFeederSlotCount:unresolvedFeederSlots.length,viewsMatch,bracketValid};
  report.checks.push({name:'public bracket preserves source IDs and maps resolved and unresolved feeders to the correct player slots',pass:feederCheck&&bracketValid&&viewsMatch,detail:report.series4BracketState});
 }
 }
 report.screenshots.push(await screenshot('series4-current-viewport'));
 const back=await cdp('Page.navigate',{url:new URL('/#temporary-competition-entry',base).href},sessionId); await delay(600); report.competitionDirectory={url:await evaluate('location.href'),title:await evaluate('document.title')};
 report.blockedWrites=await evaluate('window.__r140BlockedWrites||[]');
 // PostgREST invokes read-only public RPCs with HTTP POST. Permit only this exact, reviewed RPC allowlist; every other POST/mutation remains a failure.
 const unsafeApi=report.apiRequests.filter(x=>x.method!=='GET'&&x.method!=='HEAD'&&x.method!=='OPTIONS'&&!(x.method==='POST'&&((x.path.startsWith('/rest/v1/rpc/')&&['plato_temp_public_series4_active','plato_temp_public_series4_archive','plato_public_prediction_archive','plato_public_prediction_series_status','plato_temp_public_archive_status','series4_public_prediction_campaigns','plato_temp_public_series3_active','tournament_knockout_public_index','tournament_public_experience','weekly_game_poll_get','rewards_challenge_public','plato_king_public_summary'].includes(x.path.split('/').pop()))||x.path==='/storage/v1/object/list/series3-slides')));
 report.checks.push({name:'production-backed browser stayed read-only',pass:report.blockedWrites.length===0&&unsafeApi.length===0,detail:{blocked:report.blockedWrites,unsafeApi}});

} catch(error) { report.fatal=String(error?.stack||error); }
finally {
 report.failedRequests=report.failedRequests.slice(0,50); report.httpResponses=report.httpResponses.slice(0,50);
 const json=JSON.stringify(report,null,2); await writeFile(`${outDir}/report.json`,json); console.log(json);
 child.kill('SIGTERM'); await delay(100); try { await rm(profile,{recursive:true,force:true}); } catch {}
}
if(report.fatal||report.checks.some(c=>!c.pass)) process.exitCode=1;
