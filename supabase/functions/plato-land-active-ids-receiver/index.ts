import {parseScannerClubMessage} from "../_shared/scanner-club-forward.ts";
import {createClient} from "npm:@supabase/supabase-js@2.57.0";
async function webhookSecret(){const raw=Deno.env.get("ACTIVE_IDS_WEBHOOK_SECRET"),token=Deno.env.get("TELEGRAM_BOT_TOKEN");if(!raw||!token)return null;const enc=new TextEncoder();const k=await crypto.subtle.importKey("raw",enc.encode(token),{name:"HMAC",hash:"SHA-256"},false,["sign"]);const bytes=await crypto.subtle.sign("HMAC",k,enc.encode("plato-active-ids-webhook-v1:"+raw));return Array.from(new Uint8Array(bytes),b=>b.toString(16).padStart(2,"0")).join("");}
Deno.serve(async req=>{
const secret=await webhookSecret();
const source=Deno.env.get("ACTIVE_IDS_SOURCE_BOT_ID");
const url=Deno.env.get("SUPABASE_URL"),key=Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
if(!secret||!source||!url||!key)return new Response("Not configured",{status:503});
if(req.method!=="POST"||req.headers.get("X-Telegram-Bot-Api-Secret-Token")!==secret)return new Response("Forbidden",{status:403});
try{
const u=await req.json(),m=u.message,o=m?.forward_origin;
if(m?.chat?.type!=="private"||m.from?.id!==34229041||o?.type!=="user"||o.sender_user?.is_bot!==true)return new Response("Ignored");
if(!Number.isSafeInteger(u.update_id)||typeof m.text!=="string")return new Response("Ignored");
const receipt=parseScannerClubMessage(m.text);
if(receipt){
  if(!Number.isSafeInteger(o.sender_user.id)||o.sender_user.id<=0)return new Response("Ignored");
  const db=createClient(url,key,{auth:{persistSession:false}});
  const {data,error}=await db.rpc("rewards_import_scanner_forward",{
    p_report_version_id:receipt.report_version_id,p_archive_date:receipt.archive_date,
    p_declared_count:receipt.declared_count,p_source_bot_id:o.sender_user.id,
    p_sender_telegram_id:m.from.id,p_telegram_update_id:u.update_id
  });
  if(error)return new Response("Storage unavailable",{status:503});
  if(data==="accepted"||data==="duplicate")return new Response("OK");
  return new Response(data==="conflict"?"Conflicting report":"Invalid scanner receipt");
}
if(String(o.sender_user.id)!==source)return new Response("Ignored");
const lines=m.text.replace(/\r\n/g,"\n").trim().split("\n");
const header=lines.shift()?.match(/^بایگانی\s+(\d{4}-\d{2}-\d{2})\s*\((\d+)\s*نفر\)\s*[:：]$/u);
if(!header)return new Response("Invalid report");
const ids=lines.map((s:string)=>s.trim()).filter(Boolean);
const count=Number(header[2]);
const parts=header[1].split("-").map(Number);
if(parts[1]<1||parts[1]>12||parts[2]<1||parts[2]>(parts[1]<=6?31:30)||count!==ids.length||count<1||new Set(ids.map((s:string)=>s.toLowerCase())).size!==count||ids.some((s:string)=>s.length>128||/\s|[\u0000-\u001f]/u.test(s)))return new Response("Invalid report");
const db=createClient(url,key,{auth:{persistSession:false}});
const {error}=await db.from("plato_land_active_ids_reports").insert({archive_date:header[1],declared_count:count,plato_ids:ids,source_bot_id:source,sender_telegram_id:m.from.id,telegram_update_id:u.update_id});
if(error&&error.code!=="23505")return new Response("Storage unavailable",{status:503});
return new Response("OK");
}catch{return new Response("Processing failed",{status:503});}
});