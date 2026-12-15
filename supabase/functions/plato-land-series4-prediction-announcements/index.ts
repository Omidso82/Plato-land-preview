import {createClient} from "npm:@supabase/supabase-js@2.57.0";
import {uuid,publicCampaign,buildMessage} from "./message.mjs";
const headers = (origin:string|null):Record<string,string> => ({"Content-Type":"application/json","Cache-Control":"no-store","Vary":"Origin",
  ...(origin === "https://platoland.ir" ? {"Access-Control-Allow-Origin":origin,"Access-Control-Allow-Methods":"POST, OPTIONS",
    "Access-Control-Allow-Headers":"authorization, apikey, content-type, x-client-info, x-supabase-api-version"} : {})});
const digest = async (value:string) => Array.from(new Uint8Array(await crypto.subtle.digest("SHA-256",new TextEncoder().encode(value))), b=>b.toString(16).padStart(2,"0")).join("");
Deno.serve(async req=>{
  const origin=req.headers.get("Origin");
  const reply=(body:unknown,status=200)=>new Response(JSON.stringify(body),{status,headers:headers(origin)});
  if(origin && origin!=="https://platoland.ir") return reply({error:"مبدأ مجاز نیست."},403);
  if(req.method==="OPTIONS") return new Response(null,{status:204,headers:headers(origin)});
  if(req.method!=="POST") return reply({error:"درخواست نامعتبر است."},405);
  const url=Deno.env.get("SUPABASE_URL"), anon=Deno.env.get("SUPABASE_ANON_KEY"), service=Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if(!url||!anon||!service) return reply({error:"سرویس در دسترس نیست."},503);
  const authorization=req.headers.get("Authorization")??"";
  if(!authorization.startsWith("Bearer ")) return reply({error:"ورود لازم است."},401);
  const auth=createClient(url,anon,{global:{headers:{Authorization:authorization}},auth:{persistSession:false}});
  const {data:identity,error:identityError}=await auth.auth.getUser();
  if(identityError||!identity.user) return reply({error:"ورود لازم است."},401);
  const {data:role,error:roleError}=await auth.rpc("current_user_role");
  if(roleError || (role!=="owner" && role!=="مالک کل")) return reply({error:"دسترسی مالک لازم است."},403);
  const body=await req.json().catch(()=>null);
  if(!body || !["list","preview","send","history"].includes(body.action)) return reply({error:"درخواست نامعتبر است."},400);
  const admin=createClient(url,service,{auth:{persistSession:false}});
  const history=admin.from("plato_land_series4_telegram_delivery_history");
  try {
    if(body.action==="history"){
      const {data,error}=await history.select("request_id,destination,status,message_id,created_at")
        .order("created_at",{ascending:false}).limit(50);
      if(error) throw Error("دریافت تاریخچه ناموفق بود.");
      return reply({history:data});
    }
    const ids=body.ids;
    if(body.action!=="list" && (!Array.isArray(ids)||!ids.length||ids.length>30||ids.some((id:unknown)=>typeof id!=="string"||!uuid.test(id))||new Set(ids).size!==ids.length))
      return reply({error:"انتخاب پیش‌بینی معتبر نیست."},400);
    const {data:enabled,error:enabledError}=await admin.rpc("series4_public_features_status");
    if(enabledError||enabled!==true) return reply({error:"صفحه عمومی سری چهارم در دسترس نیست."},409);
    let query=admin.from("plato_land_prediction_campaigns")
      .select("id,event_key,title,description,campaign_type,status,is_open,opens_at,closes_at,prize_rules")
      .eq("event_key","series4").eq("status","published").order("created_at",{ascending:false});
    if(body.action!=="list") query=query.in("id",ids);
    const {data:rows,error}=await query;
    if(error) throw Error("دریافت پیش‌بینی‌ها ناموفق بود.");
    const campaigns=(rows??[]).map(row=>publicCampaign(row)).filter((c):c is NonNullable<typeof c>=>c!==null);
    if(body.action==="list") return reply({campaigns});
    if(campaigns.length!==ids.length) return reply({error:"پیش‌بینی انتخاب‌شده دیگر منتشر نیست."},409);
    const message=buildMessage(campaigns);
    const hash=await digest(JSON.stringify([campaigns.map(c=>c.id),message]));
    if(body.action==="preview") return reply({message,hash});
    if(body.confirmed!==true || body.hash!==hash || !uuid.test(body.request_id??"") ||
      !["test_group","main_channel"].includes(body.destination))
      return reply({error:"پیش‌نمایش را دوباره بررسی و تأیید کنید."},409);
    const destination=body.destination;
    const chat=Deno.env.get(destination==="test_group"?"TELEGRAM_TEST_CHAT_ID":"TELEGRAM_MAIN_CHANNEL_ID");
    const token=Deno.env.get("TELEGRAM_BOT_TOKEN");
    if(!chat||!token) return reply({error:"مقصد تلگرام تنظیم نشده است."},503);
    const {error:claimError}=await history.insert({request_id:body.request_id,destination,status:"sending",sent_by:identity.user.id});
    if(claimError){
      const {data:existing}=await history.select("status,message_id").eq("request_id",body.request_id).eq("destination",destination).eq("sent_by",identity.user.id).maybeSingle();
      return reply({status:existing?.status??"uncertain",message_id:existing?.message_id??null},existing?200:409);
    }
    let status="uncertain", messageId:number|null=null;
    try{
      const response=await fetch("https://api.telegram.org/bot"+token+"/sendMessage",{method:"POST",
        headers:{"Content-Type":"application/json"},body:JSON.stringify({chat_id:chat,text:message,disable_web_page_preview:true}),
        signal:AbortSignal.timeout(12000)});
      const result=await response.json().catch(()=>null);
      if(response.ok && result?.ok && Number.isSafeInteger(result.result?.message_id)){status="sent";messageId=result.result.message_id;}
      else if(result?.ok===false) status="failed";
    }catch{/* Unknown delivery must be reviewed before retrying. */}
    const {error:updateError}=await history.update({status,message_id:messageId})
      .eq("request_id",body.request_id).eq("destination",destination).eq("sent_by",identity.user.id);
    return reply({status:updateError?"uncertain":status,message_id:messageId});
  }catch(e){return reply({error:e instanceof Error?e.message:"خطای سرویس."},400);}
});
