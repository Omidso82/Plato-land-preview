import React,{useCallback,useEffect,useState} from 'react';
import {supabase} from './supabase';
import {scoreOptions,actualOption,validConfig,type ExactScore,walkoverResult} from './exactScore';
import {isoToJalaliInput,jalaliInputToIso} from './predictionDateTime';
import JalaliDateTimePicker from './JalaliDateTimePicker';
import {series4KnockoutStages} from './series4Knockout';
import {resolveSeries4PredictionParticipants,series4ExactScoringParticipants,series4PredictionParticipantId} from './series4PredictionParticipants';
import {series4PublicationGate} from './series4PredictionPublication';
import {resolveLockedGroupPlacements,resolveSeries3BracketSlots} from './series3BracketProgression';
import type {Series3GroupFixture,Series3KnockoutResult} from './series3BracketProgression';
import {projectSeries4Knockout} from './series4KnockoutProjection';
import {resolveCurrentPlatoIds} from './playerIdDisplay';

type Campaign={id:string;slug:string;title:string;description:string;campaign_type:'champion'|'match_predictions'|'custom';event_key:string;status:'draft'|'published'|'closed'|'archived';is_open:boolean;opens_at:string|null;closes_at:string|null;questions:any[];prize_rules:any;scoring_rules:any;winner_rules:any;public_config:any;created_at:string;updated_at:string;};
type QuestionDraft={label:string;optionsText:string;actualAnswer?:string;};
type MatchChoice={key:string;stage:string;matchDate:string|null;label:string;options:string[];matchId?:string;roundNo?:number;};
const freshQuestion=():QuestionDraft=>({label:'',optionsText:''});
const input:React.CSSProperties={width:'100%',padding:11,background:'#0c0d0f',border:'1px solid #66532f',borderRadius:8,color:'#f7edda',boxSizing:'border-box',font:'inherit'};
const labelStyle:React.CSSProperties={display:'grid',gap:6,color:'#ead9b7',fontSize:14,fontWeight:600};
const hint:React.CSSProperties={color:'#bdb19a',fontSize:12,lineHeight:1.8,fontWeight:400};
const btn:React.CSSProperties={border:'1px solid #a98239',borderRadius:8,padding:'11px 15px',background:'#b48b43',color:'#17130b',fontWeight:800,cursor:'pointer',minHeight:44,fontFamily:'inherit'};
const secondary:React.CSSProperties={...btn,background:'#202124',color:'#f0dfbd',borderColor:'#62502f'};
const card:React.CSSProperties={display:'grid',gap:12,padding:14,border:'1px solid #4d422d',borderRadius:10,background:'#101112'};
export default function PredictionCampaignManager({series4=false,seriesNumber,seriesName:configuredSeriesName,lifecycleStatus}:{series4?:boolean;seriesNumber?:number;seriesName?:string;lifecycleStatus?:string}={}){
 const currentSeriesNumber=seriesNumber??(series4?4:3);
 const eventKey='series'+currentSeriesNumber;
 const isFutureSeries=currentSeriesNumber!==3&&currentSeriesNumber!==4;
 const [view,setView]=useState<'list'|'form'|'responses'|'results'>('list');
 const [series4Public,setSeries4Public]=useState(false);
 const [seriesArchived,setSeriesArchived]=useState<boolean|null>(null);
 useEffect(()=>{let live=true;async function refresh(){const r=await supabase?.rpc('plato_public_prediction_series_status',{p_event_key:eventKey});if(live)setSeriesArchived(r&&!r.error&&r.data?String(r.data.lifecycle_status)==='archived':null);}void refresh();window.addEventListener('focus',refresh);return()=>{live=false;window.removeEventListener('focus',refresh)}},[eventKey]);
 useEffect(()=>{
   if(!series4||!supabase)return;
   let active=true;
   void supabase.rpc('series4_public_features_status').then(({data,error})=>{
     if(active)setSeries4Public(!error&&data===true);
   });
   return ()=>{active=false;};
 },[series4]);
 const seriesName=configuredSeriesName||(currentSeriesNumber===3?'سری سوم':currentSeriesNumber===4?'سری چهارم':`سری ${currentSeriesNumber.toLocaleString('fa-IR')}`);
 const [rows,setRows]=useState<Campaign[]>([]),[loading,L]=useState(true),[busy,B]=useState(false),[error,E]=useState(''),[notice,N]=useState('');
 const [id,setId]=useState(''),[title,setTitle]=useState(''),[description,setDescription]=useState(''),[kind,setKind]=useState<Campaign['campaign_type']>('champion'),[status,setStatus]=useState<Campaign['status']>('draft'),[isOpen,setIsOpen]=useState(false),[opensAt,setOpensAt]=useState(''),[closesAt,setClosesAt]=useState(''),[prize,setPrize]=useState('');
 const [scheduleCampaign,setScheduleCampaign]=useState<Campaign|null>(null);
 const [reopenCampaign,setReopenCampaign]=useState<Campaign|null>(null);
 const [reopenUntil,setReopenUntil]=useState('');
 const [reopenNow,setReopenNow]=useState(()=>Date.now());
 useEffect(()=>{
  const timer=window.setInterval(()=>setReopenNow(Date.now()),1000);
  return ()=>window.clearInterval(timer);
 },[]);
 const [exact,setExact]=useState(false),[target,setTarget]=useState(5);
 const [questions,setQuestions]=useState<QuestionDraft[]>([freshQuestion()]),[answerType,setAnswerType]=useState<'select'|'text'|'number'>('select');
 const [matchChoices,setMatchChoices]=useState<MatchChoice[]>([]),[selectedMatches,setSelectedMatches]=useState<MatchChoice[]>([]),[matchStageFilter,setMatchStageFilter]=useState('all'),[groupRoundFilter,setGroupRoundFilter]=useState('all'),[matchesLoading,setMatchesLoading]=useState(false),[matchesError,setMatchesError]=useState('');
 const [roster,setRoster]=useState<string[]>([]),[selectedCandidates,setSelectedCandidates]=useState<string[]>([]),[candidateText,setCandidateText]=useState(''),[manualMatchText,setManualMatchText]=useState(''),[manualMatchAnswers,setManualMatchAnswers]=useState<Record<string,string>>({}),[rosterLoading,setRosterLoading]=useState(false),[rosterError,setRosterError]=useState('');
 const [reportCampaign,setReportCampaign]=useState<Campaign|null>(null),[entries,setEntries]=useState<any[]>([]),[reportLoading,setReportLoading]=useState(false),[reportError,setReportError]=useState('');
 const [reportSlots,setReportSlots]=useState<Record<string,string>>({});
 const [scoringOpen,setScoringOpen]=useState(false),[scoringLoading,setScoringLoading]=useState(false),[scoringError,setScoringError]=useState(''),[scoringRows,setScoringRows]=useState<any[]>([]);
 const [selectedScoringPlayer,setSelectedScoringPlayer]=useState<string|null>(null),[selectedScoringCampaign,setSelectedScoringCampaign]=useState<Campaign|null>(null);
 const load=useCallback(async()=>{if(!supabase){L(false);E('اتصال سامانه در دسترس نیست.');return;}L(true);E('');const query=supabase.from('plato_land_prediction_campaigns').select('*');const r=await query.eq('event_key',eventKey).order('created_at',{ascending:false});if(r.error)E(r.error.message);else setRows((r.data||[]) as Campaign[]);L(false)},[eventKey]);
 useEffect(()=>{void load()},[load]);
 useEffect(()=>{if(kind==='champion')void loadRoster();if(kind==='match_predictions')void loadMatchChoices()},[kind]);
 async function loadMatchChoices(){
  if(!supabase)return;
  setMatchesLoading(true);setMatchesError('');
  try{
   if(isFutureSeries){setMatchChoices([]);setMatchesError('بازی‌ها را در کادر زیر به شکل «مرحله | بازیکن اول | بازیکن دوم» وارد کن.');return;}
   if(series4){
    const [fixtures,draw,scores,schedule]=await Promise.all([
     supabase.from('plato_land_series4_group_match_results')
      .select('match_id,match_date,round_no,group_name,match_no,player_a_plato_id,player_b_plato_id')
      .order('match_date').order('round_no').order('group_name').order('match_no'),
     supabase.from('plato_land_series4_knockout_draw').select('bracket').maybeSingle(),
     supabase.from('plato_land_series4_knockout_scores').select('match_id,score_a,score_b'),
     supabase.from('plato_land_series4_knockout_schedule').select('dates').maybeSingle(),
    ]);
    const failure=fixtures.error||draw.error||scores.error||schedule.error;
    if(failure)throw failure;
    const rawChoices:MatchChoice[]=(fixtures.data??[]).map(match=>({
     key:'group_'+match.match_id,matchId:match.match_id,stage:'مرحله گروهی',
     matchDate:match.match_date,roundNo:match.round_no,
     label:'گروه '+match.group_name+' · '+match.player_a_plato_id+' مقابل '+match.player_b_plato_id,
     options:[match.player_a_plato_id,match.player_b_plato_id],
    }));
    if(draw.data?.bracket){
     const players=resolveSeries4PredictionParticipants(draw.data.bracket,scores.data??[]);
     for(const [id,[a,b]] of players){
      if(!a||!b)continue;
      const stage=id.split('-')[0];
      const label=series4KnockoutStages[stage];
      rawChoices.push({key:'knockout_'+id,matchId:id,stage:label,matchDate:schedule.data?.dates?.[stage]??null,
       label:label+' · '+a+' مقابل '+b,options:[a,b]});
     }
    }
    const currentIds=await resolveCurrentPlatoIds(supabase,rawChoices.flatMap(choice=>choice.options));
    const currentId=(value:string)=>currentIds.get(value.trim().toLowerCase())||value;
    const choices=rawChoices.map(choice=>{const options=choice.options.map(currentId);return {...choice,options,label:choice.label.replace(choice.options[0]+' مقابل '+choice.options[1],options[0]+' مقابل '+options[1])};});
    setMatchChoices(choices);
    return;
   }
   const [fixtures,bracket,groupResults,knockoutResults]=await Promise.all([
    supabase.from('plato_land_series3_public_fixtures')
     .select('match_id,match_date,round_no,group_name,match_no,player_a_plato_id,player_b_plato_id')
     .eq('event_key','series3').order('match_date').order('round_no').order('group_name').order('match_no'),
    supabase.from('plato_land_series3_knockout_draws')
     .select('bracket_snapshot').eq('event_key','series3').maybeSingle(),
    supabase.from('plato_land_series3_group_match_results')
     .select('match_id,group_name,player_a_registration_id,player_a_plato_id,player_b_registration_id,player_b_plato_id,result_status,score_a,score_b')
     .eq('event_key','series3'),
    supabase.from('plato_land_series3_knockout_match_results')
     .select('match_id,player_a_plato_id,player_b_plato_id,score_a,score_b,result_status')
     .eq('event_key','series3'),
   ]);
   if(fixtures.error)throw fixtures.error;
   if(bracket.error)throw bracket.error;
   if(groupResults.error)throw groupResults.error;
   if(knockoutResults.error)throw knockoutResults.error;
   const choices:MatchChoice[]=(fixtures.data||[]).map((m:any)=>({
    key:'group_'+m.match_id,matchId:m.match_id,stage:'مرحله گروهی',roundNo:Number(m.round_no),matchDate:m.match_date,
    label:'دور '+(['','اول','دوم','سوم'][Number(m.round_no)]||m.round_no)+' · گروه '+m.group_name+' · بازی '+m.match_no+' · '+m.player_a_plato_id+' مقابل '+m.player_b_plato_id,
    options:[m.player_a_plato_id,m.player_b_plato_id],
   }));
   const snap=bracket.data?.bracket_snapshot;
   if(snap){
    const placements=resolveLockedGroupPlacements((groupResults.data||[]) as Series3GroupFixture[]);
    const actualThirdQualifiers=(Array.isArray(snap.tokens)?snap.tokens:[])
     .filter((token:any)=>token.source==='third'&&Boolean(token.group)&&!String(token.id).startsWith('3-BEST-'));
    const resolvedSlots=resolveSeries3BracketSlots(
     snap,
     placements,
     actualThirdQualifiers,
     (knockoutResults.data||[]) as Series3KnockoutResult[],
    );
    const rounds:[string,string,string][]=[
     ['round32','یک‌شانزدهم نهایی','round32'],
     ['round16','یک‌هشتم نهایی','round16'],
     ['quarterfinals','یک‌چهارم نهایی','quarterfinals'],
     ['semifinals','نیمه‌نهایی','semifinals'],
     ['thirdPlace','رده‌بندی','thirdPlace'],
     ['final','فینال','final'],
    ];
    for(const [key,title,prop] of rounds){
     const list=Array.isArray(snap[prop])?snap[prop]:(key==='thirdPlace'?[{id:'TP-1',a:{label:'بازنده نیمه‌نهایی ۱'},b:{label:'بازنده نیمه‌نهایی ۲'}}]:[]);
     list.forEach((m:any,index:number)=>{
      const resolved=resolvedSlots[m.id];
      const a=resolved?.a?.token?.label||m?.a?.label;
      const b=resolved?.b?.token?.label||m?.b?.label;
      if(a&&b)choices.push({
       key:key+'_'+m.id,stage:title,matchDate:null,
       label:title+' · بازی '+(index+1)+' · '+a+' مقابل '+b,
       options:[a,b],matchId:m.id,
      });
     });
    }
   }else{
    setMatchesError('بازی‌های گروهی دریافت شدند؛ قرعه رسمی حذفی سری سوم هنوز در دسترس نیست.');
   }
   setMatchChoices(choices);
   const refreshedByKey=new Map<string,MatchChoice>(choices.map(choice=>[choice.key,choice]));
   setSelectedMatches(current=>current.map(selected=>refreshedByKey.get(selected.key)||selected));
  }catch(e:any){
   setMatchesError(e.message||'دریافت فهرست بازی‌ها ناموفق بود.');
  }finally{
   setMatchesLoading(false);
  }
 }
 async function loadRoster(){if(!supabase)return;setRosterLoading(true);setRosterError('');try{if(isFutureSeries){setRoster([]);setSelectedCandidates([]);return;}const q=await supabase.from(series4?'plato_land_series4_registration_requests':'plato_land_series3_registration_requests').select('id,plato_id').eq('registration_status','main').order('created_at',{ascending:true});if(q.error)throw q.error;let ids=[...new Set((q.data||[]).map((x:any)=>String(x.plato_id||'').trim()).filter(Boolean))];if(series4){const entries=await supabase.from('plato_land_temp_player_entries').select('registration_id,player_id').eq('event_key','series4');if(entries.error)throw entries.error;const registry=await supabase.from('plato_land_temp_players').select('id,plato_id').in('id',[...new Set((entries.data||[]).map((x:any)=>x.player_id))]);if(registry.error)throw registry.error;const byPlayer=new Map((registry.data||[]).map((x:any)=>[String(x.id),String(x.plato_id)]));const byRegistration=new Map((entries.data||[]).map((x:any)=>[String(x.registration_id),byPlayer.get(String(x.player_id))]));const aliases=new Map<string,string>();for(const row of q.data||[]){const current=byRegistration.get(String(row.id));if(!current)throw Error('ارتباط بازیکن با بانک مرکزی یافت نشد.');aliases.set(String(row.plato_id).trim().toLowerCase(),current);}ids=[...new Map([...aliases.values()].map(x=>[x.toLowerCase(),x])).values()];setSelectedCandidates(current=>current.length?[...new Set(current.map(x=>aliases.get(x.trim().toLowerCase())||ids.find(id=>id.toLowerCase()===x.trim().toLowerCase())).filter((x):x is string=>!!x))]:ids);}else setSelectedCandidates(current=>current.length?current:ids);setRoster(ids);}catch(e:any){setRosterError(e.message||'دریافت بازیکنان فعال ناموفق بود.');}finally{setRosterLoading(false);}}
 function clearForm(){setExact(false);setTarget(5);setId('');setTitle('');setDescription('');setKind('champion');setStatus('draft');setIsOpen(false);setOpensAt('');setClosesAt('');setPrize('');setQuestions([freshQuestion()]);setAnswerType('select');setSelectedCandidates([]);setCandidateText('');setManualMatchText('');setManualMatchAnswers({});setSelectedMatches([]);setMatchStageFilter('all');setGroupRoundFilter('all');E('');}
 async function edit(r:Campaign){
  if(r.is_open){E('پیش‌بینی باز است؛ ابتدا آن را ببندید و سپس ویرایش کنید.');return;}
  if(r.questions?.some(q=>q.exactScore)){
    if(r.status==='archived'||r.public_config?.result?.status==='published'){E('پیش‌بینی بایگانی‌شده یا دارای نتیجه منتشرشده قابل تغییر نیست.');return;}
    setScheduleCampaign(r);setOpensAt(isoToJalaliInput(r.opens_at));setClosesAt(isoToJalaliInput(r.closes_at));E('');N('');return;
  }
  const keyResult=await supabase?.rpc('plato_owner_prediction_answer_keys',{p_campaign_id:r.id});
  if(keyResult?.error){E('پاسخ‌های نهایی برای ویرایش دریافت نشد.');return;}
  const answerKeys=(keyResult?.data||{}) as Record<string,string>;
  setView('form');setExact(false);const qs=(r.questions||[]).filter((q:any)=>q.id!=='champion');setId(r.id);setTitle(r.title||'');setDescription(r.description||'');setKind(r.campaign_type);setStatus(r.status);setIsOpen(r.is_open);setOpensAt(isoToJalaliInput(r.opens_at));setClosesAt(isoToJalaliInput(r.closes_at));setPrize(typeof r.prize_rules?.description==='string'?r.prize_rules.description:'');
  setQuestions(qs.length?qs.filter((q:any)=>!q.match).map((q:any)=>({label:q.label||'',optionsText:Array.isArray(q.options)?q.options.join('\n'):'',actualAnswer:answerKeys[q.id]||''})):[freshQuestion()]);
  setAnswerType(qs[0]?.type==='text'||qs[0]?.type==='number'?qs[0].type:'select');
  const champion=(r.questions||[]).find((q:any)=>q.id==='champion');setSelectedCandidates(Array.isArray(champion?.options)?champion.options:[]);setCandidateText(Array.isArray(champion?.options)?champion.options.join('\n'):'');
  setSelectedMatches(qs.filter((q:any)=>q.match).map((q:any)=>({key:q.match.key,stage:q.match.stage,matchDate:q.match.matchDate||null,label:q.label,options:q.options||[],matchId:q.match.matchId||undefined,roundNo:q.match.roundNo||undefined})));
  setManualMatchText(qs.filter((q:any)=>q.match).map((q:any)=>[q.match.stage||'مسابقه',q.options?.[0]||'',q.options?.[1]||''].join(' | ')).join('\n'));
  setManualMatchAnswers(Object.fromEntries(qs.filter((q:any)=>q.match).map((q:any)=>[q.match.key,answerKeys[q.id]||''])));
  if(r.campaign_type==='match_predictions')void loadMatchChoices();E('');N('');
}
async function save(e:React.FormEvent){e.preventDefault();if(seriesArchived!==false){E('سری آرشیوشده یا وضعیت نامشخص است.');return;}if(!supabase)return;B(true);E('');N('');try{const {data:{user},error:authErr}=await supabase.auth.getUser();if(authErr)throw authErr;if(!user)throw Error('برای مدیریت پیش‌بینی باید با حساب مالک وارد شوید.');if(!title.trim())throw Error('عنوان پیش‌بینی را وارد کنید.');const startIso=opensAt?jalaliInputToIso(opensAt):null;const endIso=closesAt?jalaliInputToIso(closesAt):null;if(startIso&&endIso&&Date.parse(endIso)<=Date.parse(startIso))throw Error('زمان پایان باید بعد از زمان شروع باشد.');let builtQuestions:any[]=[];if(kind==='champion'){const candidates=isFutureSeries?candidateText.split('\n').map(x=>x.trim()).filter(Boolean):selectedCandidates;if(!candidates.length)throw Error('حداقل یک بازیکن فعال را برای نامزدی انتخاب کنید.');builtQuestions=[{id:'champion',label:'قهرمان '+seriesName+' را انتخاب کنید',type:'select',required:true,options:candidates}];}else if(kind==='match_predictions'){let matches=selectedMatches;if(isFutureSeries){matches=manualMatchText.split('\n').map((line,index)=>{const [stage,a,b]=line.split('|').map(x=>x.trim());if(!stage||!a||!b)throw Error('بازی '+(index+1)+' را به شکل «مرحله | بازیکن اول | بازیکن دوم» کامل کن.');return {key:'manual_'+(index+1),matchId:'manual_'+(index+1),stage,matchDate:null,label:stage+' · '+a+' مقابل '+b,options:[a,b]};});}if(!matches.length)throw Error('حداقل یک بازی را برای پیش‌بینی انتخاب کنید.');if(exact&&(matches.length!==1||!matches[0].matchId||!validConfig({players:matches[0].options as [string,string],target})))throw Error('یک مسابقه و امتیاز پایان معتبر انتخاب کنید.');builtQuestions=matches.map(m=>({id:'match_'+m.key,label:m.label,type:'select',required:true,options:exact?scoreOptions({players:m.options as [string,string],target}):m.options,...(exact?{exactScore:{players:m.options,target}}:{}),...(isFutureSeries?{actualAnswer:manualMatchAnswers[m.key]||''}:{}),match:{key:m.key,stage:m.stage,matchDate:m.matchDate,matchId:m.matchId||null,roundNo:m.roundNo||null}}));}else{builtQuestions=questions.map((q,index)=>{if(!q.label.trim())throw Error('متن سؤال '+(index+1)+' را وارد کنید.');const options=q.optionsText.split('\n').map(x=>x.trim()).filter(Boolean);if(answerType==='select'&&options.length<2)throw Error('برای سؤال '+(index+1)+' حداقل دو گزینه در خط‌های جدا وارد کنید.');return {id:'question_'+(index+1),label:q.label.trim(),type:answerType,required:true,...(answerType==='select'?{options}:{}),...(isFutureSeries?{actualAnswer:q.actualAnswer||''}:{})};});}
 const actualAnswerKeys=Object.fromEntries(builtQuestions.filter(q=>typeof q.actualAnswer==='string'&&q.actualAnswer.trim()).map(q=>[q.id,q.actualAnswer.trim()]));builtQuestions=builtQuestions.map(({actualAnswer,...question})=>question);const slug=id?rows.find(r=>r.id===id)?.slug:('prediction-'+Date.now().toString(36));
 if(series4&&status==='published'&&!series4Public)throw Error('انتشار پیش‌بینی سری چهارم در حال حاضر غیرفعال است.');if(series4&&isOpen&&status!=='published')throw Error('برای بازکردن پاسخ‌گیری، ابتدا وضعیت را منتشرشده انتخاب کنید.');
 const payload={slug,title:title.trim(),description:description.trim(),campaign_type:kind,event_key:eventKey,status,is_open:isOpen,opens_at:startIso,closes_at:endIso,questions:builtQuestions,prize_rules:prize.trim()?{description:prize.trim()}: {},scoring_rules:id?rows.find(r=>r.id===id)?.scoring_rules||{}:{},winner_rules:id?rows.find(r=>r.id===id)?.winner_rules||{}:{},public_config:id?rows.find(r=>r.id===id)?.public_config||{}:{},created_by:user.id,updated_at:new Date().toISOString()};
 let result:any;if(id){result=await supabase.from('plato_land_prediction_campaigns').update(payload).eq('id',id).eq('event_key',eventKey).select('id').single();}else{result=await supabase.from('plato_land_prediction_campaigns').insert(payload).select('id').single();}if(result.error)throw result.error;const savedCampaignId=id||result.data?.id;if(!payload.is_open){const keysResult=await supabase.rpc('plato_owner_replace_prediction_answer_keys',{p_campaign_id:savedCampaignId,p_answers:actualAnswerKeys});if(keysResult.error)throw keysResult.error;}N(id?'تغییرات پیش‌بینی ذخیره شد.':'پیش‌بینی جدید ذخیره شد.');clearForm();setView('list');await load();}catch(e:any){E(e.message||'ذخیره پیش‌بینی انجام نشد.');}finally{B(false);}}
 async function saveSchedule(){if(seriesArchived!==false)return;if(!supabase||!scheduleCampaign)return;B(true);E('');try{const start=opensAt?jalaliInputToIso(opensAt):null;const end=closesAt?jalaliInputToIso(closesAt):null;if(!end||Date.parse(end)<=Date.now()||(start&&Date.parse(start)>=Date.parse(end)))throw Error('زمان پایان معتبر و آینده را انتخاب کنید.');const r=scheduleCampaign;const result=await supabase.from('plato_land_prediction_campaigns').update({opens_at:start,closes_at:end,updated_at:new Date().toISOString()}).eq('id',r.id).eq('event_key',r.event_key).eq('updated_at',r.updated_at).select('id').single();if(result.error)throw result.error;setScheduleCampaign(null);N('زمان‌بندی ذخیره شد؛ برای بازگشایی دکمه باز کردن را بزنید.');await load();}catch(e:any){E(e.message||'ذخیره زمان‌بندی ناموفق بود.');}finally{B(false);}}
 function canReopen(r:Campaign,now:number) {
  return r.event_key===eventKey&&seriesArchived===false&&(!series4||series4Public)
   &&r.public_config?.result?.status!=='published'
   &&(!r.opens_at||Date.parse(r.opens_at)<=now)
   &&(r.status==='closed'||(r.status==='published'&&(!r.is_open||Boolean(r.closes_at&&Date.parse(r.closes_at)<=now))));
 }
 async function confirmReopen(){
  const campaign=reopenCampaign;
  if(!supabase||busy||!campaign||!canReopen(campaign,Date.now()))return;
  B(true);E('');N('');
  try{
   const deadline=jalaliInputToIso(reopenUntil);
   if(!deadline||Date.parse(deadline)<=Date.now())throw Error('مهلت پایان آینده را وارد کنید.');
   const result=await supabase.rpc('plato_owner_reopen_prediction',{
    p_campaign_id:campaign.id,p_event_key:eventKey,
    p_expected_updated_at:campaign.updated_at,p_closes_at:deadline,
   });
   if(result.error)throw result.error;
   setReopenCampaign(null);setReopenUntil('');
   await load();N('پیش‌بینی تا مهلت جدید باز شد.');
  }catch(e:any){E(e.message||'بازگشایی انجام نشد.');}
  finally{B(false);}
 }
 async function toggle(r:Campaign,open:boolean){
 if(open&&r.closes_at&&Date.parse(r.closes_at)<=Date.now()){E('مهلت قبلی گذشته است؛ ابتدا زمان پایان را ویرایش کنید.');return;}
 if(open&&r.questions?.some(q=>q.exactScore)&&r.public_config?.result?.status==='published'){E('پیش‌بینی نتیجه دقیق پس از اعلام نتیجه قابل بازگشایی نیست.');return;}
  if(!supabase||(open&&seriesArchived!==false)||(series4&&open&&(!series4Public||r.public_config?.result?.status==='published')))return;
  B(true);E('');
  try{
   const query=supabase.from('plato_land_prediction_campaigns').update({
    is_open:open,status:open?'published':series4?'published':r.status==='published'?'closed':r.status,
    updated_at:new Date().toISOString(),
   }).eq('id',r.id);
   const result=await query.eq('event_key',eventKey).select('id').single();
   if(result.error)throw result.error;
   N(open?'پیش‌بینی باز شد.':'پیش‌بینی بسته شد.');await load();
  }catch(e:any){E(e.message||'تغییر وضعیت انجام نشد.');}
  finally{B(false);}
 }
 async function archive(r:Campaign){if(!supabase)return;B(true);E('');try{const query=supabase.from('plato_land_prediction_campaigns').update({status:'archived',is_open:false,updated_at:new Date().toISOString()}).eq('id',r.id).eq('event_key',eventKey).select('id').single();const x=await query;if(x.error)throw x.error;N('پیش‌بینی بایگانی شد؛ اطلاعات آن حذف نشد.');await load();}catch(e:any){E(e.message||'بایگانی انجام نشد.');}finally{B(false);}}
 async function loadEntries(r:Campaign){if(!supabase)return;setView('responses');setReportCampaign(r);setReportLoading(true);setReportError('');setEntries([]);setReportSlots({});try{const {data:{user},error:authError}=await supabase.auth.getUser();if(authError)throw authError;if(!user)throw Error('برای مشاهده گزارش باید با حساب مالک وارد شوید.');const q=await supabase.from('plato_land_prediction_entries').select('id,voter_plato_id,response,score,result_status,result_note,submitted_at,evaluated_at').eq('campaign_id',r.id).or('result_status.is.null,result_status.neq.disqualified').order('submitted_at',{ascending:false});if(q.error)throw q.error;setEntries(q.data||[]);if(series4&&r.campaign_type==='match_predictions'){const {data,error}=await supabase.rpc('plato_temp_public_series4_active');if(!error&&data?.active===true&&data.bracket){const slots=data.bracket.resolvedSlots||{};const mapped:Record<string,string>={};for(const match of projectSeries4Knockout(data.bracket,data.scores||[],data.fixtures||[])){if(!/^R4-[12]$/.test(match.id)||!match.a||!match.b)continue;for(const question of r.questions||[]){if(question.match?.matchId!==match.id)continue;const options=question.options||[];if(options.length!==2||!options.every((id:string)=>/^[A-H][12]$/.test(id)))continue;const names=options.map((id:string)=>Object.hasOwn(slots,id)?slots[id]:undefined);if(names[0]&&names[1]&&names[0]!==names[1]&&names.every((name:string)=>[match.a,match.b].includes(name)))for(let i=0;i<2;i++)mapped[question.id+':'+options[i]]=names[i];}}setReportSlots(mapped);}}}catch(e:any){setReportError(e.message||'دریافت گزارش انجام نشد.');}finally{setReportLoading(false);}}
 async function loadScoring(campaign:Campaign){
  if(!supabase)return;
  setSelectedScoringCampaign(campaign);setSelectedScoringPlayer(null);setScoringLoading(true);setScoringError('');setScoringRows([]);
  try{
    const q=await supabase.from('plato_land_prediction_entries').select('id,campaign_id,voter_plato_id,response,submitted_at,result_status,result_note').eq('campaign_id',campaign.id).or('result_status.is.null,result_status.neq.disqualified').order('submitted_at',{ascending:true});
    if(q.error)throw q.error;
    const entries=q.data||[];
    const keyResult=await supabase.rpc('plato_owner_prediction_answer_keys',{p_campaign_id:campaign.id});if(keyResult.error)throw keyResult.error;const answerKeys=(keyResult.data||{}) as Record<string,string>;
    const fixtureById=new Map<string,any>();
    const series4SlotAliasToCurrentId=new Map<string,string>();
    if(campaign.campaign_type==='match_predictions'&&series4){
      const [fixtures,draw,scores]=await Promise.all([
        supabase.from('plato_land_series4_group_match_results').select('match_id,player_a_plato_id,player_b_plato_id,result_status,score_a,score_b').eq('event_key','series4'),
        supabase.from('plato_land_series4_knockout_draw').select('bracket').maybeSingle(),
        supabase.from('plato_land_series4_knockout_scores').select('match_id,score_a,score_b'),
      ]);
      const failure=fixtures.error||draw.error||scores.error;if(failure)throw failure;
      const bracket=draw.data?.bracket;
      const slotEntries=Object.entries((bracket?.resolvedSlots||{}) as Record<string,unknown>).filter((entry):entry is [string,string]=>typeof entry[1]==='string'&&Boolean(entry[1].trim()));
      const resolvedPlayers=bracket?resolveSeries4PredictionParticipants(bracket,scores.data||[]):new Map<string,[string|null,string|null]>();
      const allIds=[...(fixtures.data||[]).flatMap((fixture:any)=>[fixture.player_a_plato_id,fixture.player_b_plato_id]),...slotEntries.map(([,id])=>id),...[...resolvedPlayers.values()].flat()];
      const currentIds=await resolveCurrentPlatoIds(supabase,allIds.filter((value):value is string=>typeof value==='string'&&Boolean(value.trim())));
      const currentId=(value:string)=>currentIds.get(value.trim().toLowerCase())||value;
      for(const [slot,id] of slotEntries)series4SlotAliasToCurrentId.set(slot.trim().toLowerCase(),currentId(id));
      for(const fixture of fixtures.data||[])fixtureById.set(String(fixture.match_id),{...fixture,player_a_plato_id:currentId(String(fixture.player_a_plato_id||'')),player_b_plato_id:currentId(String(fixture.player_b_plato_id||''))});
      for(const score of scores.data||[]){
        const pair=resolvedPlayers.get(score.match_id);
        if(pair?.[0]&&pair?.[1]&&score.score_a!=null&&score.score_b!=null&&score.score_a!==score.score_b)
          fixtureById.set(String(score.match_id),{...score,player_a_plato_id:currentId(pair[0]),player_b_plato_id:currentId(pair[1]),result_status:'completed'});
      }
    }else if(campaign.campaign_type==='match_predictions'&&currentSeriesNumber===3){
      const [fixtures,knockout]=await Promise.all([
        supabase.from('plato_land_series3_public_fixtures').select('match_id,player_a_plato_id,player_b_plato_id,result_status,score_a,score_b').eq('event_key','series3'),
        supabase.from('plato_land_series3_knockout_match_results').select('match_id,player_a_plato_id,player_b_plato_id,result_status,score_a,score_b').eq('event_key','series3'),
      ]);
      if(fixtures.error)throw fixtures.error;if(knockout.error)throw knockout.error;
      for(const fixture of [...(fixtures.data||[]),...(knockout.data||[])])fixtureById.set(String(fixture.match_id),fixture);
    }
    const evaluations:any[]=[];
    for(const entry of entries){
      for(const question of campaign.questions||[]){
        const prediction=entry.response?.[question.id];
        const missingPrediction=prediction===undefined||prediction===null||prediction==='';
        if(missingPrediction&&campaign.campaign_type!=='match_predictions')continue;
        if(campaign.campaign_type==='match_predictions'){
          const matchId=question?.match?.matchId||question.id;
          let status='pending',actual='';
          if(isFutureSeries){
            actual=String(answerKeys[question.id]||'');
            if(actual)status=String(prediction).trim().toLowerCase()===actual.trim().toLowerCase()?'correct':'wrong';
          }else{
            const result=fixtureById.get(String(matchId));
            if(result?.result_status==='double_no_show')status='excluded';
            else if(result?.result_status==='completed'&&result.score_a!=null&&result.score_b!=null&&result.score_a!==result.score_b){
              actual=Number(result.score_a)>Number(result.score_b)?result.player_a_plato_id:result.player_b_plato_id;
              if(question.exactScore){const actualPlayers=[String(result.player_a_plato_id),String(result.player_b_plato_id)] as [string,string];const scoringPlayers=series4?series4ExactScoringParticipants(actualPlayers,(question.exactScore as ExactScore).players,series4SlotAliasToCurrentId):actualPlayers;actual=actualOption(question.exactScore as ExactScore,scoringPlayers,result.score_a,result.score_b)||'';status=actual?(prediction===actual?'correct':'wrong'):'pending';}
              else if(actual&&!missingPrediction){const options=Array.isArray(question.options)?question.options:[];const normalizedPrediction=series4?series4PredictionParticipantId(String(prediction),series4SlotAliasToCurrentId):String(prediction);const predictedSide=options.findIndex((option:string)=>series4?series4PredictionParticipantId(String(option),series4SlotAliasToCurrentId).trim().toLowerCase()===normalizedPrediction.trim().toLowerCase():String(option).trim().toLowerCase()===normalizedPrediction.trim().toLowerCase());const actualSide=String(actual).trim().toLowerCase()===String(result.player_a_plato_id||'').trim().toLowerCase()?0:String(actual).trim().toLowerCase()===String(result.player_b_plato_id||'').trim().toLowerCase()?1:-1;status=predictedSide>=0&&actualSide>=0?(predictedSide===actualSide?'correct':'wrong'):String(prediction).trim().toLowerCase()===String(actual).trim().toLowerCase()?'correct':'wrong';}
            }
          }
          evaluations.push({campaignId:campaign.id,campaignTitle:campaign.title,entryId:entry.id,platoId:entry.voter_plato_id,matchId,prompt:question.label,prediction,actual,status});
        }else if(campaign.campaign_type==='champion'){
          evaluations.push({campaignId:campaign.id,campaignTitle:campaign.title,entryId:entry.id,platoId:entry.voter_plato_id,matchId:question.id||'champion',prompt:question.label,prediction,actual:'',status:'pending',isChampion:true});
        }else{
          const actual=String(answerKeys[question.id]||'');
          const status=actual?(String(prediction).trim().toLowerCase()===actual.trim().toLowerCase()?'correct':'wrong'):'pending';
          evaluations.push({campaignId:campaign.id,campaignTitle:campaign.title,entryId:entry.id,platoId:entry.voter_plato_id,matchId:question.id,prompt:question.label||'پرسش',prediction,actual,status,isCustom:true});
        }
      }
    }
    setScoringRows(evaluations);setScoringOpen(true);
  }catch(e:any){setScoringError(e.message||'دریافت گزارش پیش‌بینی انجام نشد.');}finally{setScoringLoading(false);}
}
async function cancelExactWO(){const c=selectedScoringCampaign;if(!supabase||!c||!c.questions.some(q=>q.exactScore)||scoringLoading)return;if(c.status==='draft'||c.status==='archived'){setScoringError('فقط پیش‌بینی منتشرشده یا بسته‌شده قابل لغو است.');return;}if(c.public_config?.result?.status==='published'){setScoringError('نتیجه قبلاً منتشر شده است.');return;}if(!window.confirm('مسابقه برگزار نشده است؟ پیش‌بینی لغو و جایزه اعطا نمی‌شود.'))return;setScoringLoading(true);try{const result={...walkoverResult(new Set(scoringRows.map(x=>x.entryId)).size),published_at:new Date().toISOString()};const public_config={...c.public_config,result};const {error}=await supabase.from('plato_land_prediction_campaigns').update({public_config,is_open:false,status:'closed',updated_at:new Date().toISOString()}).eq('id',c.id).eq('event_key',eventKey).select('id').single();if(error)throw error;setSelectedScoringCampaign({...c,public_config,is_open:false,status:'closed'});await load();}catch(e:any){setScoringError(e.message||'لغو ناموفق بود.');}finally{setScoringLoading(false);}}
 async function publishScoringResult(){
  if(!supabase||!selectedScoringCampaign)return;
  const campaign=selectedScoringCampaign;
  if(campaign.is_open){setScoringError('ابتدا مهلت پیش‌بینی را ببندید.');return;}
  const series4Gate=series4?series4PublicationGate(campaign.status,campaign.is_open):null;
  if(series4Gate&&series4Gate.ok===false){setScoringError(series4Gate.reason==='responses_open'?'ابتدا مهلت پیش‌بینی را ببندید.':'فقط پیش‌بینی منتشرشده یا بسته‌شده قابل انتشار نتیجه است.');return;}
  if(campaign.questions.some(q=>q.exactScore)&&(campaign.public_config?.result?.cancelled_reason||!window.confirm('تأیید می‌کنید مسابقه واقعاً برگزار شده است؟')))return;
  let evaluationRows=scoringRows;
  let championResult='';
  if(campaign.campaign_type==='champion'){
    const answer=window.prompt('نام دقیق قهرمان رسمی را وارد کن تا پاسخ‌ها محاسبه شوند.');
    if(answer===null)return;
    championResult=answer.trim();
    if(!championResult){setScoringError('نام قهرمان را وارد کنید.');return;}
    evaluationRows=scoringRows.map(row=>({...row,actual:championResult,status:String(row.prediction||'').trim().toLowerCase()===championResult.toLowerCase()?'correct':'wrong',isChampion:false,isCustom:false,matchId:'champion'}));
  }
  const scoredRows=evaluationRows.filter(row=>!row.isChampion&&!row.isCustom||campaign.campaign_type==='custom');
  if(!scoredRows.length){setScoringError('برای این پیش‌بینی هنوز پاسخی وجود ندارد.');return;}
  const eligibleRows=scoredRows.filter(row=>row.status!=='excluded');
  if(eligibleRows.some(row=>row.status==='pending')){setScoringError('ابتدا پاسخ درست هر پرسش را مشخص کنید یا نتیجه مسابقه را ثبت کنید.');return;}
  const totals=new Map<string,number>();
  for(const row of eligibleRows){const key=String(row.platoId||'').trim();if(key)totals.set(key,(totals.get(key)||0)+(row.status==='correct'?1:0));}
  const sorted=[...totals.entries()].sort((a,b)=>b[1]-a[1]||a[0].localeCompare(b[0]));
  if(!sorted.length){setScoringError('شرکت‌کننده‌ای برای اعلام نتیجه پیدا نشد.');return;}
  const excludedPrizeIds=campaign.id==='1e22a91d-358d-4515-aa64-0dae7d397630'?['OMD82']:[];
  const prizeCandidates=sorted.filter(row=>!excludedPrizeIds.includes(row[0]));
  if(!prizeCandidates.length){setScoringError('برای انتخاب برنده جایزه، شرکت‌کننده واجد شرایطی پیدا نشد.');return;}
  const max=prizeCandidates[0][1];
  const exactMode=campaign.questions.some(q=>q.exactScore);
  const winners=prizeCandidates.filter(row=>row[1]===max&&(!exactMode||row[1]>0)).map(row=>row[0]);
  let prizeWinner=winners[0]||'';
  if(winners.length>1){const previous=campaign.public_config?.result?.prize_winner_plato_id;const choice=window.prompt('برنده قرعه‌کشی را با شماره انتخاب کنید:\n'+winners.map((winner,i)=>(i+1)+' - '+winner).join('\n'),winners.includes(previous)?String(winners.indexOf(previous)+1):'');if(choice===null)return;const index=Number(choice)-1;if(!choice.trim()||!Number.isInteger(index)||index<0||index>=winners.length){setScoringError('برنده قرعه‌کشی معتبر نیست.');return;}prizeWinner=winners[index];}
  const totalQuestions=new Set(eligibleRows.map(row=>row.matchId)).size;
  const excludedQuestions=new Set(scoredRows.filter(row=>row.status==='excluded').map(row=>row.matchId)).size;
  const result={status:'published',winner_plato_ids:winners,prize_winner_plato_id:prizeWinner,excluded_prize_winner_ids:excludedPrizeIds,correct_count:max,total_questions:totalQuestions,wrong_count:Math.max(0,totalQuestions-max),excluded_questions:excludedQuestions,total_participants:totals.size,total_predictions:eligibleRows.length,prize_description:campaign.prize_rules?.description||'',actual_answer:championResult||undefined,published_at:new Date().toISOString(),method:exactMode?'exact_score':campaign.campaign_type==='champion'?'official_champion':campaign.campaign_type==='custom'?'owner_answer_key':'most_correct_predictions'};
  const confirmed=window.confirm('نتیجه نهایی این پیش‌بینی برای نمایش عمومی منتشر شود؟\n\n'+(winners.join('، ')||'بدون برنده')+'\nبرنده جایزه: '+(prizeWinner||'ندارد')+'\nپاسخ درست: '+max+'\nجایزه: '+(result.prize_description||'ثبت نشده'));
  if(!confirmed)return;
  setScoringLoading(true);setScoringError('');
  try{
   const {data:{user},error:authError}=await supabase.auth.getUser();
   if(authError)throw authError;
   if(!user)throw Error('فقط مالک می‌تواند نتیجه نهایی را منتشر کند.');
   const nextConfig={...(campaign.public_config||{}),result};
   const updatedAt=new Date().toISOString();
   const updateFields:any={public_config:nextConfig,updated_at:updatedAt};
   if(series4)Object.assign(updateFields,{status:series4Gate?.ok===true?series4Gate.status:'closed',is_open:false});
   let updateQuery=supabase.from('plato_land_prediction_campaigns').update(updateFields).eq('id',campaign.id).eq('event_key',eventKey);
   if(series4)updateQuery=updateQuery.eq('updated_at',campaign.updated_at).eq('is_open',false).in('status',['published','closed']);
   const update=await updateQuery.select('id,status,is_open,updated_at,public_config').single();
   if(update.error)throw update.error;
   const persisted={...campaign,...update.data};
   setSelectedScoringCampaign(persisted);
   setRows(old=>old.map(row=>row.id===campaign.id?{...row,...persisted}:row));
   N('نتیجه نهایی پیش‌بینی برای نمایش عمومی منتشر شد.');
  }
  catch(e:any){setScoringError(e.message||'انتشار نتیجه نهایی انجام نشد.');}finally{setScoringLoading(false);}
}
 return <section dir="rtl" style={{marginTop:20,padding:'clamp(12px, 2vw, 18px)',border:'1px solid #9b783b',borderRadius:12,background:'#191a1c',color:'#f6e8c5'}}>
 <header style={{display:'flex',justifyContent:'space-between',gap:10,flexWrap:'wrap',alignItems:'center'}}><div><h2 style={{margin:'0 0 5px',fontSize:21}}>مدیریت پیش‌بینی‌ها</h2><p style={{margin:0,color:'#c9c0ad',fontSize:13}}>{series4?'پیش‌نویس پیش‌بینی بساز و زمان شروع و پایانش را تعیین کن.':'اینجا پیش‌بینی بساز، زمانش را تعیین کن و هر وقت خواستی آن را باز یا بسته کن.'}</p></div><button type="button" style={secondary} onClick={()=>void load()} disabled={busy}>تازه‌سازی فهرست</button></header>
 {error&&<p role="alert" style={{color:'#ffaaa0'}}>{error}</p>}{notice&&<p role="status" style={{color:'#c7e8b2'}}>{notice}</p>}
 <nav aria-label="بخش‌های مدیریت پیش‌بینی" style={{display:'grid',gridTemplateColumns:'repeat(auto-fit,minmax(min(100%,150px),1fr))',gap:10,marginTop:16}}>{([{key:'list',title:'فهرست پیش‌بینی‌ها',desc:'مدیریت و وضعیت انتشار'},{key:'form',title:'ساخت پیش‌بینی',desc:'ایجاد و ویرایش'},{key:'responses',title:'گزارش پاسخ‌ها',desc:'سوابق شرکت‌کنندگان'},{key:'results',title:'نتایج و رتبه‌بندی',desc:'ارزیابی و اعلام برندگان'}] as {key:typeof view;title:string;desc:string}[]).map(item=><button key={item.key} type="button" aria-pressed={view===item.key} onClick={()=>setView(item.key)} style={{...(view===item.key?btn:secondary),textAlign:'right',padding:14}}><span style={{display:'block'}}>{item.title}</span><small style={{display:'block',fontWeight:400,marginTop:5}}>{item.desc}</small></button>)}</nav>
 <div hidden={view!=='form'}><form onSubmit={save} style={{...card,marginTop:14}}>
 <div><h3 style={{margin:'0 0 4px'}}>{id?'ویرایش پیش‌بینی':'ساخت پیش‌بینی جدید'}</h3><p style={hint}>هر کادر فقط برای یک کار است. توضیح زیر هر عنوان می‌گوید چه چیزی باید وارد کنی. کدهای فنی و تنظیمات پیچیده خودکار انجام می‌شوند.</p></div>
 <label style={labelStyle}>۱) موضوع پیش‌بینی <span style={hint}>یک عنوان کوتاه بنویس؛ مثلاً «قهرمان {seriesName}» یا «نتیجه بازی فینال».</span><input style={input} value={title} onChange={e=>setTitle(e.target.value)} placeholder={'مثلاً قهرمان '+seriesName}/></label>
 <label style={labelStyle}>۲) توضیحات برای شرکت‌کنندگان <span style={hint}>قوانین یا توضیح کوتاهی که بازیکنان قبل از ثبت پیش‌بینی می‌خوانند.</span><textarea rows={3} style={input} value={description} onChange={e=>setDescription(e.target.value)} placeholder="توضیحات پیش‌بینی را اینجا بنویس…"/></label>
 <label style={labelStyle}>۳) موضوع پیش‌بینی از چه نوعی است؟ <span style={hint}>اگر انتخاب قهرمان {seriesName} را می‌خواهی، گزینه اول را انتخاب کن. برای هر سؤال یا مسابقه دیگر، گزینه پیش‌بینی دلخواه را بزن.</span><select style={input} value={kind} onChange={e=>setKind(e.target.value as Campaign['campaign_type'])}><option value="champion">انتخاب قهرمان {seriesName}</option><option value="match_predictions">پیش‌بینی مسابقه یا چند مسابقه</option><option value="custom">پیش‌بینی دلخواه</option></select></label>
 {kind==='champion'?<div style={{...card,borderColor:'#66532f'}}><div><strong>۴) انتخاب نامزدهای قهرمانی</strong><p style={hint}>{isFutureSeries?'برای این پیش‌بینی، آیدی‌های نامزد را هرکدام در یک خط وارد کن. فهرست فقط در همین سری و همین پیش‌بینی ذخیره می‌شود.':'فهرست از ثبت‌نام‌های فعال '+seriesName+' می‌آید. فقط بازیکنانی را تیک بزن که می‌خواهی در فهرست انتخاب قهرمان باشند.'}</p></div><button type="button" style={secondary} onClick={()=>void loadRoster()} disabled={rosterLoading}>{rosterLoading?'در حال دریافت…':'به‌روزرسانی فهرست بازیکنان'}</button>{rosterError&&<p role="alert" style={{color:'#ffaaa0'}}>{rosterError}</p>}{isFutureSeries?<label style={labelStyle}>نامزدهای قهرمانی<textarea rows={6} style={input} dir="ltr" value={candidateText} onChange={e=>setCandidateText(e.target.value)} placeholder={'Player_ID_1\nPlayer_ID_2'}/></label>:rosterLoading?<p>در حال دریافت بازیکنان…</p>:roster.length===0?<p style={hint}>بازیکن فعالی دریافت نشد.</p>:<><p style={hint}>{selectedCandidates.length} نفر از {roster.length} بازیکن انتخاب شده‌اند.</p><div style={{maxHeight:230,overflowY:'auto',display:'grid',gridTemplateColumns:'repeat(auto-fit,minmax(150px,1fr))',gap:6}}>{roster.map(player=><label key={player} style={{display:'flex',alignItems:'center',gap:8,padding:8,background:'#0c0d0f',borderRadius:7}}><input type="checkbox" checked={selectedCandidates.includes(player)} onChange={e=>setSelectedCandidates(old=>e.target.checked?[...old,player]:old.filter(x=>x!==player))}/><b dir="ltr">{player}</b></label>)}</div></>}</div>:kind==='match_predictions'?<div style={{...card,borderColor:'#66532f'}}><div><strong>۴) انتخاب بازی‌های موردنظر برای پیش‌بینی</strong><label style={labelStyle}>نوع پیش‌بینی<select style={input} value={exact?'exact':'winner'} onChange={e=>setExact(e.target.value==='exact')}><option value='winner'>فقط برنده</option><option value='exact'>نتیجه دقیق</option></select></label>{exact&&<label style={labelStyle}>امتیاز لازم برای برد<input type='number' min={1} max={99} step={1} style={input} value={target} onChange={e=>setTarget(Number(e.target.value))}/></label>}<p style={hint}>{isFutureSeries?'هر مسابقه را در یک خط به‌شکل «مرحله | بازیکن اول | بازیکن دوم» وارد کن. گزینه‌های هر ردیف فقط برای همین سری نگه‌داری می‌شوند.':'از برنامه واقعی مسابقات '+seriesName+'، بازی‌های دلخواهت را از هر مرحله انتخاب کن. همه بازی‌های انتخاب‌شده در یک فرم واحد برای شرکت‌کنندگان نمایش داده می‌شوند.'}</p>{isFutureSeries&&<label style={labelStyle}>بازی‌ها<textarea rows={6} style={input} value={manualMatchText} onChange={e=>setManualMatchText(e.target.value)} placeholder={'نیمه‌نهایی | Player_A | Player_B\nفینال | Player_C | Player_D'}/></label>}</div><button type="button" style={secondary} onClick={()=>void loadMatchChoices()} disabled={matchesLoading}>{matchesLoading?'در حال دریافت بازی‌ها…':'به‌روزرسانی فهرست بازی‌ها'}</button>{matchesError&&<p role="alert" style={{color:'#ffaaa0'}}>{matchesError}</p>}{isFutureSeries&&<div style={{display:'grid',gap:8}}>{manualMatchText.split('\n').map((line,index)=>{const [stage,a,b]=line.split('|').map(x=>x.trim());if(!stage||!a||!b)return null;const key='manual_'+(index+1);const options=exact?scoreOptions({players:[a,b],target}):[a,b];return <label key={key} style={labelStyle}>نتیجه واقعی بعد از پایان · {stage}<select style={input} value={manualMatchAnswers[key]||''} onChange={e=>setManualMatchAnswers(old=>({...old,[key]:e.target.value}))}><option value="">هنوز مشخص نشده</option>{options.map(option=><option key={option} value={option}>{option}</option>)}</select></label>;})}</div>}{matchesLoading?<p style={hint}>در حال دریافت برنامه مسابقات و جدول حذفی…</p>:matchChoices.length===0?<p style={hint}>فعلاً بازی قابل انتخابی در برنامه ثبت نشده است.</p>:<><label style={labelStyle}>فیلتر مرحله<select style={input} value={matchStageFilter} onChange={e=>setMatchStageFilter(e.target.value)}><option value="all">همه مراحل</option>{Array.from(new Set(matchChoices.map(m=>m.stage))).map(stage=><option key={stage} value={stage}>{stage}</option>)}</select></label>{matchStageFilter==='مرحله گروهی'&&<label style={labelStyle}>فیلتر دور گروهی<select style={input} value={groupRoundFilter} onChange={e=>setGroupRoundFilter(e.target.value)}><option value='all'>{series4?'همه دورها':'همه دورها (۷۲ بازی)'}</option><option value='1'>{series4?'دور اول':'دور اول (۲۴ بازی)'}</option><option value='2'>{series4?'دور دوم':'دور دوم (۲۴ بازی)'}</option><option value='3'>{series4?'دور سوم':'دور سوم (۲۴ بازی)'}</option></select></label>}<p style={hint}>{selectedMatches.length} بازی انتخاب شده{!series4&&' · فهرست گروهی شامل ۱۲ گروه و ۳ دور است.'}</p><div style={{display:'grid',gap:7,maxHeight:360,overflowY:'auto'}}>{matchChoices.filter(m=>(matchStageFilter==='all'||m.stage===matchStageFilter)&&(matchStageFilter!=='مرحله گروهی'||groupRoundFilter==='all'||String(m.roundNo)===groupRoundFilter)).map(m=><label key={m.key} style={{display:'flex',gap:9,alignItems:'flex-start',padding:10,border:'1px solid #39342a',borderRadius:8,background:selectedMatches.some(x=>x.key===m.key)?'#242016':'#0c0d0f'}}><input type="checkbox" checked={selectedMatches.some(x=>x.key===m.key)} onChange={e=>setSelectedMatches(old=>e.target.checked?[...old.filter(x=>x.key!==m.key),m]:old.filter(x=>x.key!==m.key))}/><span style={{display:'grid',gap:4}}><b>{m.label}</b><small style={hint}>{m.stage}{m.matchDate?' · '+isoToJalaliInput(m.matchDate):' · زمان برگزاری بعداً مشخص می‌شود'}</small></span></label>)}</div></>}</div>:<div style={{...card,borderColor:'#66532f'}}><div><strong>۴) سؤال و گزینه‌های پاسخ</strong><p style={hint}>سؤال را بنویس. اگر پاسخ‌ها باید از بین چند گزینه انتخاب شوند، گزینه «انتخاب از فهرست» را نگه دار و هر گزینه را در یک خط بنویس.</p></div><label style={labelStyle}>نوع پاسخ<select style={input} value={answerType} onChange={e=>setAnswerType(e.target.value as 'select'|'text'|'number')}><option value="select">انتخاب از فهرست</option><option value="text">پاسخ متنی</option><option value="number">عدد</option></select></label>{questions.map((q,index)=><div key={index} style={{display:'grid',gap:8,padding:10,border:'1px solid #39342a',borderRadius:8}}><label style={labelStyle}>متن سؤال {index+1}<input style={input} value={q.label} onChange={e=>setQuestions(old=>old.map((item,i)=>i===index?{...item,label:e.target.value}:item))} placeholder="مثلاً کدام تیم برنده می‌شود؟"/></label>{answerType==='select'&&<label style={labelStyle}>گزینه‌های پاسخ <span style={hint}>هر گزینه را در یک خط جداگانه بنویس.</span><textarea rows={4} style={input} value={q.optionsText} onChange={e=>setQuestions(old=>old.map((item,i)=>i===index?{...item,optionsText:e.target.value}:item))} placeholder={'گزینه اول\nگزینه دوم\nگزینه سوم'}/></label>}{isFutureSeries&&<label style={labelStyle}>پاسخ درست نهایی (برای محاسبه نتیجه)<select style={input} value={q.actualAnswer||''} onChange={e=>setQuestions(old=>old.map((item,i)=>i===index?{...item,actualAnswer:e.target.value}:item))}><option value="">بعداً تعیین می‌کنم</option>{(answerType==='select'?q.optionsText.split('\n').map(x=>x.trim()).filter(Boolean):[]).map(option=><option key={option} value={option}>{option}</option>)}</select></label>}{questions.length>1&&<button type="button" style={secondary} onClick={()=>setQuestions(old=>old.filter((_,i)=>i!==index))}>حذف این سؤال</button>}</div>)}<button type="button" style={secondary} onClick={()=>setQuestions(old=>[...old,freshQuestion()])}>افزودن سؤال دیگر</button></div>}
 <label style={labelStyle}>۵) جایزه (اختیاری) <span style={hint}>اگر جایزه دارد، مبلغ یا توضیح آن را بنویس؛ اگر ندارد خالی بگذار.</span><textarea rows={2} style={input} value={prize} onChange={e=>setPrize(e.target.value)} placeholder="مثلاً جایزه نفر اول: …"/></label>
 <div style={{...card,borderColor:'#66532f'}}><strong>۶) زمان‌بندی به وقت تهران</strong><p style={hint}>با تقویم شمسی روز را انتخاب کن و ساعت و دقیقه را جداگانه تنظیم کن. خالی گذاشتن شروع یا پایان یعنی محدودیت زمانی برای آن سمت تعیین نمی‌شود.</p><JalaliDateTimePicker label="زمان شروع" value={opensAt} onChange={setOpensAt}/><JalaliDateTimePicker label="زمان پایان" value={closesAt} onChange={setClosesAt}/><small style={hint}>منطقه زمانی سامانه همیشه تهران است؛ محل زندگی یا تنظیم ساعت گوشی اثری ندارد.</small></div>
 <div style={{...card,borderColor:'#66532f'}}><strong>۷) وضعیت پیش‌بینی</strong><p style={hint}>پیش‌نویس فقط در پنل مدیریت می‌ماند. وضعیت منتشرشده در صفحه عمومی نمایش داده می‌شود. دریافت پاسخ تنها با وضعیت منتشرشده و در بازه زمانی تعیین‌شده فعال است.</p><label style={labelStyle}>وضعیت نمایش<select style={input} value={status} onChange={e=>{setStatus(e.target.value as Campaign['status']);if(e.target.value!=='published')setIsOpen(false);}}><option value="draft">پیش‌نویس – فقط در پنل مدیریت</option><option value="published" disabled={series4&&!series4Public}>منتشرشده – نمایش به شرکت‌کنندگان</option><option value="closed">بسته‌شده – نمایش به شرکت‌کنندگان ندارد</option></select></label><label style={{display:'flex',alignItems:'center',gap:10,padding:10,border:'1px solid #39342a',borderRadius:8}}><input type="checkbox" checked={isOpen} disabled={status!=='published'||(series4&&!series4Public)} onChange={e=>setIsOpen(e.target.checked)}/><span><b>دریافت پیش‌بینی باز باشد</b><small style={{display:'block',...hint}}>زمان شروع و پایان هم در نمایش عمومی و ثبت پاسخ اعمال می‌شوند.</small></span></label>{series4&&!series4Public&&<p role="status" style={hint}>قابلیت عمومی سری چهارم غیرفعال است؛ امکان انتشار یا بازکردن پاسخ‌گیری وجود ندارد.</p>}</div>
 <div style={{display:'flex',gap:8,flexWrap:'wrap'}}><button type="submit" style={btn} disabled={busy}>{busy?'در حال ذخیره…':id?'ذخیره تغییرات':'ساخت پیش‌بینی'}</button><button type="button" style={secondary} onClick={clearForm} disabled={busy}>پاک کردن فرم</button></div>
 </form></div>
 {reopenCampaign?.event_key===eventKey&&<section style={{...card,marginTop:14}} aria-label="بازگشایی دستی پیش‌بینی">
  <strong>بازگشایی دستی · {reopenCampaign.title}</strong>
  <p style={hint}>ثبت پیش‌بینی بلافاصله تا مهلت جدید باز می‌شود. پاسخ‌های قبلی، پرسش‌ها و نتایج محفوظ می‌مانند. ساعت تهران.</p>
  <JalaliDateTimePicker label="مهلت پایان جدید" value={reopenUntil} onChange={setReopenUntil}/>
  <button type="button" style={btn} disabled={busy||!reopenUntil||!canReopen(reopenCampaign,reopenNow)} onClick={()=>void confirmReopen()}>تأیید بازگشایی</button>
  <button type="button" style={secondary} disabled={busy} onClick={()=>setReopenCampaign(null)}>انصراف</button>
 </section>}
 {scheduleCampaign&&<section style={{...card,marginTop:14}}><strong>ویرایش زمان‌بندی · {scheduleCampaign.title}</strong><p style={hint}>فقط زمان‌بندی تغییر می‌کند؛ پاسخ‌ها و سؤال محفوظ هستند. ساعت تهران.</p><JalaliDateTimePicker label="زمان شروع" value={opensAt} onChange={setOpensAt}/><JalaliDateTimePicker label="زمان پایان" value={closesAt} onChange={setClosesAt}/><button type="button" style={btn} disabled={busy} onClick={()=>void saveSchedule()}>ذخیره زمان‌بندی</button><button type="button" style={secondary} disabled={busy} onClick={()=>setScheduleCampaign(null)}>انصراف</button></section>}
 <div hidden={view!=='list'&&view!=='responses'}><section style={{...card,marginTop:14}}><div><h3 style={{margin:'0 0 4px'}}>فهرست پیش‌بینی‌ها ({rows.length})</h3><p style={hint}>از این قسمت وضعیت هر پیش‌بینی را کنترل کن، آن را ویرایش کن یا گزارش شرکت‌کنندگان را ببین.</p></div>{loading?<p>در حال دریافت فهرست…</p>:rows.length===0?<p style={hint}>هنوز پیش‌بینی‌ای ساخته نشده است.</p>:rows.map(r=><article key={r.id} style={{padding:12,border:'1px solid #4d422d',borderRadius:9,background:'#0c0d0f'}}><strong>{r.title}</strong><p style={{margin:'5px 0',fontSize:12,color:'#c9c0ad'}}>{r.campaign_type==='champion'?'قهرمانی':r.campaign_type==='match_predictions'?'مسابقه':'دلخواه'} · {r.status==='draft'?'پیش‌نویس':r.status==='published'?'منتشرشده':r.status==='closed'?'بسته‌شده':'بایگانی'}</p><p style={{fontSize:13,color:r.is_open&&(!r.closes_at||Date.parse(r.closes_at)>reopenNow)?'#a8d49a':'#e1bd75',margin:'5px 0'}}>شرکت در پیش‌بینی: {r.is_open&&(!r.closes_at||Date.parse(r.closes_at)>reopenNow)?'باز':'بسته'}</p>{(r.opens_at||r.closes_at)&&<p style={{...hint,margin:'4px 0'}}>شروع: {isoToJalaliInput(r.opens_at)} · پایان: {isoToJalaliInput(r.closes_at)}</p>}<div style={{display:'flex',gap:6,flexWrap:'wrap',marginTop:9}}><button type="button" style={secondary} disabled={busy||(series4&&r.status!=='draft')} onClick={()=>edit(r)}>ویرایش</button><button type="button" style={secondary} disabled={busy} onClick={()=>void loadEntries(r)}>گزارش پاسخ‌ها</button>{(!series4||series4Public||r.is_open)&&<>{canReopen(r,reopenNow)?<button type="button" style={btn} disabled={busy} onClick={()=>{setScheduleCampaign(null);setReopenCampaign(r);setReopenUntil('');E('');N('');}}>بازگشایی دستی</button>:r.status==='draft'&&<button type="button" style={btn} disabled={busy||seriesArchived!==false||Boolean(series4&&!series4Public)} onClick={()=>void toggle(r,true)}>باز کردن</button>}<button type="button" style={secondary} disabled={busy||!r.is_open} onClick={()=>void toggle(r,false)}>بستن</button></>}{r.status!=='archived'&&<button type="button" style={secondary} disabled={busy} onClick={()=>void archive(r)}>بایگانی</button>}</div></article>)}</section></div>

 <div hidden={view!=='results'}>{<section style={{...card,marginTop:14}}>
 <div><h3 style={{margin:'0 0 4px'}}>گزارش پیش‌بینی‌های {seriesName}</h3><p style={hint}>هر پیش‌بینی یک کارت مستقل دارد. برای مشاهده شرکت‌کنندگان و نتیجه ارزیابی، کارت همان پیش‌بینی را باز کن.</p></div>
 {error&&<p role="alert" style={{color:'#ffaaa0'}}>{error}</p>}
 {rows.filter(r=>r.event_key===eventKey).length===0?<p style={hint}>هنوز پیش‌بینی‌ای برای {seriesName} ثبت نشده است.</p>:!scoringOpen? <div style={{display:'grid',gridTemplateColumns:'repeat(auto-fit,minmax(230px,1fr))',gap:10}}>{rows.filter(r=>r.event_key===eventKey).map(r=><article key={r.id} style={{...card,gap:8,borderColor:'#806638',background:'#0c0d0f'}}><div style={{display:'flex',justifyContent:'space-between',gap:8,alignItems:'center'}}><strong style={{fontSize:16}}>{r.title}</strong><span style={{fontSize:11,color:r.status==='published'?'#a8d49a':'#d8bd7e'}}>{r.status==='published'?'منتشرشده':r.status==='draft'?'پیش‌نویس':r.status==='closed'?'بسته‌شده':'بایگانی'}</span></div><p style={{...hint,margin:0}}>{r.campaign_type==='champion'?'پیش‌بینی قهرمان':r.campaign_type==='match_predictions'?'پیش‌بینی مسابقات':'پیش‌بینی دلخواه'} · {(r.questions||[]).length} پرسش</p><p style={{...hint,margin:0}}>{r.description||'گزارش مستقل این پیش‌بینی'}</p><button type="button" style={btn} disabled={scoringLoading} onClick={()=>void loadScoring(r)}>{scoringLoading&&selectedScoringCampaign?.id===r.id?'در حال دریافت گزارش…':'مشاهده گزارش ←'}</button></article>)}</div>:<div style={{display:'grid',gap:12}}>
 <div style={{display:'flex',justifyContent:'space-between',alignItems:'center',gap:8,flexWrap:'wrap'}}><div><h3 style={{margin:0}}>{selectedScoringCampaign?.title}</h3><p style={hint}>{selectedScoringCampaign?.campaign_type==='champion'?'پیش‌بینی قهرمان':selectedScoringCampaign?.campaign_type==='match_predictions'?'پیش‌بینی مسابقات':'پیش‌بینی دلخواه'}</p></div><button type="button" style={secondary} onClick={()=>{setScoringOpen(false);setSelectedScoringCampaign(null);setSelectedScoringPlayer(null);setScoringRows([]);}}>← بازگشت به فهرست پیش‌بینی‌ها</button></div>
 {scoringError&&<p role="alert" style={{color:'#ffaaa0'}}>{scoringError}</p>}{selectedScoringCampaign?.campaign_type==='match_predictions'&&<div style={{...card,borderColor:'#806638',background:'#17150f'}}><strong>نتیجه عمومی این پیش‌بینی</strong>{selectedScoringCampaign.questions.some(q=>q.exactScore)&&<button type="button" style={secondary} disabled={scoringLoading||selectedScoringCampaign.public_config?.result?.status==='published'} onClick={()=>void cancelExactWO()}>لغو پیش‌بینی (WO)</button>}<p style={hint}>پس از نهایی‌شدن همه نتایج بازی‌ها، مالک می‌تواند برنده (یا برندگان مشترک) و جایزه ثبت‌شده را برای نمایش عمومی منتشر کند.</p><button type="button" style={btn} disabled={scoringLoading||scoringRows.some(x=>x.status==='pending')} onClick={()=>void publishScoringResult()}>{scoringLoading?'در حال انتشار…':selectedScoringCampaign.public_config?.result?.status==='published'?'به‌روزرسانی نتیجه منتشرشده':'انتشار نتیجه نهایی برای عموم'}</button>{selectedScoringCampaign.public_config?.result?.status==='published'&&<p style={{...hint,color:'#a8d49a'}}>نتیجه عمومی قبلاً منتشر شده است.</p>}</div>}
 {(()=>{const matchRows=scoringRows.filter(x=>!x.isChampion&&!x.isCustom);const people=new Map<string,any>();for(const x of matchRows){const key=String(x.platoId||'').trim();if(!people.has(key))people.set(key,{platoId:key,correct:0,wrong:0,pending:0,excluded:0});const p=people.get(key);p[x.status==='correct'?'correct':x.status==='wrong'?'wrong':x.status==='excluded'?'excluded':'pending']++;}const leaderboard=[...people.values()].sort((a,b)=>b.correct-a.correct||b.wrong-a.wrong||a.platoId.localeCompare(b.platoId));const correct=matchRows.filter(x=>x.status==='correct').length,wrong=matchRows.filter(x=>x.status==='wrong').length,pending=matchRows.filter(x=>x.status==='pending').length,excluded=matchRows.filter(x=>x.status==='excluded').length;const participants=[...new Set(scoringRows.map(x=>String(x.platoId||'').trim()).filter(Boolean))];return <><div style={{display:'grid',gridTemplateColumns:'repeat(auto-fit,minmax(105px,1fr))',gap:8}}>{[['شرکت‌کنندگان',participants.length],['پیش‌بینی‌های درست',correct],['پیش‌بینی‌های غلط',wrong],['خارج از محاسبه',excluded],['در انتظار',pending+scoringRows.filter(x=>x.isChampion||x.isCustom).length]].map(([label,value])=><div key={String(label)} style={{padding:10,border:'1px solid #51452e',borderRadius:8,background:'#0b0c0d'}}><small style={hint}>{label}</small><div style={{fontSize:22,fontWeight:800,marginTop:3}}>{value}</div></div>)}</div>
 {selectedScoringCampaign?.campaign_type==='match_predictions'?<div><strong>رتبه‌بندی شرکت‌کنندگان</strong><p style={hint}>مبنای رتبه‌بندی تعداد پیش‌بینی‌های درست است؛ امتیاز وزنی جدیدی تعریف نشده است.</p>{leaderboard.length?leaderboard.map((p,i)=><div key={p.platoId} style={{display:'grid',gridTemplateColumns:'minmax(90px,1fr) repeat(3,minmax(42px,auto))',gap:8,alignItems:'center',padding:'9px 6px',borderBottom:'1px solid #37332b'}}><button type="button" onClick={()=>setSelectedScoringPlayer(p.platoId)} style={{border:0,background:'transparent',color:'#f0dfbd',font:'inherit',fontWeight:800,textAlign:'right',padding:0,cursor:'pointer',textDecoration:'underline',textUnderlineOffset:4}}>{i+1}. <span dir="ltr">{p.platoId}</span></button><span style={{color:'#a8d49a'}}>درست {p.correct}</span><span style={{color:'#e6a29a'}}>غلط {p.wrong}</span><span style={{color:'#d8bd7e'}}>مانده {p.pending}</span></div>):<p style={hint}>هنوز پاسخی برای این پیش‌بینی ثبت نشده است.</p>}</div>:<div><strong>گزارش شرکت‌کنندگان</strong>{scoringRows.length?participants.map(pid=><button key={pid} type="button" onClick={()=>setSelectedScoringPlayer(pid)} style={{display:'flex',justifyContent:'space-between',width:'100%',padding:11,marginTop:6,border:'1px solid #51452e',borderRadius:8,background:'#0c0d0f',color:'#f0dfbd',font:'inherit',cursor:'pointer'}}><b dir="ltr">{pid}</b><span>مشاهده پاسخ‌ها ←</span></button>):<p style={hint}>هنوز پاسخی برای این پیش‌بینی ثبت نشده است.</p>}</div>}
 {selectedScoringCampaign?.campaign_type==='champion'&&<p style={hint}>پاسخ‌های قهرمان تا ثبت و تأیید نتیجه رسمی فینال در وضعیت انتظار باقی می‌مانند.</p>}
 {selectedScoringCampaign?.campaign_type==='custom'&&<p style={hint}>این پیش‌بینی از نوع دلخواه است. پاسخ‌ها نمایش داده می‌شوند؛ تا زمانی که معیار ارزیابی مشخصی برای آن تعریف نشده، درست یا غلط به‌صورت خودکار تعیین نمی‌شود.</p>}
 </>;})()}
 </div>}
 </section>}</div>

 {selectedScoringPlayer&&<div role="presentation" onClick={()=>setSelectedScoringPlayer(null)} style={{position:"fixed",inset:0,zIndex:10000,background:"rgba(0,0,0,.78)",display:"flex",alignItems:"center",justifyContent:"center",padding:14}}><section role="dialog" aria-modal="true" aria-labelledby="scoring-player-title" onClick={e=>e.stopPropagation()} dir="rtl" style={{width:"100%",maxWidth:560,maxHeight:"82dvh",overflowY:"auto",background:"#141516",border:"1px solid #a98239",borderRadius:14,padding:16,boxShadow:"0 18px 60px rgba(0,0,0,.55)",color:"#f6e8c5"}}><header style={{display:"flex",alignItems:"center",justifyContent:"space-between",gap:12,borderBottom:"1px solid #51452e",paddingBottom:10,marginBottom:12}}><div><h3 id="scoring-player-title" style={{margin:0,fontSize:19}}>پیش‌بینی‌های کاربر</h3><b dir="ltr" style={{display:"block",marginTop:5}}>{selectedScoringPlayer}</b></div><button type="button" onClick={()=>setSelectedScoringPlayer(null)} aria-label="بستن پنجره" style={{width:38,height:38,border:"1px solid #806638",borderRadius:9,background:"#242016",color:"#f6e8c5",fontSize:26,lineHeight:1,cursor:"pointer"}}>×</button></header><div style={{display:"grid",gap:10}}>{scoringRows.filter(x=>String(x.platoId||"").trim()===selectedScoringPlayer).map((x,i)=><article key={x.entryId+"-"+(x.matchId||"champion")} style={{padding:11,border:"1px solid #403a2e",borderRadius:9,background:"#0c0d0f",display:"grid",gap:6}}><div style={{display:"flex",justifyContent:"space-between",alignItems:"center",gap:8}}><b>{x.isChampion?"پیش‌بینی قهرمان":x.prompt||x.matchId}</b><small style={{color:x.status==="correct"?"#a8d49a":x.status==="wrong"?"#e6a29a":x.status==="excluded"?"#aaa":"#d8bd7e",whiteSpace:"nowrap"}}>{x.isChampion?"در انتظار قهرمان رسمی":x.status==="correct"?"درست":x.status==="wrong"?"غلط":x.status==="excluded"?"خارج از محاسبه":"در انتظار"}</small></div>{!x.isChampion&&<small style={hint}>{x.matchId}{x.actual?" · نتیجه واقعی: "+x.actual:""}</small>}<div>انتخاب کاربر: <b dir="ltr">{x.prediction||"—"}</b></div></article>)}{scoringRows.filter(x=>String(x.platoId||"").trim()===selectedScoringPlayer).length===0&&<p style={hint}>برای این کاربر پیش‌بینی ثبت‌شده‌ای پیدا نشد.</p>}</div></section></div>}

 {view==='responses'&&!reportCampaign&&<p style={hint}>برای مشاهده پاسخ‌ها، گزارش پیش‌بینی موردنظر را از فهرست بالا انتخاب کنید.</p>}
 {view==='responses'&&reportCampaign&&<section style={{...card,marginTop:14}}><div style={{display:'flex',justifyContent:'space-between',gap:8,alignItems:'center'}}><div><h3 style={{margin:'0 0 4px'}}>گزارش پاسخ‌ها</h3><p style={hint}>{reportCampaign.title} · {entries.length} پاسخ</p></div><button type="button" style={secondary} onClick={()=>setReportCampaign(null)}>بستن گزارش</button></div>{reportLoading?<p>در حال دریافت گزارش…</p>:reportError?<p role="alert" style={{color:'#ffaaa0'}}>{reportError}</p>:entries.length===0?<p style={hint}>هنوز پاسخی ثبت نشده است.</p>:(!series4&&reportCampaign.questions?.length===1&&reportCampaign.questions[0].exactScore&&reportCampaign.questions[0].match?.matchId==='F-1')?(()=>{const q=reportCampaign.questions[0];const players=q.exactScore.players as [string,string];const parsed=entries.map((entry:any)=>{const raw=entry.response?.[q.id];const match=typeof raw==='string'?raw.match(/^(.*?)\s*\|\s*(\d+)-(\d+)$/):null;const winner=match?.[1]?.trim();const valid=!!match&&players.includes(winner)&&q.options?.includes(raw);return {entry,winner:valid?winner:null,a:valid?(winner===players[0]?match![2]:match![3]):'—',b:valid?(winner===players[1]?match![2]:match![3]):'—'};});const statuses:Record<string,string>={pending:'در انتظار ارزیابی',correct:'صحیح',incorrect:'نادرست',wrong:'نادرست',disqualified:'رد صلاحیت شده',evaluated:'ارزیابی شده',excluded:'مستثنی'};return <><div style={{display:'grid',gap:10,padding:10,border:'1px solid #66532f',borderRadius:8}}><strong>آمار پیش‌بینی برنده · {entries.length} نفر</strong>{players.map(player=>{const count=parsed.filter(x=>x.winner===player).length;const percent=100*count/entries.length;return <div key={player}><div style={{display:'flex',justifyContent:'space-between',gap:8}}><strong dir="ltr">{player}</strong><span>{count} رأی ({percent.toFixed(1)}٪)</span></div><div style={{height:8,background:'#333',borderRadius:6,marginTop:5}}><div style={{height:8,width:percent+'%',background:'#d8b45d',borderRadius:6}}/></div></div>})}{parsed.some(x=>!x.winner)&&<small>پاسخ نامعتبر یا نامشخص: {parsed.filter(x=>!x.winner).length}</small>}</div><table dir="ltr" style={{width:'100%',tableLayout:'fixed',borderCollapse:'collapse',fontSize:12,textAlign:'center'}}><thead><tr>{['Plato ID',...players].map(p=><th key={p} style={{padding:'9px 2px',overflowWrap:'anywhere',borderBottom:'1px solid #806638'}}>{p}</th>)}</tr></thead><tbody>{parsed.map(({entry,a,b})=><React.Fragment key={entry.id}><tr><td style={{padding:'10px 2px',overflowWrap:'anywhere'}}>{entry.voter_plato_id}</td><td style={{fontWeight:800,fontSize:18}}>{a}</td><td style={{fontWeight:800,fontSize:18}}>{b}</td></tr><tr><td colSpan={3} dir="rtl" style={{padding:'0 2px 9px',borderBottom:'1px solid #4d422d',color:'#d5c49e',fontSize:11}}>{entry.submitted_at?isoToJalaliInput(entry.submitted_at):'—'} · {statuses[entry.result_status||'pending']||'وضعیت نامشخص'} · امتیاز: {entry.score??'ارزیابی‌نشده'}{entry.result_note&&<div>{entry.result_note}</div>}</td></tr></React.Fragment>)}</tbody></table></>})():entries.map((entry:any,index:number)=><article key={entry.id} style={{padding:11,border:'1px solid #3f3b31',borderRadius:8}}><div style={{display:'flex',justifyContent:'space-between',gap:8,flexWrap:'wrap'}}><strong>{index+1}. {entry.voter_plato_id}</strong><span style={hint}>{entry.submitted_at?isoToJalaliInput(entry.submitted_at):'—'}</span></div>{series4&&(reportCampaign.campaign_type==='match_predictions'||reportCampaign.campaign_type==='champion')?<div style={{display:'grid',gap:8,background:'#171819',padding:9,borderRadius:6}}>{(reportCampaign.questions||[]).map((q:any,i:number)=>{const raw=entry.response?.[q.id];const optionIndex=Array.isArray(q.options)?q.options.indexOf(raw):-1;const name=reportSlots[q.id+':'+raw]||(optionIndex>=0&&q.displayOptions?.length===q.options.length?q.displayOptions[optionIndex]:undefined)||raw;const title=reportCampaign.campaign_type==='champion'?'قهرمان منتخب':/^R4-[12]$/.test(q.match?.matchId||'')?'نیمه‌نهایی '+(q.match.matchId==='R4-1'?'اول':'دوم'):q.label||'پرسش '+(i+1);return <div key={q.id} style={{display:'flex',justifyContent:'space-between',gap:8,flexWrap:'wrap'}}><span>{title}</span><strong dir="auto" style={{overflowWrap:'anywhere'}}>{typeof name==='string'&&name?name:'—'}</strong></div>})}</div>:<pre style={{whiteSpace:'pre-wrap',overflowWrap:'anywhere',fontSize:12,color:'#eadbbd',background:'#171819',padding:9,borderRadius:6}}>{JSON.stringify(entry.response,null,2)}</pre>}<p style={{margin:'4px 0',fontSize:12,color:'#d5c49e'}}>امتیاز: {entry.score??'ارزیابی‌نشده'} · وضعیت: {({pending:'در انتظار ارزیابی',correct:'صحیح',incorrect:'نادرست',wrong:'نادرست',disqualified:'رد صلاحیت شده',evaluated:'ارزیابی شده',excluded:'مستثنی'} as Record<string,string>)[entry.result_status||'pending']||'وضعیت نامشخص'}</p>{entry.result_note&&<p style={{margin:'4px 0',fontSize:12,color:'#c9c0ad'}}>یادداشت: {entry.result_note}</p>}</article>)}</section>}
 </section>;
}
