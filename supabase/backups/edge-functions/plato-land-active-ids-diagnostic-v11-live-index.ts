import {createClient} from "npm:@supabase/supabase-js@2.57.0";
const allowedOrigins=new Set(["https://platoland.org","https://platoland.xyz"]);
const baseCors={"Access-Control-Allow-Methods":"POST, OPTIONS","Access-Control-Allow-Headers":"authorization, apikey, content-type, x-client-info","Cache-Control":"no-store","Vary":"Origin"};
async function webhookSecret(){const raw=Deno.env.get("ACTIVE_IDS_WEBHOOK_SECRET"),token=Deno.env.get("TELEGRAM_BOT_TOKEN");if(!raw||!token)return null;const enc=new TextEncoder();const k=await crypto.subtle.importKey("raw",enc.encode(token),{name:"HMAC",hash:"SHA-256"},false,["sign"]);const bytes=await crypto.subtle.sign("HMAC",k,enc.encode("plato-active-ids-webhook-v1:"+raw));return Array.from(new Uint8Array(bytes),b=>b.toString(16).padStart(2,"0")).join("");}
Deno.serve(async req=>{
const origin=req.headers.get("Origin");
const cors={...baseCors,"Access-Control-Allow-Origin":origin&&allowedOrigins.has(origin)?origin:"https://platoland.org"};
const reply=(body:unknown,status=200)=>Response.json(body,{status,headers:cors});
if(origin&&!allowedOrigins.has(origin))return reply({error:"Forbidden"},403);
if(req.method==="OPTIONS")return new Response(null,{status:204,headers:cors});
if(req.method!=="POST")return reply({error:"POST required"},405);
const authorization=req.headers.get("Authorization")??"";
if(!authorization.startsWith("Bearer "))return reply({error:"Unauthorized"},401);
const url=Deno.env.get("SUPABASE_URL"),anon=Deno.env.get("SUPABASE_ANON_KEY"),bot=Deno.env.get("TELEGRAM_BOT_TOKEN");
if(!url||!anon||!bot)return reply({error:"Not configured"},503);
try{
const auth=createClient(url,anon,{global:{headers:{Authorization:authorization}},auth:{persistSession:false}});
const {data:user,error}=await auth.auth.getUser();
if(error||!user.user)return reply({error:"Unauthorized"},401);
const {data:role,error:roleError}=await auth.rpc("current_user_role");
if(roleError||(role!=="owner"&&role!=="مالک کل"))return reply({error:"Forbidden"},403);
const call=async(method:string)=>{const r=await fetch("https://api.telegram.org/bot"+bot+"/"+method,{method:"POST",signal:AbortSignal.timeout(10000)});const j=await r.json();if(!r.ok||!j.ok)throw Error("Telegram request failed");return j.result;};
const body=await req.json().catch(()=>({}));
if(body.action==="list_reports"){
const key=Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");if(!key)return reply({error:"Not configured"},503);
const db=createClient(url,key,{auth:{persistSession:false}});
const offset=body.offset??0;if(!Number.isSafeInteger(offset)||offset<0)return reply({error:"Invalid offset"},400);
const {data,error,count}=await db.from("plato_land_active_ids_reports").select("id,archive_date,declared_count,plato_ids,received_at",{count:"exact"}).order("archive_date",{ascending:false}).order("received_at",{ascending:false}).order("id",{ascending:false}).range(offset,offset+99);
if(error)return reply({error:"Read failed"},502);
return reply({reports:data,total:count,next_offset:offset+data.length<(count??0)?offset+data.length:null});
}
const [me,w]=await Promise.all([call("getMe"),call("getWebhookInfo")]);
if(body.action==="activate_webhook"){
const target=url+"/functions/v1/plato-land-active-ids-receiver";
const secret=await webhookSecret();
if(me.username?.toLowerCase()!=="platolandresultsbot"||Deno.env.get("ACTIVE_IDS_SOURCE_BOT_ID")!=="9027551911"||!secret)return reply({error:"Configuration mismatch"},409);
if(w.url&&w.url!==target)return reply({error:"Existing different webhook"},409);
if(!w.url){
const res=await fetch("https://api.telegram.org/bot"+bot+"/setWebhook",{method:"POST",headers:{"Content-Type":"application/json"},body:JSON.stringify({url:target,secret_token:secret,drop_pending_updates:false,max_connections:1}),signal:AbortSignal.timeout(10000)});
const j=await res.json();if(!res.ok||j.ok!==true||j.result!==true)return reply({error:"Activation failed"},502);
}
const status=await call("getWebhookInfo");
return reply({webhook_active:status.url===target,pending_updates:status.pending_update_count,last_error_date:status.last_error_date??null});
}
let queueSummary:any=null;let testResult:any=null;let sourceIds:string[]=[];let inspection="webhook_active";
if(!w.url){try{const p=await fetch("https://api.telegram.org/bot"+bot+"/getUpdates",{method:"POST",headers:{"Content-Type":"application/json"},body:JSON.stringify({limit:100,timeout:0}),signal:AbortSignal.timeout(10000)});const j=await p.json();if(p.ok&&j.ok){sourceIds=[...new Set<string>(j.result.filter((u:any)=>u.message?.chat?.type==="private"&&u.message?.from?.id===34229041&&u.message?.forward_origin?.type==="user"&&u.message?.forward_origin?.sender_user?.is_bot===true&&u.message?.forward_origin?.sender_user?.username?.toLowerCase()==="platolandnew_bot").map((u:any)=>String(u.message.forward_origin.sender_user.id)))];inspection="ok";
queueSummary={total:j.result.length,authorized_reports:j.result.filter((u:any)=>u.message?.chat?.type==="private"&&u.message?.from?.id===34229041&&u.message?.forward_origin?.type==="user"&&String(u.message?.forward_origin?.sender_user?.id)==="9027551911"&&u.message?.forward_origin?.sender_user?.is_bot===true&&typeof u.message?.text==="string"&&/^بایگانی\s+\d{4}-\d{2}-\d{2}\s*\(\d+\s*نفر\)/u.test(u.message.text.trim())).length};
if(body.action==="test_import"){
const source=Deno.env.get("ACTIVE_IDS_SOURCE_BOT_ID");
const secret=await webhookSecret();
if(source!=="9027551911"||!secret)return reply({error:"Configuration mismatch"},409);
const candidates=j.result.filter((u:any)=>u.message?.chat?.type==="private"&&u.message?.from?.id===34229041&&u.message?.forward_origin?.type==="user"&&String(u.message?.forward_origin?.sender_user?.id)===source&&u.message?.forward_origin?.sender_user?.is_bot===true&&typeof u.message?.text==="string"&&/^بایگانی\s+1405-09-07\s*\(159\s*نفر\)/u.test(u.message.text.trim()));
testResult={status:"not_found"};
if(candidates.length){
const u=candidates[candidates.length-1];
const res=await fetch(url+"/functions/v1/plato-land-active-ids-receiver",{method:"POST",headers:{"Content-Type":"application/json","X-Telegram-Bot-Api-Secret-Token":secret},body:JSON.stringify(u),signal:AbortSignal.timeout(10000)});
const result=await res.text();
testResult={status:res.ok&&result==="OK"?"accepted":result==="Invalid report"?"invalid_report":"failed"};
}
}}else inspection="unavailable";}catch{inspection="unavailable";}}
return reply({connected:true,queue_summary:queueSummary,test_result:testResult,source_bot_ids:sourceIds,inspection,webhook_secret_configured:!!(await webhookSecret()),bot_username:me.username,webhook_active:!!w.url,pending_updates:w.pending_update_count,last_error_date:w.last_error_date??null,allowed_updates:w.allowed_updates??null});
}catch{return reply({error:"Diagnostic failed"},502);}
});