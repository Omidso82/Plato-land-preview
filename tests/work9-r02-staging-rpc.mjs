import { createClient } from '@supabase/supabase-js';
import { readFile } from 'node:fs/promises';

const fixture=JSON.parse(await readFile(process.env.R02_FIXTURE_PATH||'/workspace/scratch/6ee51760857f/r02-fixture-private.json','utf8'));
const url='https://vgezfuztgzxbmvkmaoqn.supabase.co';
const key=process.env.R02_SUPABASE_KEY;
if(!key)throw new Error('R02_SUPABASE_KEY is required');
const report={checks:[],registrationIds:[]};
function client(){return createClient(url,key,{auth:{persistSession:false,autoRefreshToken:false,detectSessionInUrl:false}})}
function check(name,pass,details){report.checks.push({name,pass,...(details===undefined?{}:{details})});if(!pass)throw new Error(`Failed: ${name}`)}
async function login(email,password){const c=client();const {data,error}=await c.auth.signInWithPassword({email,password});if(error)throw error;return c}
async function submit(c,tournamentId,displayName,platoId,rules){return c.rpc('submit_tournament_registration',{p_tournament_id:tournamentId,p_evidence_path:null,p_extracted_data:{displayName,platoId,memberCount:1,screenshotRequired:false},p_display_name:displayName,p_plato_id:platoId,p_rules_text:rules,p_registration_type:'individual',p_team_name:null,p_members:[]})}
try{
 const player=await login(fixture.playerEmail,fixture.playerPassword);
 const wrongIdentity=await submit(player,fixture.manch,'R02 QA Player One','DifferentPlayerID','بازیها به صورت انفرادی، ٢ امتیازی، ستاره خاموش، مهره داخل. بازیهای رده بندی و فینال فقط ٤ امتیازی');
 check('RPC refuses Plato ID that differs from authenticated profile',!!wrongIdentity.error&&!wrongIdentity.data,wrongIdentity.error?.message);
 const wrongRules=await submit(player,fixture.manch,'R02 QA Player One','R02QAPlayerOne','wrong rules');
 check('RPC refuses rules version not matching the tournament',!!wrongRules.error&&!wrongRules.data,wrongRules.error?.message);
 const first=await submit(player,fixture.manch,'R02 QA Player One','R02QAPlayerOne','بازیها به صورت انفرادی، ٢ امتیازی، ستاره خاموش، مهره داخل. بازیهای رده بندی و فینال فقط ٤ امتیازی');
 if(first.error)throw first.error;report.registrationIds.push(first.data);
 check('authenticated player registration stores a pending request',typeof first.data==='string');
 const duplicate=await submit(player,fixture.manch,'R02 QA Player One','R02QAPlayerOne','بازیها به صورت انفرادی، ٢ امتیازی، ستاره خاموش، مهره داخل. بازیهای رده بندی و فینال فقط ٤ امتیازی');
 check('RPC blocks duplicate registration in same tournament',!!duplicate.error&&!duplicate.data,duplicate.error?.message);
 const legacy=await player.rpc('submit_tournament_registration',{p_tournament_id:fixture.manch,p_evidence_path:null,p_extracted_data:{}});
 check('legacy three-argument overload is not executable by authenticated role',!!legacy.error&&!legacy.data,legacy.error?.message);
 const guest=client();const guestSubmit=await guest.rpc('submit_tournament_registration',{p_tournament_id:fixture.manch,p_evidence_path:null,p_extracted_data:{},p_display_name:'Guest',p_plato_id:'GuestQA',p_rules_text:'',p_registration_type:'individual',p_team_name:null,p_members:[]});
 check('guest cannot submit registration',!!guestSubmit.error&&!guestSubmit.data,guestSubmit.error?.message);

 const secondPlayer=await login(fixture.rejectEmail,fixture.rejectPassword);
 const second=await submit(secondPlayer,fixture.reject,'R02 QA Player Two','R02QAPlayerTwo','قوانین آزمون R02');
 if(second.error)throw second.error;report.registrationIds.push(second.data);
 const unauthorizedReview=await secondPlayer.rpc('review_tournament_registration',{p_registration_id:first.data,p_approved:true});
 check('ordinary player cannot review a registration',!!unauthorizedReview.error,unauthorizedReview.error?.message);

 const owner=await login(fixture.ownerEmail,fixture.ownerPassword);
 const [tournaments,rows]=await Promise.all([
  owner.from('tournaments').select('id,title,status,registration_open,registration_starts_at,starts_at,capacity,prize_details').in('id',[fixture.manch,fixture.reject]),
  owner.from('registrations').select('id,tournament_id,player_id,status,display_name,plato_id').in('tournament_id',[fixture.manch,fixture.reject])
 ]);
 if(tournaments.error)throw tournaments.error;if(rows.error)throw rows.error;
 report.tournamentRows=tournaments.data;report.registrationRows=rows.data;
 check('owner can see both competitions and their prize data',tournaments.data.length===2&&tournaments.data.some(t=>t.id===fixture.manch&&t.prize_details?.text?.includes('نفر اول')));
 check('owner sees requests partitioned by tournament',rows.data.length===2&&new Set(rows.data.map(r=>r.tournament_id)).size===2,rows.data.map(r=>({tournament_id:r.tournament_id,status:r.status})));
 const approve=await owner.rpc('review_tournament_registration',{p_registration_id:first.data,p_approved:true});if(approve.error)throw approve.error;
 const reject=await owner.rpc('review_tournament_registration',{p_registration_id:second.data,p_approved:false});if(reject.error)throw reject.error;
 const reviewed=await owner.from('registrations').select('id,tournament_id,status').in('id',[first.data,second.data]);if(reviewed.error)throw reviewed.error;
 report.reviewedRows=reviewed.data;
 check('owner approve and reject actions persist distinct statuses',reviewed.data.some(r=>r.id===first.data&&r.status==='approved')&&reviewed.data.some(r=>r.id===second.data&&r.status==='rejected'),reviewed.data);
 const role=await owner.rpc('current_user_role');if(role.error)throw role.error;
 check('synthetic owner receives owner role from server',role.data==='owner'||role.data==='مالک کل',role.data);
 report.finished=true;
}catch(error){report.fatal=String(error?.stack||error)}
console.log(JSON.stringify(report,null,2));
if(report.fatal||report.checks.some(c=>!c.pass))process.exitCode=1;
