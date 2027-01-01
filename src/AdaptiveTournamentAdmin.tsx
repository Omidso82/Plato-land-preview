import {adaptiveParent,eventFromList} from './engineNavigation';
import { fetchTournamentApi } from './tournamentApi';
import { iranJalaliDateTimeToIso, formatIranJalaliDateInput, formatIranClockInput } from './iranDate';
import { useEffect, useRef, useState, type FormEvent } from 'react';
import { supabase } from './supabase';
import RewardsWithdrawalIncident from './RewardsWithdrawalIncident';
import OwnerIndividualReplacement from './OwnerIndividualReplacement';
import { GroupSeedingEditor } from './GroupSeedingEditor';
import UniversalPredictionPage from './UniversalPredictionPage';
import { readGroupStage } from './tournamentGroupStage';
import { knockoutRankings, resolveKnockoutSlot } from './tournamentKnockout';
import type { TeamLeg } from './teamMatch';
import { footballTournamentRulePreset, tournamentRulePreset, withFootballGoalTargets, withDominoScoreTarget, withThirdPlacePrize, genericTournamentRulePreset, withGenericScoreTargets } from './tournamentRulePresets';
import { readTournamentRules } from './tournamentRules';
import type { AdaptiveSnapshot, AdminCommand, AdminEvent, AdminGame, AdminSeries, TournamentDraftDetails } from './adaptiveTournamentContract';
import './adaptiveTournamentAdmin.css';
import {footballGroupLabel} from './publishedTournament';

const statuses: Record<string,string> = {draft:'پیش‌نویس',published:'منتشرشده',ongoing:'در جریان',completed:'پایان‌یافته'};
const stages: Record<string,string> = {preliminary:'مقدماتی',final:'فینال',third_place:'رده‌بندی'};
type Listing = {events:AdminEvent[]; owner:boolean; series:AdminSeries[]; games?:AdminGame[]; readOnly?:boolean};
type Submit = (command:AdminCommand)=>Promise<void>;
async function sessionToken() {
  const result = await supabase?.auth.getSession();
  return result?.data.session?.access_token ?? '';
}

function Action({ label, reason, busy, onClick }: { label:string;reason?:string;busy:boolean;onClick:()=>void }) {
  return <div className="p05-action"><button type="button" className="outline-button" disabled={busy||Boolean(reason)} onClick={onClick}>{label}</button>
    {reason && <small>{reason}</small>}</div>;
}

function resultParticipant(displayName?:string|null,platoId?:string|null):string {
  const name=displayName?.trim(),id=platoId?.trim();
  return name&&id&&name!==id ? name+' · '+id : name||id||'جایگاه تعیین‌نشده';
}

function ResultForm({ submit, busy, action, matchId, revision, stageRevision, scores, participants, winner, disabled, scoreTiebreak, noShow, group, matrix, footballNoDraw, directForfeit, savedMode }: {
  submit:Submit;busy:boolean;action:'group-result'|'knockout-result';matchId:string;revision:number;
  stageRevision?:number;scores:[number|null,number|null];participants:[string,string];winner?:string|null;disabled?:boolean;scoreTiebreak?:boolean;
  noShow:string;group?:boolean; matrix?:boolean; footballNoDraw?:boolean; directForfeit?:boolean; savedMode?:'forfeit-one'|'forfeit-two';
}) {
  const [first,second]=participants;
  function send(event:FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const data=new FormData(event.currentTarget);
    const reason=String(data.get('reason')??'');
    const base={matchId,expectedRevision:action==='knockout-result'?stageRevision:revision,reason};
    const kind=String(data.get('mode'));
    if (kind==='forfeit-one'||kind==='forfeit-two') {
      if(directForfeit&&!reason.trim()){
        const field=event.currentTarget.elements.namedItem('reason') as HTMLInputElement|null;
        field?.setCustomValidity('دلیل عدم حضور را وارد کنید.');
        field?.reportValidity();return;
      }
      const decision={kind:'forfeit' as const,winner:(kind==='forfeit-one'?0:1) as 0|1};
      void submit(action==='group-result'?{kind:action,...base,result:decision,expectedStageRevision:stageRevision}:{kind:action,...base,decision});
      return;
    }
    if (kind==='double_no_show'||kind==='review_pending') {
      const decision={kind};
      if (action==='group-result') void submit({kind:action,...base,result:decision as {kind:'double_no_show'}|{kind:'review_pending'},expectedStageRevision:stageRevision});
      else void submit({kind:action,...base,decision:decision as {kind:'double_no_show'}|{kind:'review_pending'}});
      return;
    }
    if (data.get('one')===''||data.get('two')==='') return;
    const pair:[number,number]=[Number(data.get('one')),Number(data.get('two'))];
    if(footballNoDraw&&pair[0]===pair[1]){
      const field=event.currentTarget.elements.namedItem('two') as HTMLInputElement|null;
      field?.setCustomValidity('نتیجهٔ مساوی در فوتبال مجاز نیست؛ یک بازیکن باید برنده باشد.');
      field?.reportValidity();return;
    }
    if (action==='group-result') {
      const side=data.get('group-tie');
      void submit({kind:action,...base,expectedStageRevision:stageRevision,
        result:{kind:'score',scores:pair,...(side==='0'||side==='1'?{tiebreakWinner:Number(side) as 0|1}:{})}});
    } else {
      const a=data.get('tie-one'),b=data.get('tie-two');
      void submit({kind:action,...base,decision:{kind:'score',scores:pair,
        ...(scoreTiebreak && a!==''&&b!==''?{tiebreak:[Number(a),Number(b)] as const}:{})}});
    }
  }
  return <form className="p05-result" onSubmit={send} key={revision} onInput={event=>{if(footballNoDraw)(event.currentTarget.elements.namedItem('two') as HTMLInputElement|null)?.setCustomValidity('');if(directForfeit)(event.currentTarget.elements.namedItem('reason') as HTMLInputElement|null)?.setCustomValidity('');}}>

    <fieldset disabled={busy||disabled}><legend>{revision?'اصلاح نتیجه':'ثبت نتیجه'}</legend>
      <label>نوع نتیجه<select name="mode" defaultValue={savedMode??(matrix?(noShow==='double_no_show'?'double_no_show':noShow==='manual_review'?'review_pending':'forfeit-one'):'score')}><option value="score" disabled={matrix}>امتیاز</option>
        {(noShow==='forfeit'||noShow==='manual_review')&&<><option value="forfeit-one">عدم حضور {second}</option><option value="forfeit-two">عدم حضور {first}</option></>}
        {(noShow==='double_no_show'||(group&&noShow==='manual_review'))&&<option value="double_no_show">عدم حضور دوطرفه</option>}
        {noShow==='manual_review'&&<option value="review_pending">ارجاع عدم حضور به بررسی</option>}</select></label>
      {!matrix&&<div className="p05-fields"><label><span>امتیاز <bdi>{first}</bdi></span><input type="number" min="0" name="one" defaultValue={scores[0]??''}/></label>
        <label><span>امتیاز <bdi>{second}</bdi></span><input type="number" min="0" name="two" defaultValue={scores[1]??''}/></label></div>}
      {!matrix&&scoreTiebreak&&(group?<label>برندهٔ تساوی‌شکن<select name="group-tie"><option value="">تعیین نشده</option><option value="0">{first}</option><option value="1">{second}</option></select></label>
        :<div className="p05-fields"><label><span>تساوی‌شکن <bdi>{first}</bdi></span><input type="number" min="0" name="tie-one"/></label><label><span>تساوی‌شکن <bdi>{second}</bdi></span><input type="number" min="0" name="tie-two"/></label></div>)}
      <label>دلیل اصلاح یا ارجاع<input name="reason" maxLength={300} required={revision>0}/></label>
      <button className="gold-button" type="submit">{revision?'ذخیره اصلاح':'ذخیره نتیجه'}</button>
    </fieldset>
    {disabled&&<small>هر دو جایگاه بازی باید تعیین شده باشند و مسابقه باز باشد.</small>}
    {winner&&<small>برنده ثبت شده است.</small>}
  </form>;
}

function TeamResultForm({ teams, phase, matchId, revision, stageRevision, busy, submit, memberForfeit, allowTiebreak }: {
  teams: NonNullable<AdaptiveSnapshot['teams']>; phase:'group'|'knockout'; matchId:string;
  revision:number; stageRevision?:number;busy:boolean;submit:Submit;memberForfeit?:boolean;allowTiebreak?:boolean;
}) {
  const [one,two]=teams;
  if(!one||!two)return <p>برای ثبت نتیجهٔ ترکیبی، هر دو تیم باید مشخص باشند.</p>;
  const pairs=one.members.flatMap(a=>two.members.map(b=>[a,b] as const));
  return <form className="p05-form" onSubmit={event=>{
    event.preventDefault();
    const data=new FormData(event.currentTarget);
    const legs:TeamLeg[]=[];
    for (const [[a,b],index] of pairs.map((pair,index)=>[pair,index] as const)) {
      const forfeit=data.get('forfeit'+index);
      const identities={first:a.platoId,second:b.platoId};
      if(forfeit==='0'||forfeit==='1')legs.push({...identities,forfeitWinner:Number(forfeit) as 0|1});
      else {
        const one=data.get('a'+index),two=data.get('b'+index);
        if(one===''||two==='') return;
        legs.push({...identities,scores:[Number(one),Number(two)] as const});
      }
    }
    const a=data.get('tieA'),b=data.get('tieB');
    void submit({kind:'team-result',phase,matchId,expectedRevision:revision,expectedStageRevision:stageRevision,legs,
      reason:String(data.get('reason')??''),
      ...(allowTiebreak&&phase==='knockout'&&a!==''&&b!==''?{tiebreak:[Number(a),Number(b)] as const}:{})});
  }}>
    <h4>نتیجهٔ ترکیبی اعضای تیم</h4>
    {pairs.map(([a,b],index)=><div className="p05-fields" key={a.platoId+'-'+b.platoId}>
      <label>{a.name}<input aria-label={a.name+' مقابل '+b.name} name={'a'+index} type="number" min={0} required={!memberForfeit}/></label>
      <label>{b.name}<input aria-label={b.name+' مقابل '+a.name} name={'b'+index} type="number" min={0} required={!memberForfeit}/></label>{memberForfeit&&<label>عدم حضور<select name={'forfeit'+index}><option value="">بازی انجام شد</option>
        <option value="0">عدم حضور {resultParticipant(b.name,b.platoId)}</option><option value="1">عدم حضور {resultParticipant(a.name,a.platoId)}</option></select></label>}
    </div>)}
    {phase==='knockout'&&allowTiebreak&&<div className="p05-fields"><label><span>تساوی‌شکن <bdi>{one.name}</bdi></span><input type="number" name="tieA" min={0}/></label>
      <label><span>تساوی‌شکن <bdi>{two.name}</bdi></span><input type="number" name="tieB" min={0}/></label></div>}
    <label>دلیل اصلاح<input name="reason" maxLength={300}/></label>
    <button className="gold-button" disabled={busy}>ذخیره نتیجهٔ ترکیبی</button>
  </form>;
}

function readDetailsForm(fields:FormData):TournamentDraftDetails {
  const dateTime=(key:string)=>{
    const date=String(fields.get(key+'Date')??'').trim(), time=String(fields.get(key+'Time')??'').trim();
    if(!date&&!time)return null;
    const iso=iranJalaliDateTimeToIso(date,time);
    if(!iso)throw new Error('تاریخ و ساعت را کامل و معتبر وارد کنید.');
    return iso;
  };
  return {description:String(fields.get('description')??''),publicRules:String(fields.get('publicRules')??''),prize:String(fields.get('prize')??''),
    registrationStartsAt:dateTime('registrationStart'),registrationEndsAt:dateTime('registrationEnd'),startsAt:dateTime('start'),
    requireProfileScreenshot:fields.get('requireProfileScreenshot')==='on'};
}
function DraftDetailsFields({details}:{details?:TournamentDraftDetails}) {
  return <>
    <label>توضیحات مسابقه<textarea name="description" rows={3} maxLength={4000} defaultValue={details?.description}/></label>
    <label>قوانین قابل نمایش به بازیکنان<textarea name="publicRules" rows={4} maxLength={8000} defaultValue={details?.publicRules}/></label>
    <label>جوایز<input name="prize" maxLength={2000} defaultValue={details?.prize}/></label>
    {([['registrationStart','آغاز ثبت‌نام',details?.registrationStartsAt],['registrationEnd','پایان ثبت‌نام',details?.registrationEndsAt],['start','آغاز مسابقه',details?.startsAt]] as const).map(([key,label,instant])=><div className="p05-fields" key={key}>
      <label>{label} (شمسی)<input name={key+'Date'} placeholder="۱۴۰۵/۱۰/۰۳" dir="ltr" maxLength={10} defaultValue={instant?formatIranJalaliDateInput(instant):''}/></label>
      <label>ساعت تهران<input name={key+'Time'} type="time" dir="ltr" defaultValue={instant?formatIranClockInput(instant):''}/></label>
    </div>)}
    <label><input type="checkbox" name="requireProfileScreenshot" defaultChecked={details?.requireProfileScreenshot}/> دریافت تصویر پروفایل هنگام ثبت‌نام</label>
  </>;
}

export default function AdaptiveTournamentAdmin({getToken=sessionToken}:{getToken?:()=>Promise<string>}) {
  const routeParams=new URLSearchParams(location.search),origin=routeParams.get('from'),requestedId=routeParams.get('id')??'';
  const parent=adaptiveParent(origin);
  const requestedView=routeParams.get('view');const initialView=requestedView&&['overview','roster','groups','knockout','schedule','predictions'].includes(requestedView)?requestedView:origin==='predictions'?'predictions':'overview';
  const [listing,setListing]=useState<Listing>(),[id,setId]=useState(''),[data,setData]=useState<AdaptiveSnapshot>();
  const [view,setView]=useState<string>(initialView),[error,setError]=useState(''),[submitting,setBusy]=useState(false),[version,reload]=useState(0);
  const [notice,setNotice]=useState(''),[seedOrder,setSeedOrder]=useState<string[]>([]),[format,setFormat]=useState('groups_knockout');
  const [teamMode,setTeamMode]=useState(false);
  const [seriesId,setSeriesId]=useState(''),[rulesText,setRulesText]=useState('');
  const [defineError,setDefineError]=useState(''),[defineNotice,setDefineNotice]=useState('');
  const [footballRegular,setFootballRegular]=useState('3'),[footballFinal,setFootballFinal]=useState('5');
  const [dominoTarget,setDominoTarget]=useState('');
  const [genericTarget,setGenericTarget]=useState(''),[genericMax,setGenericMax]=useState('');
  const [thirdPlacePrize,setThirdPlacePrize]=useState('');
  const createPanel=useRef<HTMLDetailsElement>(null), draftPanel=useRef<HTMLDetailsElement>(null);
  const [openExistingDraft,setOpenExistingDraft]=useState(false);
  useEffect(()=>{if(!listing||location.pathname.replace(/\/+$/,'')!=='/adaptive-tournament-admin')return;const url=new URL(location.href);if(id)url.searchParams.set('id',id);else url.searchParams.delete('id');url.searchParams.set('view',view);if(url.href!==location.href)history.replaceState(history.state,'',url);},[listing,id,view]);
   const readOnly=listing?.readOnly===true||(import.meta.env.VITE_P08_API_TRANSPORT==='supabase'&&listing?.readOnly!==false);
  const busy=submitting||readOnly;
  const autoSeries=listing?.games!==undefined;
  const gameOptions:(AdminSeries|(AdminGame&{id:string}))[]=listing?.games?.map(game=>({...game,id:game.game_code}))??listing?.series??[];
  const selectedSeries=gameOptions.find(series=>series.id===seriesId);
  const genericGame=Boolean(selectedSeries&&!tournamentRulePreset(selectedSeries.game_code));
  const selectedDraft=Boolean(data?.event.id===id&&data.event.status==='draft'&&data.owner&&data.details&&!data.registrationOpen);
  const pendingSameGame=Boolean(autoSeries&&selectedSeries&&data?.event.id===id&&data.rules.game_code===selectedSeries.game_code&&!['ongoing','completed'].includes(data.event.status));
  function goToExistingDraft() {
    if(createPanel.current)createPanel.current.open=false;
    setError('');setDefineError('');setView('overview');setOpenExistingDraft(true);
  }
  useEffect(()=>{
    if(openExistingDraft&&draftPanel.current){draftPanel.current.open=true;draftPanel.current.scrollIntoView({block:'start'});draftPanel.current.querySelector('summary')?.focus({preventScroll:true});setOpenExistingDraft(false);}
  },[openExistingDraft,view,data?.event.id]);
  async function fetchAdmin<T>(eventId:string, command?:AdminCommand, signal?:AbortSignal):Promise<T> {
    const token=await getToken();
    const response=await fetchTournamentApi('/api/adaptive-tournament'+(eventId?'?id='+encodeURIComponent(eventId):''),{
      method:command?'POST':'GET',headers:{Authorization:'Bearer '+token,...(command?{'Content-Type':'application/json'}:{})},
      body:command?JSON.stringify(command):undefined,signal,
    });
    const output=await response.json();
    if(!response.ok) throw new Error(output.error||'درخواست انجام نشد.');
    return output as T;
  }
  useEffect(()=>{
    const abort=new AbortController();
    void fetchAdmin<Listing>('',undefined,abort.signal).then(result=>{
      if(!abort.signal.aborted){setListing(result);setId(old=>result.readOnly?'':eventFromList(old||requestedId,result.events));}
    }).catch(e=>{if(!abort.signal.aborted)setError(e.message)});
    return ()=>abort.abort();
  },[version,getToken]);
  useEffect(()=>{
    const abort=new AbortController();
    setData(undefined);setSeedOrder([]);
    if(id)void fetchAdmin<AdaptiveSnapshot>(id,undefined,abort.signal).then(result=>{
      if(!abort.signal.aborted){setData(result);setSeedOrder(result.seedCandidates?.map(row=>row.player_id)??[]);}
    }).catch(e=>{if(!abort.signal.aborted)setError(e.message)});
    return ()=>abort.abort();
  },[id,version,getToken]);

  const submit:Submit = async command=>{
    if(busy)return;
    setBusy(true);setError('');setNotice('');
    if(command.kind==='define'){setDefineError('');setDefineNotice('');}
    try {
      if(command.kind==='define'){
        const result=await fetchAdmin<{id:string}>('',command);if(createPanel.current)createPanel.current.open=false;setId(result.id);setView('overview');reload(old=>old+1);setDefineNotice('پیش‌نویس مسابقه ساخته شد.');
      }else{
        const result=await fetchAdmin<AdaptiveSnapshot>(id,command);
        if(result.event.id===id)setData(result);
        if(command.kind==='edit-details')setListing(old=>old?{...old,events:old.events.map(entry=>entry.id===result.event.id?result.event:entry)}:old);
        if(command.kind==='archive'){setId('');reload(old=>old+1);}
      }
      setNotice(command.kind==='edit-public-rules'?'متن قوانین و تاریخچه ذخیره شد؛ اعلان برای ثبت‌نام‌کنندگان ثبت شد.':'عملیات ثبت شد.');
    }catch(e){const message=e instanceof Error?e.message:'درخواست انجام نشد.';if(command.kind==='define'){
      setDefineError(message.includes('شمارهٔ سری قابل رد کردن نیست')?'برای این بازی یک مسابقه هنوز به شروع رسمی نرسیده است. از فهرست «انتخاب مسابقه»، پیش‌نویس موجود را باز و ویرایش کنید.':message);
    }else setError(message);}
    finally{setBusy(false)}
  };
  function define(event:FormEvent<HTMLFormElement>) {
    event.preventDefault();setDefineError('');setDefineNotice('');
    if(pendingSameGame){setDefineError('مسابقهٔ انتخاب‌شده هنوز به شروع رسمی نرسیده است. همان مسابقه را مدیریت کنید.');return;}
    const fields=new FormData(event.currentTarget);
    try {
      if(!rulesText.trim())throw new Error('قوانین موتور هنوز تکمیل نشده‌اند؛ تنظیمات مسابقه را بررسی کنید.');
      const rules=readTournamentRules(JSON.parse(rulesText));
      if(!rules||rules.format!==format||rules.game_code!==selectedSeries?.game_code||rules.capacity_unit!==(teamMode?'teams':'players'))throw new Error('قوانین با قالب انتخاب‌شده سازگار نیستند.');
      if(rules.game_code==='domino'&&(!dominoTarget||Number(dominoTarget)!==rules.knockout.score.winner_min))throw new Error('تعداد برد یا امتیاز لازم برای دومینو را تعیین کنید.');
      if(genericGame&&(!genericTarget||!genericMax||Number(genericTarget)!==rules.knockout.score.winner_min||Number(genericMax)!==rules.knockout.score.max))throw new Error('هدف برد و سقف امتیاز بازی را تعیین کنید.');
      const configuredRules=withThirdPlacePrize(rules,thirdPlacePrize);
      if(!configuredRules)throw new Error('مشخص کنید آیا مقام سوم جایزه دارد یا خیر.');
      void submit({kind:'define',rules:configuredRules,title:String(fields.get('title')),...(autoSeries?{gameCode:selectedSeries?.game_code}:{seriesId:String(fields.get('series'))}),capacity:Number(fields.get('capacity')),
        details:readDetailsForm(fields)});
    }catch(e){setDefineError(e instanceof SyntaxError?'متن تنظیمات JSON معتبر نیست.':String((e as Error).message))}
  }
  const allowed=(permission:string)=>data?.permissions.includes(permission as AdaptiveSnapshot['permissions'][number]);
  const closed=data?.event.status==='completed';
  const grouped=data?.rules.format==='groups_knockout';
  const resultAccess=Boolean(allowed('results'));
  const officialResultAllowed=!data?.officialStartRequired||data.event.status==='ongoing';
  const groups=data?.group?readGroupStage(data.group):[];
  const pendingGroup=groups.some(group=>!group.complete||group.unresolvedTie);
  const predictionAccess=Boolean(import.meta.env.VITE_P07_PREDICTIONS==='true'&&listing?.owner&&data?.owner&&data.event.id===id&&!readOnly);
  const sections=[['overview','وضعیت'],...(allowed('registrations')?[['roster','ثبت‌نام و ذخیره']]:[]),
    ...(grouped&&(allowed('groups')||allowed('results'))?[['groups','مرحلهٔ گروهی']]:[]),
    ...(resultAccess||allowed('groups')&&allowed('schedule')?[['knockout',data?.rules.knockout.third_place?'حذفی، فینال و رده‌بندی':'حذفی و فینال']]:[]),
    ...(data?.schedule?[['schedule','زمان‌بندی']]:[]),
    ...(predictionAccess?[['predictions','پیش‌بینی‌ها']]:[])];
  const visibleView=sections.some(([key])=>key===view)?view:'overview';
  const act=(label:string,command:AdminCommand,reason?:string)=><Action label={label} reason={reason} busy={busy} onClick={()=>void submit(command)}/>;
  function selectSeries(id:string) {
    setSeriesId(id);setDefineError('');setDefineNotice('');setFootballRegular('3');setFootballFinal('5');setDominoTarget('');setGenericTarget('');setGenericMax('');setThirdPlacePrize('');
    const game=gameOptions.find(series=>series.id===id)?.game_code;
    const preset=game==='football'?footballTournamentRulePreset():game?(tournamentRulePreset(game)??genericTournamentRulePreset(game,1,1)):undefined;
    setFormat(preset?.format??'groups_knockout');
    setTeamMode(false);
    setRulesText(preset?JSON.stringify({...preset,seeding:preset.format==='groups_knockout'?'ranked':preset.seeding},null,2):'');
  }
  function setDraftPreset(nextFormat:string, teams:boolean) {
    let rules;
    try { rules=readTournamentRules(JSON.parse(rulesText)); } catch { return; }
    if (!rules) return;
    const {group,team,...rest}=rules;
    const nextGroup=group??(rules.game_code==='football'?footballTournamentRulePreset(rules.knockout.score.max,rules.knockout.stage_scores.final?.max??5)?.group:rules.game_code==='domino'?withDominoScoreTarget(tournamentRulePreset('domino')!,rules.knockout.score.winner_min)?.group:(tournamentRulePreset(rules.game_code)??genericTournamentRulePreset(rules.game_code,rules.knockout.score.winner_min,rules.knockout.score.max))?.group);
    setRulesText(JSON.stringify({...rest,format:nextFormat,seeding:nextFormat!==rules.format?(nextFormat==='groups_knockout'?'ranked':'random'):rules.seeding,capacity_unit:teams?'teams':'players',
      ...(nextFormat==='groups_knockout'?{group:nextGroup}:{}),
      ...(teams?{team:team??{size:2,mode:'shared',roster_changes:'locked'}}:{})},null,2));
  }
  function changeFootballTargets(regular:string,final:string) {
    setFootballRegular(regular);setFootballFinal(final);setDefineError('');setDefineNotice('');
    if(!regular||!final||!draftRules)return;
    const rules=withFootballGoalTargets(draftRules,Number(regular),Number(final));
    if(rules)setRulesText(JSON.stringify(rules,null,2));
  }
  function changeDominoTarget(target:string) {
    setDominoTarget(target);setDefineError('');setDefineNotice('');
    if(!target||!draftRules)return;
    const rules=withDominoScoreTarget(draftRules,Number(target));
    if(rules)setRulesText(JSON.stringify(rules,null,2));
  }
  function changeGenericTargets(target:string,max:string) {
    setGenericTarget(target);setGenericMax(max);setDefineError('');setDefineNotice('');
    if(!target||!max||!draftRules)return;
    const rules=withGenericScoreTargets(draftRules,Number(target),Number(max));
    if(rules)setRulesText(JSON.stringify(rules,null,2));
  }
  function editAdvancedRules(text:string) {
    setRulesText(text);setDefineError('');setDefineNotice('');
    if(genericGame)try {
      const parsed=readTournamentRules(JSON.parse(text));
      if(parsed&&parsed.game_code===selectedSeries?.game_code){setGenericTarget(String(parsed.knockout.score.winner_min));setGenericMax(String(parsed.knockout.score.max));}
    }catch{/* Invalid text remains editable. */}
    if(selectedSeries?.game_code==='football')try {
      const parsed=readTournamentRules(JSON.parse(text));
      if(parsed?.game_code==='football'){
        setFootballRegular(String(parsed.knockout.score.max));
        setFootballFinal(String(parsed.knockout.stage_scores.final?.max??parsed.knockout.score.max));
      }
    }catch{/* Invalid text remains editable and is rejected with a visible message on submit. */}
    if(selectedSeries?.game_code==='domino')try {
      const parsed=readTournamentRules(JSON.parse(text));
      if(parsed?.game_code==='domino')setDominoTarget(String(parsed.knockout.score.winner_min));
    }catch{/* Invalid text remains editable and is rejected on submit. */}
  }
  let draftRules:ReturnType<typeof readTournamentRules>;
  try { draftRules=readTournamentRules(JSON.parse(rulesText)); } catch { draftRules=undefined; }
  const name=(playerId:string)=>data?.group?.groups.flatMap(group=>group.entrants).find(player=>player.playerId===playerId)?.displayName
    ||data?.group?.groups.flatMap(group=>group.entrants).find(player=>player.playerId===playerId)?.publicId||'جایگاه تعیین‌نشده';
  const groupResultParticipant=(playerId:string)=>{
    const entrant=data?.group?.groups.flatMap(group=>group.entrants).find(player=>player.playerId===playerId);
    return resultParticipant(entrant?.displayName,entrant?.publicId);
  };

  const seedControls=data?.seedCandidates?.length>0&&<fieldset><legend>ترتیب سیدها</legend><ol>{seedOrder.map((player,index)=><li key={player}>
            {data.seedCandidates.find(row=>row.player_id===player)?.display_name||data.seedCandidates.find(row=>row.player_id===player)?.plato_id}
            <button type="button" className="outline-button" disabled={!index||busy} onClick={()=>setSeedOrder(old=>{
              const next=[...old];[next[index-1],next[index]]=[next[index],next[index-1]];return next;
            })}>بالا</button></li>)}</ol></fieldset>;
  return <main className="p05-admin" dir="rtl">
    <header><a className="outline-button" href={parent.href}>{parent.label}</a><h1>مدیریت تطبیقی مسابقات</h1><p>ثبت‌نام، مراحل مسابقه و نتایج رسمی</p></header>
    {error&&<p role="alert" className="p05-error">{error}</p>}{notice&&<p role="status">{notice}</p>}
    {listing?.readOnly&&listing.owner&&<p role="status">هویت مالک تأیید شد. این مرحله فقط خواندنی است؛ عملیات ثبت و تغییر مسابقات غیرفعال است.</p>}
    {listing&&<div className="p05-toolbar">
      <label>انتخاب مسابقه<select value={id} disabled={busy} onChange={event=>{setId(event.target.value);setView(initialView);setError('');setDefineError('');setOpenExistingDraft(false);if(createPanel.current)createPanel.current.open=false;}}>
        <option value="">انتخاب کنید</option>{listing.events.map(event=><option key={event.id} value={event.id}>{event.title}{event.seriesNumber?` · سری ${event.seriesNumber.toLocaleString('fa-IR')}`:''}</option>)}
      </select></label>
      <button type="button" className="outline-button" disabled={submitting} onClick={()=>reload(old=>old+1)}>تازه‌سازی</button>
    </div>}
    {selectedDraft&&data&&<section className="p05-card" aria-label="پیش‌نویس موجود"><h2>{data.event.title}</h2><p>پیش‌نویس ذخیره شده است؛ برای تکمیل اطلاعات، همین مسابقه را ویرایش کنید.</p><button type="button" className="gold-button" disabled={busy} onClick={goToExistingDraft}>ویرایش پیش‌نویس موجود</button></section>}
    {listing?.owner&&<details className="p05-card" ref={createPanel}><summary>ساخت مسابقهٔ جدید و قوانین</summary>
      <form className="p05-form" onSubmit={define} onInvalidCapture={()=>{setDefineError('فیلدهای الزامی و مقادیر فرم را بررسی کنید.');setDefineNotice('');}}>
        <label>عنوان<input name="title" required maxLength={120}/></label>
        <label>{autoSeries?'بازی':'لیگ و سری رسمی'}<select name="series" required value={selectedSeries?.id??''} onChange={event=>selectSeries(event.target.value)}><option value="">انتخاب کنید</option>{gameOptions.map(series=><option key={series.id} value={series.id}>{series.game_label}{'series_number' in series?` · سری ${series.series_number.toLocaleString('fa-IR')}`:''}</option>)}</select></label>
        {autoSeries&&selectedSeries&&<small>شمارهٔ سری هنگام ساخت پیش‌نویس بر اساس بازی و قالب به‌طور خودکار ثبت می‌شود.</small>}
        {pendingSameGame&&<p role="status">برای این بازی، مسابقهٔ فعلی هنوز به شروع رسمی نرسیده است. {selectedDraft?<button type="button" className="outline-button" onClick={goToExistingDraft}>ویرایش پیش‌نویس موجود</button>:'همان مسابقه را از بخش مدیریت ادامه دهید.'}</p>}
        <div className="p05-fields"><label>قالب<select value={format} onChange={event=>{
          const next=event.target.value;setFormat(next);
          setDraftPreset(next,teamMode);
        }}><option value="groups_knockout">گروهی و حذفی</option><option value="knockout_only">حذفی مستقیم</option></select></label>
        <label>شرکت‌کننده<select value={teamMode?'teams':'players'} onChange={event=>{
          const teams=event.target.value==='teams';setTeamMode(teams);setDraftPreset(format,teams);
        }}><option value="players">بازیکن</option><option value="teams">تیم</option></select></label>
        <label>ظرفیت {teamMode?'تیم':'بازیکن'}<input type="number" name="capacity" defaultValue={32} min={2} max={128} required/></label></div>
        {selectedSeries?.game_code==='football'&&<fieldset>
          <legend>قوانین امتیاز فوتبال</legend>
          <div className="p05-fields">
            <label>گل لازم برای برد در بازی‌های عادی<input name="footballRegularGoals" type="number" inputMode="numeric" min={1} max={999} required value={footballRegular} onChange={event=>changeFootballTargets(event.target.value,footballFinal)}/></label>
            <label>گل لازم برای برد در فینال و رده‌بندی<input name="footballFinalGoals" type="number" inputMode="numeric" min={1} max={999} required value={footballFinal} onChange={event=>changeFootballTargets(footballRegular,event.target.value)}/></label>
          </div>
          <small>الگوی مصوب: برنده باید دقیقاً به تعداد گل تعیین‌شده برسد؛ تنظیمات پاس و تاکتیکی در قوانین قابل نمایش ثبت می‌شوند.</small>
          {format==='groups_knockout'&&draftRules?.group&&<small>گروه‌های {draftRules.group.size.toLocaleString('fa-IR')} نفره، صعود {draftRules.group.qualifiers.toLocaleString('fa-IR')} نفر؛ برد {draftRules.group.points.win.toLocaleString('fa-IR')}، مساوی {draftRules.group.points.draw.toLocaleString('fa-IR')}، باخت {draftRules.group.points.loss.toLocaleString('fa-IR')} امتیاز.</small>}
        </fieldset>}
        {selectedSeries?.game_code==='domino'&&<label>حداقل تعداد برد یا امتیاز لازم برای برد<input name="dominoTarget" type="number" inputMode="numeric" min={1} max={999} required value={dominoTarget} onChange={event=>changeDominoTarget(event.target.value)} /></label>}
        {genericGame&&<fieldset><legend>قوانین امتیاز بازی جدید</legend><div className="p05-fields">
          <label>حداقل امتیاز یا تعداد برد لازم برای پیروزی<input type="number" min={1} max={999} required value={genericTarget} onChange={event=>changeGenericTargets(event.target.value,genericMax)}/></label>
          <label>حداکثر امتیاز مجاز<input type="number" min={Number(genericTarget)||1} max={999} required value={genericMax} onChange={event=>changeGenericTargets(genericTarget,event.target.value)}/></label>
          </div><small>برای نتیجهٔ صرفاً برد و باخت، هر دو مقدار را ۱ وارد کنید. سایر قوانین در تنظیمات پیشرفته قابل ویرایش‌اند.</small>
          {format==='groups_knockout'&&<small>پیش‌فرض قابل ویرایش: گروه ۴ نفره، ۲ صعودکننده، امتیاز برد ۳ و باخت صفر؛ تساوی مجاز نیست.</small>}
        </fieldset>}
        {format==='groups_knockout'&&<label>روش قرعه‌کشی<select disabled={!draftRules||busy} value={draftRules?.seeding??'random'} onChange={event=>{
          if(draftRules)setRulesText(JSON.stringify({...draftRules,seeding:event.target.value},null,2));
        }}><option value="ranked">سیدبندی بر اساس آمار بازیکنان</option><option value="random">قرعه‌کشی تصادفی</option></select></label>}
        <label>جایزهٔ مقام سوم<select name="thirdPlacePrize" required value={thirdPlacePrize} onChange={event=>{
          const choice=event.target.value;setThirdPlacePrize(choice);setDefineError('');setDefineNotice('');
          const next=draftRules&&withThirdPlacePrize(draftRules,choice);
          if(next)setRulesText(JSON.stringify(next,null,2));
        }}><option value="">انتخاب کنید</option><option value="none">ندارد — بدون بازی رده‌بندی</option><option value="awarded">دارد — بازی رده‌بندی برگزار شود</option></select></label>
        <DraftDetailsFields/>
        <details><summary>تنظیمات پیشرفته قوانین موتور</summary><label>قوانین نسخه‌دار (JSON)<textarea dir="ltr" rows={8} value={rulesText} onChange={event=>editAdvancedRules(event.target.value)}/></label></details>
        {defineError&&<p role="alert" className="p05-error">{defineError}</p>}{defineNotice&&<p role="status">{defineNotice}</p>}
        <button className="gold-button" disabled={busy||!selectedSeries||pendingSameGame}>ساخت پیش‌نویس</button>
        {!gameOptions.length&&<small>بازی رسمیِ قابل انتخاب وجود ندارد.</small>}
      </form>
    </details>}
    {listing&&!id&&!listing.events.length&&<p>مسابقه‌ای برای مدیریت در دسترس نیست.</p>}
    {id&&!data&&!error&&<p role="status">در حال دریافت اطلاعات مسابقه…</p>}
    {data&&<section className="p05-card">
      <h2>{data.event.title}</h2><p>{data.event.seriesNumber!=null&&<>سری {data.event.seriesNumber.toLocaleString('fa-IR')} · </>}{statuses[data.event.status]??data.event.status} · {grouped?'گروهی و حذفی':'حذفی مستقیم'} · نسخهٔ قوانین {data.rules.rules_revision.toLocaleString('fa-IR')}</p>
      {visibleView!=='overview'&&<button type="button" className="outline-button" onClick={()=>setView('overview')}>بازگشت به وضعیت همین مسابقه</button>}
      <nav aria-label="بخش‌های مدیریت" className="p05-tabs">{sections.map(([key,label])=><button type="button" key={key} className="outline-button" aria-pressed={visibleView===key} onClick={()=>setView(key)}>{label}</button>)}</nav>
      {visibleView==='predictions'&&predictionAccess&&(data.rosterLocked?
        <UniversalPredictionPage key={data.event.id} managedEventId={data.event.id} getToken={getToken}/>:
        <p role="status">برای مدیریت پیش‌بینی‌ها، ابتدا ثبت‌نام را ببندید و فهرست شرکت‌کنندگان را تأیید و قفل کنید. سپس نسخهٔ عمومی مسابقه را در مرکز اطلاع‌رسانی منتشر کنید.</p>)}
      {visibleView==='overview'&&<div className="p05-actions">
        {data.rules.team&&<p>تیمی · {data.rules.team.size} عضو در هر تیم · {data.rules.team.mode==='member_matrix'?'نتیجهٔ ترکیبی اعضا':'بازی مشترک تیم‌ها'}</p>}
        <p>ثبت‌نام {data.registrationOpen?'باز است':'بسته است'}. فهرست {data.rosterLocked?'تأیید شده است':'هنوز تأیید نشده است'}.</p>
        {data.capacityManagement&&<div className="p05-card" aria-label="آمار ثبت‌نام">
            <h3>ظرفیت و صف ذخیره</h3>
            <p>ظرفیت: {data.capacityManagement.capacity?.toLocaleString('fa-IR')} · فهرست اصلی: {data.capacityManagement.occupied.toLocaleString('fa-IR')} · ذخیره: {data.capacityManagement.reserves.toLocaleString('fa-IR')}</p>
            {data.owner&&(data.capacityManagement.canEdit?<form key={data.capacityManagement.capacity} className="p05-form" onSubmit={event=>{
              event.preventDefault();
              const capacity=Number(new FormData(event.currentTarget).get('capacity'));
              const current=data.capacityManagement!;
              if(!Number.isInteger(capacity)||capacity<Math.max(2,current.occupied)||capacity>128){setError('ظرفیت نمی‌تواند کمتر از فهرست اصلی یا خارج از محدوده مجاز باشد.');return;}
              if(capacity===current.capacity)return;
              if(window.confirm('ظرفیت از '+current.capacity+' به '+capacity+' تغییر کند؟ افزایش ظرفیت، ذخیره‌های واجد شرایط را به ترتیب صف ارتقا می‌دهد.'))void submit({kind:'resize-capacity',expectedCapacity:current.capacity,capacity});
            }}>
              <label>ظرفیت {data.rules.capacity_unit==='teams'?'تیم':'بازیکن'}<input type="number" inputMode="numeric" name="capacity" min={Math.max(2,data.capacityManagement.occupied)} max={128} defaultValue={data.capacityManagement.capacity} required disabled={busy}/></label>
              <small>کاهش ظرفیت، بازیکنان اصلی را حذف یا به ذخیره منتقل نمی‌کند.</small>
              <button className="gold-button" disabled={busy}>ذخیره ظرفیت</button>
            </form>:<small>مهلت تغییر ظرفیت به پایان رسیده است.</small>)}
          </div>}
        {data.owner&&<>
          {data.event.status==='draft'&&data.details&&!data.registrationOpen&&<details className="p05-card" key={data.event.id} ref={draftPanel}>
            <summary>ویرایش اطلاعات پیش‌نویس</summary>
            <form className="p05-form" onSubmit={event=>{
              event.preventDefault();const fields=new FormData(event.currentTarget);
              try { void submit({kind:'edit-details',title:String(fields.get('title')),details:readDetailsForm(fields)}); }
              catch(e){setError(e instanceof Error?e.message:'جزئیات معتبر نیست.');}
            }}>
              <fieldset disabled={busy}>
                <label>عنوان<input name="title" required maxLength={120} defaultValue={data.event.title}/></label>
                <DraftDetailsFields details={data.details}/>
                <small>لیگ و قوانین نسخه‌دار پس از ساخت در این فرم تغییر نمی‌کنند؛ ظرفیت در بخش مستقل ظرفیت و صف ذخیره قابل ویرایش است.</small>
                <button className="gold-button">ذخیره تغییرات پیش‌نویس</button>
              </fieldset>
            </form>
          </details>}
          {data.publicRulesEdit&&<details className="p05-card" key={'rules:'+data.event.id} open>
            <summary>ویرایش متن قوانین مسابقه</summary>
            {data.publicRulesEdit.canEdit?<form key={data.event.id+':'+data.publicRulesEdit.revision} className="p05-form" onSubmit={event=>{
              event.preventDefault();const fields=new FormData(event.currentTarget);
              const text=String(fields.get('publicRules')).trim(),reason=String(fields.get('reason')).trim();
              if(!text||!reason){setError('متن و دلیل اصلاح را وارد کنید.');return;}
              if(text===data.publicRulesEdit!.text){setError('متن قوانین تغییری نکرده است.');return;}
              if(window.confirm('متن جدید در صفحه عمومی منتشر و اصلاحیه به بازیکنان ثبت‌نام‌شده اطلاع داده شود؟'))void submit({kind:'edit-public-rules',expectedRevision:data.publicRulesEdit!.revision,text,reason});
            }}>
              <fieldset disabled={busy}>
                <label>قوانین قابل نمایش به بازیکنان<textarea name="publicRules" rows={8} required maxLength={8000} defaultValue={data.publicRulesEdit.text}/></label>
                <label>دلیل اصلاح (قابل نمایش در اعلان)<textarea name="reason" rows={2} maxLength={500} required/></label>
                <small>فقط متن عمومی تغییر می‌کند؛ ثبت‌نام، جدول، قوانین فنی و امتیازدهی تغییر نمی‌کنند.</small>
                <button className="gold-button">ذخیره و اطلاع‌رسانی اصلاح قوانین</button>
              </fieldset>
            </form>:<p>ویرایش متن پس از شروع رسمی مجاز نیست.</p>}
            {data.publicRulesEdit.history.length>0&&<div className="p05-list"><h4>تاریخچه اصلاح قوانین</h4>
              {data.publicRulesEdit.history.map(entry=><details key={entry.revision}>
                <summary>اصلاحیه {entry.revision.toLocaleString('fa-IR')} · {new Date(entry.changedAt).toLocaleString('fa-IR',{timeZone:'Asia/Tehran'})}</summary>
                <p>دلیل: {entry.reason} · اعلان: {entry.notified.toLocaleString('fa-IR')} حساب</p>
                <label>متن پیشین<textarea readOnly rows={5} value={entry.before}/></label>
                <label>متن اصلاح‌شده<textarea readOnly rows={5} value={entry.after}/></label>
              </details>)}</div>}
          </details>}
          {data.event.status==='draft'&&act('آغاز ثبت‌نام',{kind:'publish'},data.registrationPolicyPending?'سیاست صلاحیت این رشته هنوز تأیید نشده است.':undefined)}
          {data.registrationOpen&&act('بستن ثبت‌نام',{kind:'close'})}
          {!data.rosterLocked&&!closed&&act('تأیید و قفل فهرست',{kind:'lock'},data.event.status==='draft'?'ابتدا ثبت‌نام را آغاز کنید.':data.registrationOpen?'ابتدا ثبت‌نام را ببندید.':data.pendingMain?'درخواست‌های اصلی را بررسی کنید.':undefined)}
          {data.officialStartRequired&&data.event.status==='published'&&<Action label="ثبت شروع رسمی مسابقه" busy={busy}
            reason={data.registrationOpen?'ابتدا ثبت‌نام را ببندید.':!data.rosterLocked?'ابتدا فهرست را تأیید کنید.':!(grouped?data.group:data.knockout)?'ابتدا قرعه و برنامهٔ مرحله اول را ثبت کنید.':undefined}
            onClick={()=>{if(window.confirm('شروع رسمی مسابقه ثبت شود؟'))void submit({kind:'start'});}}/>}
          {data.knockout&&act(data.publicBracket?'پنهان‌کردن براکت':'نمایش عمومی براکت',{kind:'visibility',visible:!data.publicBracket})}
          {!closed&&act('ثبت پایان مسابقه',{kind:'finish'},!officialResultAllowed?'ابتدا شروع رسمی را ثبت کنید.':!data.knockout?.plan.matches.every(match=>match.winnerRegistrationId)?'نتایج همهٔ بازی‌های حذفی را تکمیل کنید.':undefined)}
          {closed&&act('بایگانی مسابقه',{kind:'archive'})}
        </>}
      </div>}
      {visibleView==='roster'&&<div className="p05-list">{!data.roster?.length&&<p>درخواستی ثبت نشده است.</p>}{data.roster?.map(row=><article key={row.id}>
        <h3 className="p05-roster-name">{data.teams?.find(team=>team.registrationId===row.id)?.name||row.display_name||'بازیکن'}</h3>
        {!data.teams?.some(team=>team.registrationId===row.id)&&<small className="p05-roster-id">Plato ID: <bdi dir="ltr">{row.plato_id||'—'}</bdi></small>}
        {data.teams?.find(team=>team.registrationId===row.id)?.members.map(member=><div key={member.platoId}>
          <strong className="p05-roster-name">{member.name} {member.captain?'· کاپیتان':''}</strong><small className="p05-roster-id">Plato ID: <bdi dir="ltr">{member.platoId}</bdi></small>
          {data.owner&&!member.captain&&!data.rosterLocked&&data.rules.team?.roster_changes==='replace_member_before_lock'&&
            <details><summary>جایگزینی عضو</summary><form className="p05-form" onSubmit={event=>{
              event.preventDefault();const fields=new FormData(event.currentTarget);
              void submit({kind:'replace-member',registrationId:row.id,previousId:member.platoId,
                nextId:String(fields.get('nextId')),name:String(fields.get('name')),reason:String(fields.get('reason'))});
            }}><label>شناسهٔ عضو جدید<input name="nextId" required/></label><label>نام عضو جدید<input name="name" required/></label>
              <label>دلیل جایگزینی<input name="reason" required/></label><button className="outline-button" disabled={busy}>ثبت جایگزینی</button></form></details>}
        </div>)}
        <p>{row.is_reserve?'ذخیرهٔ '+row.reserve_position:'فهرست اصلی'} · {row.eligible?'واجد شرایط':'فاقد صلاحیت طبق محرومیت مرکزی'} · {({pending:'در انتظار',approved:'تأیید',rejected:'رد شده',registered:'ثبت‌شده',withdrawn:'انصراف داده'})[row.status]||row.status}</p>
        {row.status==='pending'&&!data.rosterLocked&&<div className="p05-actions">
          {act('تأیید درخواست',{kind:'review',registrationId:row.id,approved:true},row.is_reserve?'ابتدا متقاضی باید از صف ارتقا یابد.':!row.eligible?'متقاضی واجد شرایط نیست.':undefined)}
          {act('رد درخواست',{kind:'review',registrationId:row.id,approved:false})}
        </div>}
        {data.owner&&!readOnly&&data.event.status==='published'&&!data.registrationOpen&&!data.rosterLocked&&!data.group&&!data.knockout&&!data.groupSeeding&&data.rules.capacity_unit==='players'&&data.details?.requireProfileScreenshot!==true&&row.status==='approved'&&!row.is_reserve&&!(data.roster??[]).some(entry=>['pending','registered','approved'].includes(entry.status)&&(entry.is_reserve||entry.status!=='approved'))&&
          <OwnerIndividualReplacement tournamentId={data.event.id} registrationId={row.id} disabled={busy} onApplied={()=>{setNotice('جایگزینی بازیکن ثبت شد.');setError('');reload(old=>old+1);}}/>}
        {data.capacityManagement?.canWithdraw&&['pending','approved','registered'].includes(row.status)&&
          <button type="button" className="outline-button" disabled={busy} onClick={()=>{
            if(window.confirm('آیا حذف این شرکت‌کننده از مسابقه قطعی است؟ سابقه باقی می‌ماند و در صورت خالی شدن ظرفیت، ذخیره واجد شرایط ارتقا می‌یابد.'))void submit({kind:'record-withdrawal',registrationId:row.id});
          }}>{data.owner?'ثبت انصراف':'حذف از مسابقه'}</button>}
        {data.owner&&data.officialStartRequired&&data.event.status==='ongoing'&&data.rules.capacity_unit==='players'&&!row.is_reserve&&['approved','registered'].includes(row.status)&&<RewardsWithdrawalIncident registrationId={row.id} disabled={busy}/>}
      </article>)}</div>}
      {visibleView==='groups'&&<>
        {!data.group&&allowed('groups')&&<>
          {data.rules.seeding==='ranked'&&data.rosterLocked&&data.seedCandidates?.length&&data.rules.group&&(data.owner||data.groupSeeding)?
            <GroupSeedingEditor key={data.event.id+':'+(data.groupSeeding?.revision??0)} candidates={data.seedCandidates}
              saved={data.groupSeeding} groupSize={data.rules.group.size} owner={data.owner} busy={busy} onSubmit={submit}/>:
            <>{seedControls}{act('قرعه و برنامهٔ گروهی',{kind:'groups',orderedPlayerIds:seedOrder},!data.rosterLocked?'ابتدا فهرست را تأیید کنید.':
              data.rules.seeding==='ranked'&&!data.seedCandidates?.length?'فهرست سیدبندی آماده نیست.':undefined)}</>}
        </>}
        {data.group&&data.groupSeeding&&data.seedCandidates?.length&&data.rules.group&&<details><summary>مشاهدهٔ سیدبندی زمان قرعه‌کشی</summary><GroupSeedingEditor
          key={data.event.id+':historical:'+data.groupSeeding.revision} candidates={data.seedCandidates} saved={data.groupSeeding}
          groupSize={data.rules.group.size} owner={false} busy={false} finalized onSubmit={submit}/></details>}
        {groups.map(group=><article key={group.groupId} className="p05-group"><h3>گروه <bdi>{footballGroupLabel(data.rules.game_code,group.groupId)}</bdi></h3>
          <table><thead><tr><th>رتبه</th><th>بازیکن</th><th>امتیاز</th><th>تفاضل</th></tr></thead><tbody>
            {group.standings.map(row=><tr key={row.entrant.playerId}><td>{row.rank}</td><td>{row.entrant.displayName||row.entrant.publicId}</td><td>{row.points}</td><td>{row.scoreFor-row.scoreAgainst}</td></tr>)}</tbody></table>
          <p>صعودکنندگان رسمی {group.officialQualifiers.map(row=>row.displayName||row.publicId).join('، ')||'هنوز تأیید نشده‌اند'}</p>
          {!data.group.finalized&&group.guaranteed.length>0&&<p>صعود قطعی {group.guaranteed.map(row=>row.displayName||row.publicId).join('، ')}</p>}
          {group.unresolvedTie&&<p>تساوی در جایگاه صعود نیاز به تعیین تکلیف دارد.</p>}
          {group.unresolvedTie&&!closed&&group.unresolvedSets.map(tied=><div key={tied.join(',')}>
            {group.unresolvedTie==='playoff'&&allowed('groups')&&tied.length===2&&
              act('برنامهٔ بازی اضافه',{kind:'playoff',groupId:group.groupId,participants:[tied[0],tied[1]],expectedRevision:data.group.revision},
                data.group.matches.some(match=>match.playoff&&tied.includes(match.player_one_id)&&tied.includes(match.player_two_id))?'بازی اضافه از قبل ثبت شده است.':undefined)}
            {group.unresolvedTie==='owner_review'&&data.owner&&<form className="p05-form" onSubmit={event=>{
              event.preventDefault();const fields=new FormData(event.currentTarget);
              void submit({kind:'tie',groupId:group.groupId,order:tied.map((_,index)=>String(fields.get('position'+index))),
                expectedRevision:data.group.revision,reason:String(fields.get('reason')),evidenceRef:String(fields.get('evidence'))});
            }}>{tied.map((_,index)=><label key={index}>جایگاه {index+1}<select name={'position'+index} defaultValue={tied[index]}>{tied.map(player=><option value={player} key={player}>{name(player)}</option>)}</select></label>)}
              <label>دلیل تصمیم<input name="reason" required/></label><label>مرجع مستند<input name="evidence" required/></label>
              <button className="gold-button" disabled={busy}>ثبت تصمیم مالک</button></form>}
          </div>)}
          <div className="p05-list">{data.group.matches.filter(match=>match.groupId===group.groupId).map(match=><details key={match.id}>
            <summary>{match.playoff?'بازی اضافه':'دور '+match.round} · {name(match.player_one_id)} و {name(match.player_two_id)} · {match.player_one_score??'–'} : {match.player_two_score??'–'}{data.rules.group?.direct_forfeit&&match.outcome==='forfeit'&&match.winner_id?' · عدم حضور '+name(match.winner_id===match.player_one_id?match.player_two_id:match.player_one_id):''}</summary>
            {match.scheduled_at&&<p>{new Date(match.scheduled_at).toLocaleString('fa-IR',{timeZone:'Asia/Tehran'})}</p>}
            {allowed('schedule')&&match.status==='scheduled'&&!closed&&<form className="p05-form" onSubmit={event=>{
              event.preventDefault();const time=new FormData(event.currentTarget).get('time');void submit({kind:'schedule',matchId:match.id,scheduledAt:String(time)+':00+03:30'});
            }}><label>زمان بازی به وقت تهران<input type="datetime-local" name="time" required/></label><button className="outline-button" disabled={busy}>ذخیره زمان</button></form>}
            {resultAccess&&!closed&&officialResultAllowed&&data.rules.team?.mode==='member_matrix'&&<TeamResultForm phase="group" matchId={match.id}
              teams={[match.player_one_id,match.player_two_id].map(player=>data.teams?.find(team=>team.playerId===player))}
              revision={match.revision} stageRevision={data.group.revision} busy={busy} submit={submit} memberForfeit={Boolean(data.rules.team.member_forfeit_score)}/>}
            {resultAccess&&!closed&&officialResultAllowed&&<ResultForm matrix={data.rules.team?.mode==='member_matrix'} submit={submit} busy={busy} action="group-result" matchId={match.id} group
              revision={match.revision} stageRevision={data.group.revision} scores={[match.player_one_score,match.player_two_score]}
               participants={[groupResultParticipant(match.player_one_id),groupResultParticipant(match.player_two_id)]}
              footballNoDraw={data.rules.game_code==='football'&&!data.rules.group.score.allow_draw} directForfeit={data.rules.group.direct_forfeit} savedMode={data.rules.group.direct_forfeit&&match.outcome==='forfeit'?(match.winner_id===match.player_one_id?'forfeit-one':match.winner_id===match.player_two_id?'forfeit-two':undefined):undefined} scoreTiebreak={data.rules.group.score.winner_method==='tiebreak'} noShow={data.rules.group.score.no_show}/>}
          </details>)}</div>
        </article>)}
        {data.group&&!data.group.finalized&&resultAccess&&officialResultAllowed&&act('تأیید نتایج گروهی',{kind:'confirm-groups',expectedRevision:data.group.revision},
          pendingGroup?'ابتدا نتایج ناقص و تساوی‌های حل‌نشده را بررسی کنید.':undefined)}
      </>}
      {visibleView==='schedule'&&<div className="p05-list">
        {!data.schedule?.length&&<p>هنوز بازی‌ای برای زمان‌بندی وجود ندارد.</p>}
        {data.schedule?.map(match=><details key={match.id}>
          <summary><bdi>{match.label}</bdi></summary>
          {match.scheduledAt&&<p>{new Date(match.scheduledAt).toLocaleString('fa-IR',{timeZone:'Asia/Tehran'})}</p>}
          {match.editable&&!closed&&<form className="p05-form" onSubmit={event=>{
            event.preventDefault();
            const time=String(new FormData(event.currentTarget).get('time'))+':00+03:30';
            void submit(match.knockoutRevision===undefined
              ? {kind:'schedule',matchId:match.id,scheduledAt:time}
              : {kind:'knockout-schedule',matchId:match.id,scheduledAt:time,revision:match.knockoutRevision});
          }}><label>زمان بازی به وقت تهران<input type="datetime-local" name="time" required/></label>
            <button className="outline-button" disabled={busy}>ذخیره زمان</button></form>}
        </details>)}
      </div>}
      {visibleView==='knockout'&&<>
        {!data.knockout&&!grouped&&seedControls}
        {!data.knockout&&resultAccess&&act('قرعهٔ رسمی حذفی',{kind:'draw',orderedPlayerIds:!grouped?seedOrder:undefined},!data.rosterLocked?'ابتدا فهرست را تأیید کنید.':grouped&&!data.group?.finalized?'ابتدا صعودکنندگان گروه‌ها را تأیید کنید.':undefined)}
        {data.knockout&&<>
          {data.knockout.plan.byeCount>0&&<p>صعود مستقیم · {data.knockout.plan.byeEntrants.map(player=>player.displayName).join('، ')}</p>}
          {data.knockout.plan.matches.map(match=>{
            const {plan,revision}=data.knockout;
            const a=resolveKnockoutSlot(match.slotOne,plan.matches),b=resolveKnockoutSlot(match.slotTwo,plan.matches);
            const key=match.stage==='preliminary'||match.stage==='final'||match.stage==='third_place'?match.stage:'round';
            const rule=data.rules.knockout.stage_scores[key]??data.rules.knockout.score;
            return <details key={match.id}><summary>{stages[match.stage]||'مرحله '+match.stage.slice(1)+' نفره'} · {a?.displayName??'در انتظار صعود'} و {b?.displayName??'در انتظار صعود'} · {match.scoreOne??'–'} : {match.scoreTwo??'–'}</summary>
              {match.scheduledAt&&<p>{new Date(match.scheduledAt).toLocaleString('fa-IR',{timeZone:'Asia/Tehran'})}</p>}
              {allowed('schedule')&&!closed&&!match.recordedDecision&&<form className="p05-form" onSubmit={event=>{
                event.preventDefault();const time=new FormData(event.currentTarget).get('time');void submit({kind:'knockout-schedule',matchId:match.id,scheduledAt:String(time)+':00+03:30',revision});
              }}><label>زمان بازی به وقت تهران<input type="datetime-local" name="time" required/></label><button className="outline-button" disabled={busy}>ذخیره زمان</button></form>}
              {!closed&&resultAccess&&officialResultAllowed&&data.rules.team?.mode==='member_matrix'&&<TeamResultForm phase="knockout" matchId={match.id}
              teams={[a,b].map(player=>data.teams?.find(team=>team.registrationId===player?.registrationId))}
              revision={revision} busy={busy} submit={submit} memberForfeit={Boolean(data.rules.team.member_forfeit_score)} allowTiebreak={rule.winner_method==='tiebreak'}/>}
              {!closed&&resultAccess&&officialResultAllowed&&<ResultForm matrix={data.rules.team?.mode==='member_matrix'} submit={submit} busy={busy} action="knockout-result" matchId={match.id} revision={match.recordedDecision?revision:0}
                stageRevision={revision} disabled={!a||!b} winner={match.winnerRegistrationId} scores={[match.scoreOne,match.scoreTwo]}
                 participants={[resultParticipant(a?.displayName,a?.platoId),resultParticipant(b?.displayName,b?.platoId)]}
                scoreTiebreak={rule.winner_method==='tiebreak'} noShow={rule.no_show}/>}</details>;
          })}
          <ol>{knockoutRankings(data.knockout.plan).map(row=><li key={row.placement}>رتبه {row.placement} · {row.entrants.map(entrant=>entrant.displayName).join('، ')}</li>)}</ol>
        </>}
      </>}
    </section>}
  </main>;
}


