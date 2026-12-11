import React,{useState} from 'react';
import {supabase} from './supabase';
import {resolveCurrentPlatoIds} from './playerIdDisplay';
import Series4PredictionReport from './Series4PredictionReport';
import PredictionCampaignManager from './PredictionCampaignManager';

const HEADER='PLATO LAND | سری چهارم تخته‌نرد';
const TELEGRAM_LIMIT=4096;

type RegistrationReportKind='registration_main'|'registration_waitlist'|'registration_withdrawn';
const registrationReports={registration_main:{status:'main',title:'لیست ثبت‌نام‌کنندگان اصلی'},registration_waitlist:{status:'waitlist',title:'لیست بازیکنان رزرو'},registration_withdrawn:{status:'withdrawn',title:'لیست انصراف‌دهندگان / خارج‌شده‌ها'}} as const;
function isRegistrationReport(kind:ReportKind):kind is RegistrationReportKind{return Object.prototype.hasOwnProperty.call(registrationReports,kind);}
type KnockoutStage='R16'|'R8'|'R4'|'THIRD'|'R2';
type StageReportKind=`knockout_${KnockoutStage}_schedule`|`knockout_${KnockoutStage}_results`;
type ReportKind=RegistrationReportKind|'schedule'|'results'|'bracket'|'knockout'|StageReportKind|'ranking'|'pots'|'groups';
const knockoutStages:KnockoutStage[]=['R16','R8','R4','THIRD','R2'];
const knockoutStageLabels:Record<KnockoutStage,string>={R16:'یک‌هشتم نهایی',R8:'یک‌چهارم نهایی',R4:'نیمه‌نهایی',THIRD:'رده‌بندی',R2:'فینال'};
function isStageReport(kind:ReportKind):kind is StageReportKind{return kind.startsWith('knockout_');}

type Row = {
  match_date:string;
  group_name:string;
  player_a_plato_id:string;
  player_b_plato_id:string;
  result_status:string;
  score_a:number|null;
  score_b:number|null;
};

type RankingPlayer = {
  id:string;
  plato_id:string;
  registration_status:'main'|'waitlist';
  games_played:number|null;
  games_won:number|null;
};

function rankSeries4Players(items:RankingPlayer[]):RankingPlayer[]{
  return [...items].sort((a,b)=>{
    const aValid=a.games_played!==null&&a.games_won!==null&&a.games_played>0;
    const bValid=b.games_played!==null&&b.games_won!==null&&b.games_played>0;
    if(aValid&&!bValid)return -1;
    if(!aValid&&bValid)return 1;
    if(aValid&&bValid){
      const rateDiff=(b.games_won!/b.games_played!)-(a.games_won!/a.games_played!);
      if(rateDiff!==0)return rateDiff;
    }
    if(a.games_played!==null&&b.games_played!==null&&a.games_played!==b.games_played)
      return a.games_played-b.games_played;
    if(a.games_won!==null&&b.games_won!==null&&a.games_won!==b.games_won)
      return b.games_won-a.games_won;
    return a.plato_id.localeCompare(b.plato_id,'en',{sensitivity:'base'});
  });
}

export default function Series4TelegramPreview(){
  const [showCampaigns,setShowCampaigns]=useState(false);
  const [kind,setKind]=useState<ReportKind>('schedule');
  const [date,setDate]=useState('');
  const [group,setGroup]=useState('ALL');
  const [preview,setPreview]=useState('');
  const [sections,setSections]=useState<string[]>([]);
  const [busy,setBusy]=useState(false);
  const [error,setError]=useState('');
  const [copied,setCopied]=useState(false);
  const announcement=sections.length
    ? HEADER+'\n'+sections.map(section=>section.slice(HEADER.length+1)).join('\n\n────────\n\n')
    : preview;
  const overLimit=announcement.length>TELEGRAM_LIMIT;
  const isGroupReport=kind==='schedule'||kind==='results';
  async function knockoutReport(stage?:KnockoutStage,resultsOnly=false):Promise<{text:string;emptyReason?:'bracket_missing'|'results_missing'}> {
    if(!supabase)return {text:''};
    const [draw,results,schedule]=await Promise.all([
      supabase.from('plato_land_series4_knockout_draw').select('bracket').maybeSingle(),
      supabase.from('plato_land_series4_knockout_scores').select('match_id,score_a,score_b'),
      supabase.from('plato_land_series4_knockout_schedule').select('dates').maybeSingle(),
    ]);
    if(draw.error||results.error||schedule.error)throw Error('دریافت نتایج حذفی ناموفق بود.');
    const bracket=draw.data?.bracket as unknown as ({mode?:string;resolvedSlots?:Record<string,string>;firstRound:Array<{id:string;a:{group?:string;rank?:number;label?:string;plato_id:string};b:{group?:string;rank?:number;label?:string;plato_id:string}}>;laterRounds:Array<Array<{id:string;fromA:string;fromB:string}>>;thirdPlace?:{id:string;fromA:string;fromB:string}}|undefined);
    if(!bracket)return {text:'',emptyReason:'bracket_missing'};
    const scoreById=new Map((results.data??[]).map(row=>[row.match_id,row]));
    const participants=new Map<string,[string,string]>();
    const firstRound=bracket.firstRound;
    for(const match of firstRound){
      participants.set(match.id,[bracket.resolvedSlots?.[(match.a.group??'')+(match.a.rank??'')]||match.a.label||match.a.plato_id,bracket.resolvedSlots?.[(match.b.group??'')+(match.b.rank??'')]||match.b.label||match.b.plato_id]);
    }
    const advance=(id:string,loser=false)=>{
      const score=scoreById.get(id),pair=participants.get(id);
      if(!score||!pair||Number(score.score_a)===Number(score.score_b))return `برندهٔ بازی ${id}`;
      const aWins=Number(score.score_a)>Number(score.score_b);
      return pair[(aWins!==loser)?0:1];
    };
    const rows:Array<{id:string;stage:KnockoutStage;a:string;b:string}> = firstRound.map(match=>({id:match.id,stage:'R16',a:participants.get(match.id)![0],b:participants.get(match.id)![1]}));
    for(const round of bracket.laterRounds as Array<Array<{id:string;fromA:string;fromB:string}>>){
      for(const match of round){const a=advance(match.fromA),b=advance(match.fromB);participants.set(match.id,[a,b]);rows.push({id:match.id,stage:match.id.split('-')[0] as KnockoutStage,a,b});}
    }
    if(bracket.thirdPlace){const match=bracket.thirdPlace as {id:string;fromA:string;fromB:string};rows.push({id:match.id,stage:'THIRD',a:advance(match.fromA,true),b:advance(match.fromB,true)});}
    const selected=rows.filter(row=>!stage||row.stage===stage).filter(row=>!resultsOnly||scoreById.has(row.id));
    const lines=selected.map(row=>{
      const score=scoreById.get(row.id),scheduled=schedule.data?.dates?.[row.stage];
      const day=scheduled?' · '+new Date(scheduled+'T12:00:00').toLocaleDateString('fa-IR'):'';
      return row.id+day+' · '+row.a+' — '+row.b+(score?' · '+score.score_a+'–'+score.score_b:'');
    });
    if(resultsOnly&&!lines.length)return {text:'',emptyReason:'results_missing'};
    return {text:lines.join('\n')};
  }
  async function drawReport() {
    if(!supabase)return '';
    const {data,error}=await supabase.from('plato_land_series4_seeding_draws')
      .select('ranking_snapshot,pots_snapshot,groups_snapshot').eq('event_key','series4').maybeSingle();
    if(error)throw error;
    if(kind==='ranking'){
      let ranking:RankingPlayer[];
      if(Array.isArray(data?.ranking_snapshot)&&data.ranking_snapshot.length>0){
        ranking=data.ranking_snapshot as RankingPlayer[];
      }else{
        const [registrationResult,statsResult]=await Promise.all([
          supabase.from('plato_land_series4_registration_requests')
            .select('id,plato_id,registration_status').in('registration_status',['main','waitlist'])
            .order('created_at',{ascending:true}),
          supabase.from('plato_land_series4_player_stats').select('request_id,games_played,games_won'),
        ]);
        if(registrationResult.error||statsResult.error)throw new Error('دریافت رتبه‌بندی جاری سری چهارم ناموفق بود.');
        const statsById=new Map<string,{games_played:number;games_won:number}>(
          (statsResult.data||[]).map((row:any)=>[String(row.request_id),{
            games_played:Number(row.games_played),games_won:Number(row.games_won),
          }]),
        );
        const submitted=(registrationResult.data||[]).map((row:any)=>{
          const stats=statsById.get(String(row.id));
          return {
            id:String(row.id),plato_id:String(row.plato_id||''),registration_status:row.registration_status,
            games_played:stats?stats.games_played:null,games_won:stats?stats.games_won:null,
          } as RankingPlayer;
        });
        const currentIds=await resolveCurrentPlatoIds(supabase,submitted.map(player=>player.plato_id));
        ranking=rankSeries4Players(submitted.map(player=>({
          ...player,plato_id:currentIds.get(player.plato_id.trim().toLocaleLowerCase())||player.plato_id,
        }))).filter(player=>player.registration_status==='main');
      }
      if(!ranking.length)return '';
      const currentIds=await resolveCurrentPlatoIds(supabase,ranking.map(player=>player.plato_id));
      return ranking.map((player,index)=>{
      const displayedId=currentIds.get(player.plato_id.trim().toLocaleLowerCase())||player.plato_id;
      const percent=player.games_played!==null&&player.games_played>0&&player.games_won!==null
        ? (100*player.games_won/player.games_played).toLocaleString('fa-IR',{maximumFractionDigits:2})+'٪'
        : '—';
      return (index+1).toLocaleString('fa-IR')+'. '+displayedId+' · '+percent;
      }).join('\n');
    }
    if(!data)return '';
    if(kind==='pots'){
      if(!Array.isArray(data.pots_snapshot)||!data.pots_snapshot.length)return '';
      const pots=data.pots_snapshot as RankingPlayer[][];
      const currentIds=await resolveCurrentPlatoIds(supabase,pots.flat().map(player=>player.plato_id));
      return pots.map((players,index)=>'سید '+(index+1).toLocaleString('fa-IR')+': '+players.map(player=>
        currentIds.get(player.plato_id.trim().toLocaleLowerCase())||player.plato_id).join('، ')).join('\n');
    }
    if(!Array.isArray(data.groups_snapshot)||!data.groups_snapshot.length)return '';
    const groups=data.groups_snapshot as {name:string;players:RankingPlayer[]}[];
    const currentIds=await resolveCurrentPlatoIds(supabase,groups.flatMap(item=>item.players.map(player=>player.plato_id)));
    return groups.map(item=>'گروه '+item.name+': '+item.players.map(player=>
      currentIds.get(player.plato_id.trim().toLocaleLowerCase())||player.plato_id).join('، ')).join('\n');
  }
  async function generate(){
    if(!supabase||busy||(isGroupReport&&!date))return;
    setBusy(true);setError('');setPreview('');setCopied(false);if(!sections.length){setSent(false);setReceipt('');}
    try{
      if(isRegistrationReport(kind)){
        const report=registrationReports[kind];
        const {data,error}=await supabase.from('plato_land_series4_registration_requests')
          .select('plato_id').eq('registration_status',report.status)
          .order('created_at',{ascending:true}).order('id',{ascending:true});
        if(error)throw error;
        const rows=data??[];
        const currentIds=await resolveCurrentPlatoIds(supabase,rows.map(row=>row.plato_id));
        const lines=rows.map((row,index)=>{
          const currentId=currentIds.get(row.plato_id.trim().toLocaleLowerCase())||row.plato_id;
          return (index+1).toLocaleString('fa-IR')+'. '+currentId;
        });
        setPreview(HEADER+'\n'+report.title+'\nتعداد: '+rows.length.toLocaleString('fa-IR')+' نفر\n\n'+(lines.join('\n')||'موردی وجود ندارد.'));
        return;
      }
      if(!isGroupReport){
        const titles:Record<string,string>={bracket:'براکت جامع حذفی',knockout:'نتایج جامع حذفی',ranking:'رتبه‌بندی بازیکنان',pots:'سیدبندی',groups:'قرعه‌کشی گروهی'};
        let text='';
        if(kind==='bracket'||kind==='knockout'||isStageReport(kind)){
          const stage=isStageReport(kind)?kind.split('_')[1] as KnockoutStage:undefined;
          const resultsOnly=kind==='knockout'||(isStageReport(kind)&&kind.endsWith('_results'));
          const report=await knockoutReport(stage,resultsOnly);
          if(stage)titles[kind]=`${knockoutStageLabels[stage]} · ${resultsOnly?'نتایج':'برنامه و نتایج'}`;
          text=report.text;
          if(!text){
            setError(report.emptyReason==='bracket_missing'
              ?'براکت مرحلهٔ حذفی هنوز در پنل مسابقه ثبت نشده است؛ پس از پایان مرحلهٔ گروهی و ثبت قرعهٔ حذفی، پیش‌نمایش در دسترس خواهد بود.'
              :report.emptyReason==='results_missing'
                ?'براکت ثبت شده، اما هنوز نتیجه‌ای برای مرحلهٔ حذفی ثبت نشده است.'
                :'دریافت اطلاعات مرحلهٔ حذفی در دسترس نیست.');
            return;
          }
        }else{
          text=await drawReport();
          if(!text){
            setError(kind==='pots'
              ?'سیدبندی ذخیره‌شده‌ای برای سری چهارم پیدا نشد؛ برای جلوگیری از نمایش سیدبندی ساختگی، گزارشی ساخته نشد.'
              :kind==='groups'
                ?'قرعه‌کشی گروهی ذخیره‌شده‌ای برای سری چهارم پیدا نشد؛ برای جلوگیری از نمایش قرعهٔ ساختگی، گزارشی ساخته نشد.'
              :'برای این بخش گزارشی وجود ندارد.');
            return;
          }
        }
        setPreview('PLATO LAND | سری چهارم تخته‌نرد\n'+titles[kind]+'\n\n'+text);
        return;
      }
      const {data,error}=await supabase.from('plato_land_series4_group_match_results')
        .select('match_date,group_name,player_a_plato_id,player_b_plato_id,result_status,score_a,score_b')
        .eq('match_date',date).order('group_name').order('match_no');
      if(error)throw error;
      const rows=(data??[]) as Row[];
      const scheduled=rows.filter(row=>group==='ALL'||row.group_name===group);
      if(!scheduled.length){setError('برای این تاریخ و گروه، برنامهٔ بازی ذخیره‌شده‌ای پیدا نشد.');return;}
      const selected=scheduled.filter(row=>kind!=='results'||row.result_status!=='pending');
      if(!selected.length){setError('برنامهٔ این تاریخ وجود دارد، اما هنوز نتیجه‌ای برای بازی‌های انتخاب‌شده ثبت نشده است.');return;}
      const currentIds=await resolveCurrentPlatoIds(supabase,rows.flatMap(row=>[row.player_a_plato_id,row.player_b_plato_id]));
      const lines=selected.map(row=>{
        const playerA=currentIds.get(row.player_a_plato_id.trim().toLocaleLowerCase())||row.player_a_plato_id;
        const playerB=currentIds.get(row.player_b_plato_id.trim().toLocaleLowerCase())||row.player_b_plato_id;
        const players=playerA+' — '+playerB;
        const result=row.result_status==='double_no_show'?' · عدم حضور دوطرفه':
          ' · '+String(row.score_a)+'–'+String(row.score_b);
        return 'گروه '+row.group_name+' · '+players+(kind==='results'?result:'');
      });
      const label=new Date(date+'T12:00:00').toLocaleDateString('fa-IR',{dateStyle:'long'});
      setPreview('PLATO LAND | سری چهارم تخته‌نرد\n'+(kind==='results'?'نتایج گروهی':'برنامه بازی‌های گروهی')+' · '+label+'\n\n'+lines.join('\n'));
    }catch{setError('دریافت داده‌های سری چهارم ناموفق بود.');}
    finally{setBusy(false);}
  }
  const [targets,setTargets]=useState<string[]>([]);
  const [sending,setSending]=useState(false);
  const [sent,setSent]=useState(false);
  const [receipt,setReceipt]=useState('');
  const [history,setHistory]=useState<Array<{request_id:string;destination:string;status:string;created_at:string}>>([]);
  const destinationLabel=(value:string)=>value==='test_group'?'گروه آزمایشی تلگرام':'کانال اصلی تلگرام';
  const statusLabel=(value:string)=>({
    sent:'ارسال شد',failed:'ناموفق',sending:'در حال ارسال',uncertain:'نیازمند بررسی',unconfigured:'تنظیم نشده',
  }[value]??value);
  async function refreshHistory(){
    if(!supabase)return;
    try{
      const {data,error}=await supabase.from('plato_land_series4_telegram_delivery_history')
        .select('request_id,destination,status,created_at').order('created_at',{ascending:false}).limit(20);
      if(error)throw error;
      setHistory(data??[]);
    }catch{setError('دریافت تاریخچه ارسال‌ها ناموفق بود.');}
  }
  async function send(){
    if(!supabase||sending||sent||!announcement||overLimit||!targets.length)return;
    if(!window.confirm('این گزارش سری چهارم به '+targets.map(destinationLabel).join(' و ')+' ارسال شود؟'+(isRegistrationReport(kind)||sections.some(section=>Object.values(registrationReports).some(report=>section.split('\n')[1]===report.title))?'\nاین گزارش شامل Plato ID بازیکنان است.':' ')))return;
    setSending(true);setSent(true);setError('');setReceipt('');
    try{
      const {data,error}=await supabase.functions.invoke('plato-land-series4-telegram',{
        body:{request_id:crypto.randomUUID(),destinations:targets,message:announcement},
      });
      if(error)throw error;
      if(!Array.isArray(data?.results))throw new Error('پاسخ سرویس معتبر نبود.');
      const results=data.results as Array<{destination:string;status:string}>;
      setReceipt(results.map(row=>destinationLabel(row.destination)+' · '+statusLabel(row.status)).join(' | '));
      const unresolved=results.filter(row=>row.status!=='sent');
      if(unresolved.length){
        setError(unresolved.map(row=>destinationLabel(row.destination)+' · '+(
          row.status==='uncertain'?'نتیجه قطعی نیست؛ پیش از هر تلاش دوباره تاریخچه را بررسی کن.':
          row.status==='failed'?'ارسال انجام نشد؛ شناسه درخواست برای جلوگیری از ارسال تکراری ثبت شده است.':
          row.status==='unconfigured'?'مقصد در تنظیمات سرویس فعال نیست.':
          'وضعیت ارسال: '+statusLabel(row.status)
        )).join(' '));
      }
      await refreshHistory();
    }catch(error){
      const detail=error instanceof Error?error.message.slice(0,180):'';
      setError(detail
        ?'پاسخ موفق از سرویس دریافت نشد ('+detail+'). ارسال را تکرار نکن؛ ابتدا تاریخچه را تازه‌سازی و وضعیت مقصد را بررسی کن.'
        :'پاسخ موفق از سرویس دریافت نشد. ارسال را تکرار نکن؛ ابتدا تاریخچه را تازه‌سازی و وضعیت مقصد را بررسی کن.');
      await refreshHistory();
    }
    finally{setSending(false);}
  }
  async function copy(){
    if(!announcement)return;
    try{await navigator.clipboard.writeText(announcement);setCopied(true);}
    catch{setError('کپی انجام نشد. متن داخل پیش‌نمایش قابل انتخاب است.');}
  }
  return <details dir="rtl" open style={{marginTop:14,padding:'clamp(12px, 2vw, 18px)',border:'1px solid #8c6a34',borderRadius:12,color:'#f2ead8',background:'#191a1c'}}>
    <summary style={{cursor:'pointer',color:'#e4c77e'}}>مرکز اطلاع‌رسانی تلگرام سری چهارم</summary>
    <div style={{display:'grid',gap:9,marginTop:10}}>
      <label>نوع گزارش <select value={kind} disabled={busy||sending} onChange={event=>{setKind(event.target.value as typeof kind);setPreview('');}}>
        <option value="registration_main">لیست ثبت‌نام‌کنندگان اصلی</option>
        <option value="registration_waitlist">لیست بازیکنان رزرو</option>
        <option value="registration_withdrawn">لیست انصراف‌دهندگان</option>
        <option value="ranking">رتبه‌بندی بازیکنان</option><option value="pots">سیدبندی</option><option value="groups">قرعه‌کشی گروهی</option>
        <option value="schedule">برنامه گروهی</option><option value="results">نتایج گروهی</option>
        <option value="bracket">براکت حذفی</option><option value="knockout">نتایج حذفی</option>
        {knockoutStages.flatMap(stage=>[
          <option key={stage+'_schedule'} value={'knockout_'+stage+'_schedule'}>برنامهٔ {knockoutStageLabels[stage]}</option>,
          <option key={stage+'_results'} value={'knockout_'+stage+'_results'}>نتایج {knockoutStageLabels[stage]}</option>,
        ])}
      </select></label>
      {isGroupReport&&<label>تاریخ <input type="date" value={date} disabled={busy||sending} onChange={event=>{setDate(event.target.value);setPreview('');}}/></label>}
      {isGroupReport&&<label>گروه <select value={group} disabled={busy||sending} onChange={event=>{setGroup(event.target.value);setPreview('');}}>
        <option value="ALL">همه گروه‌ها</option>
        {Array.from('ABCDEFGHIJKL').map(letter=><option key={letter} value={letter}>گروه {letter}</option>)}
      </select></label>}
      <button type="button" disabled={busy||sending||(isGroupReport&&!date)} onClick={()=>void generate()}>{busy?'در حال دریافت…':'ساخت پیش‌نمایش'}</button>
      {error&&<span role="alert">{error}</span>}
      {preview&&<>
        <textarea aria-label="پیش‌نمایش بخش فعلی" rows={6} readOnly value={preview}/>
        <button type="button" disabled={busy||sending||sections.includes(preview)} onClick={()=>{
          setSections(previous=>previous.includes(preview)?previous:[...previous,preview]);setCopied(false);setSent(false);setReceipt('');
        }}>افزودن به اعلان ترکیبی</button>
      </>}
      {sections.length>0&&<ul aria-label="بخش‌های اعلان ترکیبی">
        {sections.map(section=><li key={section}>{section.split('\n')[1]}
          {' '}<button type="button" disabled={busy||sending} onClick={()=>{
            setSections(previous=>previous.filter(item=>item!==section));setCopied(false);setSent(false);setReceipt('');
          }}>برداشتن از اعلان</button>
        </li>)}
      </ul>}
      {announcement&&<>
        {sections.length>0&&<textarea aria-label="متن نهایی اعلان ترکیبی" rows={10} readOnly value={announcement}/>}
        {overLimit&&<p role="alert">متن از حد مجاز تلگرام طولانی‌تر است. بخشی را بردار یا متن را کپی کن.</p>}

        <button type="button" onClick={()=>void copy()}>{copied?'کپی شد':'کپی متن'}</button>
        <fieldset><legend>مقصد ارسال</legend>
          {['test_group','main_channel'].map(target=><label key={target} style={{display:'block'}}>
            <input type="checkbox" disabled={sending||sent} checked={targets.includes(target)}
              onChange={()=>setTargets(current=>current.includes(target)?current.filter(item=>item!==target):[...current,target])}/>
            {destinationLabel(target)}
          </label>)}
        </fieldset>
        <button type="button" disabled={busy||sending||sent||overLimit||!targets.length} onClick={()=>void send()}>{sending?'در حال ارسال…':'تأیید و ارسال'}</button>
      </>}
      {receipt&&<span role="status">{receipt}</span>}
      <details onToggle={event=>setShowCampaigns(event.currentTarget.open)}>
        <summary>مدیریت پیش‌بینی‌های سری چهارم</summary>
        {showCampaigns&&<PredictionCampaignManager series4 />}
      </details>
      <Series4PredictionReport onDelivery={refreshHistory} />
      <details><summary>تاریخچه ارسال‌ها</summary>
        <button type="button" onClick={()=>void refreshHistory()}>تازه‌سازی تاریخچه</button>
        <ul>{history.map(row=><li key={row.request_id+row.destination}>
          {destinationLabel(row.destination)} · {statusLabel(row.status)} · {new Date(row.created_at).toLocaleString('fa-IR')}
        </li>)}</ul>
      </details>
    </div>
  </details>;
}
