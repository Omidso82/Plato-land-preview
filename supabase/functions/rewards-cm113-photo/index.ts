// IR-only authenticated caller; local proof is staged separately and legacy proof is fallback only on 404.
const IR='https://platoland.ir',MEDIA='https://plato-land-media-pages.pages.dev/api/profile-avatar',LOCAL=IR+'/api/ir-profile-avatar';
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
type Target={account_id:string;object_key:string};
type Meta={size:number;type:string};
export type Deps={base:string;anon:string;service:string;fetcher:typeof fetch;localProof?:boolean};
const meta=(target:Target,size:unknown,type:unknown):Meta|null=>{
 const prefix='plato-land/accounts/'+target.account_id+'/avatars/';
 if(!uuid.test(target.account_id)||!target.object_key.startsWith(prefix))return null;
 const parts=target.object_key.slice(prefix.length).split('.');
 const expected=({jpg:'image/jpeg',png:'image/png',webp:'image/webp'} as Record<string,string>)[parts[1]];
 return parts.length===2&&uuid.test(parts[0])&&expected&&type===expected&&typeof size==='number'&&Number.isSafeInteger(size)&&size>0&&size<=2097152?{size,type:expected}:null;
};
export async function handlePhoto(req:Request,d:Deps):Promise<Response>{
 const headers={'Access-Control-Allow-Origin':IR,'Access-Control-Allow-Headers':'authorization, apikey, content-type, x-client-info','Access-Control-Allow-Methods':'POST, OPTIONS','Cache-Control':'no-store','Vary':'Origin','Content-Type':'application/json'};
 const reply=(status:number,body:unknown)=>new Response(JSON.stringify(body),{status,headers});
 if(req.headers.get('Origin')!==IR)return new Response('Origin denied',{status:403});
 if(req.method==='OPTIONS')return new Response(null,{status:204,headers});
 if(req.method!=='POST')return reply(405,{error:'Method denied'});
 const auth=req.headers.get('Authorization')||'';
 if(!/^Bearer [^ ]+$/.test(auth)||auth.length>8192)return reply(401,{error:'Authentication required'});
 if(!d.base||!d.anon||!d.service)return reply(503,{error:'Unavailable'});
 const rpc=async(name:string,args:unknown)=>{
  const response=await d.fetcher(d.base+'/rest/v1/rpc/'+name,{method:'POST',headers:{apikey:d.service,Authorization:'Bearer '+d.service,'Content-Type':'application/json'},body:JSON.stringify(args),redirect:'error',signal:AbortSignal.timeout(6000)});
  if(!response.ok)throw new Error('RPC denied or unavailable');
  return response.json();
 };
 try{
  const bodyText=await req.text();if(bodyText.length>512)return reply(400,{error:'Invalid request'});
  const body=JSON.parse(bodyText||'{}');
  if(!body||typeof body!=='object'||Array.isArray(body)||Object.keys(body).some(k=>!['bulk','after'].includes(k))||('bulk' in body&&typeof body.bulk!=='boolean')||('after' in body&&body.after!==null&&!(typeof body.after==='string'&&uuid.test(body.after)))||(!body.bulk&&body.after))return reply(400,{error:'Invalid request'});
  const bulk=body.bulk===true,after=body.after||null;
  const authRes=await d.fetcher(d.base+'/auth/v1/user',{headers:{apikey:d.anon,Authorization:auth},redirect:'error',signal:AbortSignal.timeout(6000)});
  if(!authRes.ok)return reply(401,{error:'Invalid session'});
  const user=await authRes.json();if(typeof user.id!=='string'||!uuid.test(user.id)||!user.email_confirmed_at)return reply(403,{error:'Active confirmed account required'});
  const targets=await rpc('rewards_cm113_photo_targets',{p_actor:user.id,p_bulk:bulk,p_after:after});
  if(!Array.isArray(targets)||targets.length>25||(!bulk&&targets.length>1))return reply(502,{error:'Invalid targets'});
  const counts={credited:0,duplicate:0,skipped:0,retry:0};
  for(const candidate of targets){
   const t=candidate as Target;
   try{
    if(!t||typeof t.account_id!=='string'||typeof t.object_key!=='string'||!uuid.test(t.account_id)||(!bulk&&t.account_id!==user.id)){counts.skipped++;continue;}
    const requestProof=(base:string)=>{
     const url=new URL(base);url.searchParams.set('key',t.object_key);
     if(bulk){url.searchParams.set('award_audit','1');url.searchParams.set('account_id',t.account_id);}
     return d.fetcher(url,{method:bulk?'GET':'HEAD',headers:{Authorization:auth,Origin:IR},redirect:'error',signal:AbortSignal.timeout(6000)});
    };
    let proof=await requestProof(d.localProof===true?LOCAL:MEDIA);
    if(d.localProof===true&&proof.status===404)proof=await requestProof(MEDIA);
    if(!proof.ok){if(proof.status===404||proof.status===400)counts.skipped++;else counts.retry++;continue;}
    const parsed=bulk?await proof.json():null;
    const verified=bulk?(parsed?.verified===true?meta(t,parsed.size,parsed.contentType):null):meta(t,Number(proof.headers.get('Content-Length')),proof.headers.get('Content-Type'));
    if(!verified){counts.skipped++;continue;}
    const result=await rpc('rewards_cm113_photo_credit',{p_actor:user.id,p_account:t.account_id,p_key:t.object_key,p_size:verified.size,p_type:verified.type});
    if(result==='credited')counts.credited++;else if(result==='duplicate')counts.duplicate++;else counts.skipped++;
   }catch{counts.retry++;}
  }
  return reply(200,{...counts,next:bulk&&targets.length===25?targets[targets.length-1].account_id:null});
 }catch{return reply(403,{error:'Request not authorized or verification unavailable'});}
}
if(import.meta.main)Deno.serve(req=>handlePhoto(req,{base:Deno.env.get('SUPABASE_URL')||'',anon:Deno.env.get('SUPABASE_ANON_KEY')||'',service:Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')||'',fetcher:fetch,localProof:Deno.env.get('IR_AVATAR_LOCAL_PROOF')==='true'}));
