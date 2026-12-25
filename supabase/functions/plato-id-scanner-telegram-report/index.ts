import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { formatTehranPersianHeader } from "../_shared/plato-id-scanner-telegram-format.ts";
import { buildDailyScannerGroups, formatDailyGroupedTelegramMessages } from "../_shared/plato-id-scanner-daily-report.ts";
import { buildScannerExcelWorkbook } from "../_shared/plato-id-scanner-xlsx.ts";
import { scannerClubArchive, scannerClubMessage } from "../_shared/scanner-club-forward.ts";

const TZ = "Asia/Tehran";
const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const reply = (body: unknown, status = 200) => new Response(JSON.stringify(body), {
  status, headers: { ...cors, "Content-Type": "application/json", "Cache-Control": "no-store" },
});
const validDate = (v: unknown): v is string =>
  typeof v === "string" && /^\d{4}-\d{2}-\d{2}$/.test(v) &&
  (() => { const d = new Date(v + "T12:00:00Z"); return Number.isFinite(d.getTime()) && d.toISOString().slice(0,10) === v; })();
function tehranOffset(date: Date): string {
  const p = new Intl.DateTimeFormat("en-US", { timeZone: TZ, timeZoneName: "longOffset" }).formatToParts(date);
  return p.find(x => x.type === "timeZoneName")?.value?.replace("GMT", "") || "+03:30";
}
function tehranMidnightUtc(date: string): string {
  const probe = new Date(date + "T12:00:00Z");
  return new Date(date + "T00:00:00" + tehranOffset(probe)).toISOString();
}
function nextDate(value: string, days: number): string {
  const d = new Date(value + "T12:00:00Z"); d.setUTCDate(d.getUTCDate() + days);
  return d.toISOString().slice(0,10);
}
function escapeHtml(v: string) { return v.replaceAll("&","&amp;").replaceAll("<","&lt;").replaceAll(">","&gt;"); }
function chunkLines(header: string, ids: string[], limit = 3500): string[] {
  const chunks: string[] = []; let current = header;
  for (let i=0;i<ids.length;i++) {
    const line = (current === header ? "" : "\n") + (i+1) + ". " + escapeHtml(ids[i]);
    if (current.length + line.length > limit && current !== header) { chunks.push(current); current = header + (i+1) + ". " + escapeHtml(ids[i]); }
    else if (current.length + line.length > limit) throw new Error("A Plato ID exceeds Telegram message limit.");
    else current += line;
  }
  if (current.length || !chunks.length) chunks.push(current);
  return chunks;
}
async function allRows(client: any, table: string, columns: string, filters: (q:any)=>any) {
  const rows:any[]=[]; const size=500;
  for(let offset=0;;offset+=size) {
    let q=client.from(table).select(columns); q=filters(q).range(offset,offset+size-1);
    const {data,error}=await q; if(error) throw error;
    rows.push(...(data||[])); if(!data || data.length<size) return rows;
  }
}
Deno.serve(async (request: Request) => {
  if (request.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (request.method !== "POST") return reply({ error: "POST required." }, 405);
  const url=Deno.env.get("SUPABASE_URL"), anon=Deno.env.get("SUPABASE_ANON_KEY"), service=Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if(!url||!anon||!service) return reply({error:"Scanner service configuration is incomplete."},500);
  const authorization=request.headers.get("Authorization");
  if(!authorization) return reply({error:"Unauthorized."},401);
  const token=authorization.replace(/^Bearer\s+/i,"").trim();
  const authClient=createClient(url,anon,{global:{headers:{Authorization:"Bearer "+token}},auth:{persistSession:false,autoRefreshToken:false}});
  const {data:auth,error:authError}=await authClient.auth.getUser();
  if(authError||!auth.user?.email_confirmed_at) return reply({error:"Confirmed sign-in required."},401);
  const admin=createClient(url,service,{auth:{persistSession:false,autoRefreshToken:false}});
  const {data:role,error:roleError}=await admin.from("user_roles").select("role").eq("user_id",auth.user.id).maybeSingle();
  if(roleError) return reply({error:"Could not verify role."},500);
  const isOwner=role?.role==="owner";
  if(!isOwner) {
    const {data:access,error}=await admin.from("plato_id_scanner_access").select("status").eq("user_id",auth.user.id).maybeSingle();
    if(error) return reply({error:"Could not verify Scanner access."},500);
    if(access?.status!=="approved") return reply({error:"Approved Scanner access required."},403);
  }
  const body=await request.json().catch(()=>null);
  if(!body||!["preview","send","history"].includes(body.action)) return reply({error:"Invalid report request."},400);
  if(body.action!=="history"&&!["today","yesterday","last7","custom"].includes(body.period)) return reply({error:"Invalid report period."},400);
  if(body.include_excel!==undefined&&typeof body.include_excel!=="boolean") return reply({error:"include_excel must be a boolean."},400);
  const includeExcel=body.include_excel===true;
  if(body.action==="history"){
    let deliveriesQuery=admin.from("plato_id_scanner_telegram_deliveries")
      .select("id,delivery_status,report_version_id,message_count,message_ids,created_at,sent_at,last_error,created_by")
      .order("created_at",{ascending:false}).limit(20);
    if(!isOwner) deliveriesQuery=deliveriesQuery.eq("created_by",auth.user.id);
    const {data:deliveries,error}=await deliveriesQuery;
    if(error) return reply({error:"Delivery history is not available. The Scanner delivery migration may not be applied."},503);
    const versionIds=(deliveries||[]).map((x:any)=>x.report_version_id);
    const {data:versions,error:versionsError}=versionIds.length
      ? await admin.from("plato_id_scanner_report_versions").select("id,period_key,version,created_at,payload").in("id",versionIds)
      : {data:[],error:null};
    if(versionsError) return reply({error:"Report version history could not be loaded."},500);
    const byId=new Map((versions||[]).map((x:any)=>[x.id,x]));
    return reply({history:(deliveries||[]).map((x:any)=>({
      id:x.id,status:x.delivery_status,message_count:x.message_count,message_ids:x.message_ids,
      created_at:x.created_at,sent_at:x.sent_at,last_error:x.last_error,
      report:(()=>{const version:any=byId.get(x.report_version_id);return version?{id:version.id,period_key:version.period_key,version:version.version,created_at:version.created_at,excel_attached:x.delivery_status==="sent"&&version.payload?.excel_requested===true,excel_filename:version.payload?.excel_filename??null}:null;})(),
    }))});
  }
  const now=new Date();
  const todayParts=new Intl.DateTimeFormat("en-US",{timeZone:TZ,year:"numeric",month:"2-digit",day:"2-digit"}).formatToParts(now);
  const part=(k:string)=>todayParts.find(x=>x.type===k)?.value||"";
  const today=part("year")+"-"+part("month")+"-"+part("day");
  let start:string|undefined,end:string|undefined,from:string,to:string,periodKey:string;
  if(body.period==="last7"){
    from=new Date(now.getTime()-7*24*60*60*1000).toISOString();
    to=now.toISOString();
    periodKey=from+".."+to;
  } else {
    if(body.period==="today"){start=today;end=nextDate(today,1);}
    else if(body.period==="yesterday"){start=nextDate(today,-1);end=today;}
    else {
      if(!validDate(body.start_date)||!validDate(body.end_date)||body.start_date>body.end_date) return reply({error:"Custom date range is invalid."},400);
      start=body.start_date;end=nextDate(body.end_date,1);
      const days=(Date.parse(end+"T00:00:00Z")-Date.parse(start+"T00:00:00Z"))/86400000;
      if(days>366) return reply({error:"Custom report range cannot exceed 366 days."},400);
    }
    from=tehranMidnightUtc(start!);to=tehranMidnightUtc(end!);
    periodKey=start!+".."+nextDate(end!,-1);
  }
  try {
    const localDay=(instant:string)=>{
      const p=new Intl.DateTimeFormat("en-US",{timeZone:TZ,year:"numeric",month:"2-digit",day:"2-digit"}).formatToParts(new Date(instant));
      return ["year","month","day"].map(type=>p.find(x=>x.type===type)?.value||"").join("-");
    };
    const firstDay=localDay(from),lastDay=localDay(new Date(Date.parse(to)-1).toISOString());
    const scans=await allRows(admin,"plato_id_scanner_uploads","id,created_at,activity_date,status,operator_id",(q:any)=>{
      let filtered=q.is("image_deleted_at",null).or(`and(activity_date.is.null,created_at.gte.${from},created_at.lt.${to}),and(activity_date.gte.${firstDay},activity_date.lte.${lastDay})`).order("created_at",{ascending:true}).order("id",{ascending:true});
      if(!isOwner) filtered=filtered.eq("operator_id",auth.user.id);
      return filtered;
    });
    const scanIds=scans.map(x=>x.id);
    const revisions=scanIds.length?await allRows(admin,"plato_id_scanner_review_revisions","scan_id,revision,status,canonical_ids",(q:any)=>q.in("scan_id",scanIds).eq("status","approved").order("revision",{ascending:true})): [];
    const days=buildDailyScannerGroups(scans.map(x=>({...x,created_at:x.activity_date?x.activity_date+"T12:00:00+03:30":x.created_at})),revisions);
    const ids=[...new Set(days.flatMap((day)=>day.ids))];
    const idCount=days.reduce((sum,day)=>sum+day.ids.length,0);
    const reviewedImages=days.reduce((sum,day)=>sum+day.reviewed_images,0);
    const duplicates=days.flatMap((day)=>day.duplicates.map((item)=>({
      ...item,date_key:day.date_key,date_label:day.weekday+" | "+day.jalali_date,
    })));
    const clubArchive=scannerClubArchive(days,isOwner,periodKey,today);
    const fingerprintSource=JSON.stringify({
      clubArchive,
      periodKey,
      reviewed:revisions.map((revision:any)=>({scan_id:revision.scan_id,revision:revision.revision,status:revision.status})),
      days:days.map((day)=>({date_key:day.date_key,scan_count:day.scan_count,reviewed_images:day.reviewed_images,ids:day.ids,duplicates:day.duplicates})),
    });
    const fingerprintBytes=await crypto.subtle.digest("SHA-256",new TextEncoder().encode(fingerprintSource));
    const fingerprint=[...new Uint8Array(fingerprintBytes)].map(x=>x.toString(16).padStart(2,"0")).join("");
    const headerDate = formatTehranPersianHeader(now);
    const header="<b>♛ آیدی‌های فعال PLATO LAND</b>\\n"+escapeHtml(headerDate.weekday)+"\\n"+escapeHtml(headerDate.date)+"\\n\\n";
    const messages=formatDailyGroupedTelegramMessages(days,header);
    const previewMessages=clubArchive?[...messages,scannerClubMessage(clubArchive,"پس از ارسال")]:messages;
    if(body.action==="preview") return reply({
      preview:true,period_key:periodKey,reviewed_images:reviewedImages,id_count:idCount,
      unique_id_count:ids.length,duplicate_count:duplicates.length,duplicates,ids,days,messages:previewMessages,club_archive_available:!!clubArchive,
      fingerprint,excel_available:true,
    });
    if(body.action==="send"&&body.preview_fingerprint!==fingerprint) return reply({error:"The report changed after preview. Generate a fresh preview before sending.",stale_preview:true,period_key:periodKey,fingerprint},409);
    if(typeof body.request_id!=="string"||!/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(body.request_id)) return reply({error:"A unique request_id is required."},400);
    const botToken=Deno.env.get("TELEGRAM_BOT_TOKEN"),chatId=Deno.env.get("TELEGRAM_TEST_CHAT_ID");
    if(!botToken||!chatId) return reply({error:"The existing Telegram test-group configuration is unavailable."},503);
    const {data:existing}=await admin.from("plato_id_scanner_telegram_deliveries").select("id,delivery_status,message_ids,report_version_id").eq("request_id",body.request_id).maybeSingle();
    if(existing) return reply({sent:existing.delivery_status==="sent",duplicate_request:true,delivery_status:existing.delivery_status,report_version_id:existing.report_version_id,message_ids:existing.message_ids},200);
    const {data:versions,error:versionReadError}=await admin.from("plato_id_scanner_report_versions").select("version").eq("report_kind","telegram_ids").eq("period_key",periodKey).eq("created_by",auth.user.id).order("version",{ascending:false}).limit(1);
    if(versionReadError) throw versionReadError;
    const previous=versions?.[0]?.version??null;
    const {data:report,error:reportError}=await admin.from("plato_id_scanner_report_versions").insert({
      report_kind:"telegram_ids",period_key:periodKey,version:(previous??0)+1,previous_version:previous,
      payload:{period_key:periodKey,from,to,reviewed_images:reviewedImages,id_count:idCount,unique_id_count:ids.length,ids,days,duplicate_count:duplicates.length,duplicates,messages,club_archive:clubArchive,excel_requested:includeExcel,excel_filename:includeExcel?"PLATO-ID-Report.xlsx":null},
      created_by:auth.user.id,note:"Manual send to PLATO LAND test Telegram group",
    }).select("id,version").single();
    if(reportError) throw reportError;
    const {data:delivery,error:deliveryError}=await admin.from("plato_id_scanner_telegram_deliveries").insert({
      request_id:body.request_id,report_version_id:report.id,destination_key:"test_group",
      delivery_status:"sending",message_count:previewMessages.length+(includeExcel?1:0),attempts:1,created_by:auth.user.id,
    }).select("id").single();
    if(deliveryError) throw deliveryError;
    const messageIds:number[]=[];
    try {
      for(const message of messages){
        const response=await fetch("https://api.telegram.org/bot"+botToken+"/sendMessage",{method:"POST",headers:{"Content-Type":"application/json"},body:JSON.stringify({chat_id:chatId,text:message,parse_mode:"HTML",disable_web_page_preview:true})});
        const result=await response.json().catch(()=>null);
        if(!response.ok||!result?.ok) throw new Error(String(result?.description??("Telegram HTTP "+response.status)).slice(0,500));
        if(Number.isInteger(result.result?.message_id)) messageIds.push(result.result.message_id);
      }
      if(includeExcel){
        const workbook=buildScannerExcelWorkbook(days, from, to);
        const excelBuffer=new ArrayBuffer(workbook.byteLength);
        new Uint8Array(excelBuffer).set(workbook);
        const excelFilename="PLATO-ID-Report.xlsx";
        const form=new FormData();
        form.set("chat_id",chatId);
        form.set("document",new File([excelBuffer],excelFilename,{
          type:"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
        }));
        const response=await fetch("https://api.telegram.org/bot"+botToken+"/sendDocument",{
          method:"POST",body:form,
        });
        const result=await response.json().catch(()=>null);
        if(!response.ok||!result?.ok) throw new Error(String(result?.description??("Telegram document HTTP "+response.status)).slice(0,500));
        if(Number.isInteger(result.result?.message_id)) messageIds.push(result.result.message_id);
      }
      let clubProof:Record<string,number>={};
      if(clubArchive){
        const response=await fetch("https://api.telegram.org/bot"+botToken+"/sendMessage",{method:"POST",headers:{"Content-Type":"application/json"},body:JSON.stringify({chat_id:chatId,text:scannerClubMessage(clubArchive,report.id),disable_web_page_preview:true})});
        const result=await response.json().catch(()=>null);
        const sender=result?.result?.from;
        const messageId=result?.result?.message_id;
        if(!response.ok||!result?.ok||sender?.is_bot!==true||!Number.isSafeInteger(sender.id)||sender.id<=0||!Number.isSafeInteger(messageId)||messageId<=0)throw new Error("Club receipt delivery could not be verified.");
        messageIds.push(messageId);
        clubProof={club_source_bot_id:sender.id,club_message_id:messageId};
      }
      const {error:updateError}=await admin.from("plato_id_scanner_telegram_deliveries").update({delivery_status:"sent",message_ids:messageIds,sent_at:new Date().toISOString(),last_error:null,...clubProof}).eq("id",delivery.id);
      if(updateError) throw updateError;
      return reply({sent:true,period_key:periodKey,report_version:report.version,report_version_id:report.id,reviewed_images:reviewedImages,id_count:idCount,unique_id_count:ids.length,message_count:previewMessages.length+(includeExcel?1:0),club_archive_sent:!!clubArchive,message_ids:messageIds,excel_attached:includeExcel,excel_filename:includeExcel?"PLATO-ID-Report.xlsx":null},200);
    } catch(error) {
      await admin.from("plato_id_scanner_telegram_deliveries").update({delivery_status:"failed",message_ids:messageIds,last_error:String(error).slice(0,1000)}).eq("id",delivery.id);
      return reply({sent:false,partial:messageIds.length>0,report_version:report.version,report_version_id:report.id,message_ids:messageIds,excel_attached:false,excel_requested:includeExcel,error:"Telegram delivery failed; a versioned attempt was recorded."},502);
    }
  } catch(error) {
    console.error("Scanner Telegram report failed:",error);
    return reply({error:"Report could not be prepared or sent. No success is claimed."},500);
  }
});
