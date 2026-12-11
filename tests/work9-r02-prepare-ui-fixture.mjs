import { randomBytes, randomUUID } from 'node:crypto';
import { writeFile } from 'node:fs/promises';
import { createClient } from '@supabase/supabase-js';

const url=process.env.SUPABASE_URL;
const serviceKey=process.env.SUPABASE_SERVICE_ROLE_KEY;
const fixturePath=process.env.R02_FIXTURE_PATH;
if(!url||!serviceKey||!fixturePath)throw new Error('Local Supabase fixture environment is incomplete.');
const admin=createClient(url,serviceKey,{auth:{persistSession:false,autoRefreshToken:false}});
const tag=randomBytes(5).toString('hex');
const password=`R02-${randomUUID()}-LocalOnly!`;
const rules='قوانین آزمون محلی R02: ثبت‌نام انفرادی؛ این داده‌ها ساختگی و محلی هستند.';
const fixture={
  playerEmail:`r02-player-${tag}@example.test`,playerPassword:password,
  rejectEmail:`r02-reject-${tag}@example.test`,rejectPassword:password,
  ownerEmail:`r02-owner-${tag}@example.test`,ownerPassword:password,
  manch:randomUUID(),reject:randomUUID(),predictionCampaign:randomUUID(),
};
async function user(email,name,platoId,role){
  const {data,error}=await admin.auth.admin.createUser({email,password,email_confirm:true,user_metadata:{display_name:name,plato_id:platoId}});
  if(error)throw error;
  const profile=await admin.from('profiles').insert({id:data.user.id,display_name:name,plato_id:platoId});
  if(profile.error)throw profile.error;
  if(role){const result=await admin.from('user_roles').insert({user_id:data.user.id,role});if(result.error)throw result.error;}
  return data.user.id;
}
const playerId=await user(fixture.playerEmail,'R02 QA Player One','R02QAPlayerOne');
const rejectId=await user(fixture.rejectEmail,'R02 QA Player Two','R02QAPlayerTwo');
const ownerId=await user(fixture.ownerEmail,'R02 QA Owner','R02QAOwner','owner');
const tournaments=[
  {id:fixture.manch,title:'R02 TEST ONLY — سری اول حذفی منچ انفرادی',created_by:ownerId},
  {id:fixture.reject,title:'R02 TEST ONLY — QA دوم برای بررسی جداسازی مسابقات',created_by:ownerId},
].map(t=>({...t,game_type:'منچ',series_name:'R02 TEST ONLY',description:'آزمون محلی رابط ثبت‌نام',rules, status:'published',registration_open:true,capacity:8,registration_starts_at:null,registration_ends_at:null,starts_at:new Date(Date.now()+86400000).toISOString(),prize_details:{text:'جایزه آزمایشی محلی'},platform_settings:{participation:'individual',require_profile_screenshot:false,registration_permission:true,game:'منچ'}}));
const inserted=await admin.from('tournaments').insert(tournaments);
if(inserted.error)throw inserted.error;
const prediction=await admin.from('plato_land_prediction_campaigns').insert({
  id:fixture.predictionCampaign,event_key:'series4',title:'R02 TEST ONLY — پیش‌بینی محلی سری چهارم',
  description:'این کمپین کاملاً محلی و آزمایشی است.',campaign_type:'champion',status:'published',is_open:true,
  opens_at:null,closes_at:null,questions:[{id:'winner',label:'قهرمان مسابقه',type:'select',options:['Player A','Player B'],displayOptions:['Player A','Player B']}],
  prize_rules:{description:'جایزه آزمایشی محلی'},public_config:{},
});
if(prediction.error)throw prediction.error;
await writeFile(fixturePath,JSON.stringify({...fixture,playerId,rejectId,ownerId,rules}),{mode:0o600});
