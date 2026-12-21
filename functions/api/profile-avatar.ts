interface Bucket {
 head(key:string):Promise<{size:number;httpMetadata?:{contentType?:string}}|null>;
 get(key:string):Promise<{body:ReadableStream<Uint8Array>}|null>;
 put(key:string,bytes:ArrayBuffer,options:{httpMetadata:{contentType:string;cacheControl:string}}):Promise<unknown>;
}
const allowedOrigins=new Set(["https://platoland.org","https://platoland.xyz", "https://platoland.ir"]);
const max=2*1024*1024;
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
export async function onRequest({request,env}:{request:Request;env:{PLATO_MEDIA_BUCKET?:Bucket}}):Promise<Response>{
 const headers=new Headers({"Cache-Control":"private, no-store","X-Content-Type-Options":"nosniff","Vary":"Origin"});
 const origin=request.headers.get("Origin")||"";
 if(allowedOrigins.has(origin)){headers.set("Access-Control-Allow-Origin",origin);headers.set("Access-Control-Allow-Methods","GET, HEAD, POST, OPTIONS");headers.set("Access-Control-Allow-Headers","Authorization, Content-Type");}
 const reply=(status:number,data:unknown)=>{const h=new Headers(headers);h.set("Content-Type","application/json");return new Response(JSON.stringify(data),{status,headers:h});};
 if(!allowedOrigins.has(origin))return reply(403,{error:"Origin denied"});
 if(request.method==="OPTIONS")return new Response(null,{status:204,headers});
 if(!["GET","HEAD","POST"].includes(request.method))return reply(405,{error:"Method denied"});
 const auth=request.headers.get("Authorization")||"";
 if(!/^Bearer [^ ]+$/.test(auth)||auth.length>8192)return reply(401,{error:"Authentication required"});
 try{
 const u=await fetch("https://dfrppbapaaydbjeflozw.supabase.co/auth/v1/user",{headers:{Authorization:auth,apikey:"sb_publishable_fuY9xR6e5pGB-6SnoV4-Hg_LNr23RzE"}});
 if(!u.ok)return reply(401,{error:"Invalid session"});
 const user=await u.json() as {id?:string;email_confirmed_at?:string};
 if(!user.id||!uuid.test(user.id)||!user.email_confirmed_at)return reply(403,{error:"Verified account required"});
 const bucket=env.PLATO_MEDIA_BUCKET;if(!bucket)return reply(503,{error:"Storage unavailable"});
 if(request.method==="GET"&&new URL(request.url).searchParams.get("award_audit")==="1"){
 // Exact owner-only existing-photo attestation. No object body or identifiers returned.
 if(origin!=="https://platoland.ir")return reply(403,{error:"Origin denied"});
 const authHeaders={Authorization:auth,apikey:"sb_publishable_fuY9xR6e5pGB-6SnoV4-Hg_LNr23RzE"};
 const role=await fetch("https://dfrppbapaaydbjeflozw.supabase.co/rest/v1/rpc/current_user_role",{method:"POST",headers:{...authHeaders,"Content-Type":"application/json"},body:"{}"});
 if(!role.ok||!["owner","مالک کل"].includes(await role.json()))return reply(403,{error:"Owner required"});
 const query=new URL(request.url).searchParams;
 const account=query.get("account_id")||"",key=query.get("key")||"";
 const prefix="plato-land/accounts/"+account+"/avatars/";
 const match=/^([0-9a-f-]{36})\.(jpg|png|webp)$/.exec(key.slice(prefix.length));
 if(!uuid.test(account)||!key.startsWith(prefix)||!match||!uuid.test(match[1]))return reply(400,{error:"Invalid object"});
 const q=new URL("https://dfrppbapaaydbjeflozw.supabase.co/rest/v1/profiles");
 q.searchParams.set("id","eq."+account);q.searchParams.set("select","id,avatar_url");q.searchParams.set("limit","2");
 const p=await fetch(q,{headers:authHeaders});if(!p.ok)return reply(503,{error:"Profile lookup unavailable"});
 const rows=await p.json() as {id:string;avatar_url:string}[];
 if(rows.length!==1||rows[0].id!==account||rows[0].avatar_url!==key)return reply(404,{error:"Profile object changed"});
 const head=await bucket.head(key),type=head?.httpMetadata?.contentType||"";
 const expected=({jpg:"image/jpeg",png:"image/png",webp:"image/webp"} as Record<string,string>)[match[2]];
 if(!head||!Number.isSafeInteger(head.size)||head.size<=0||head.size>max||type!==expected)return reply(404,{error:"Object not verified"});
 return reply(200,{verified:true,size:head.size,contentType:type});
 }
 if(request.method==="GET"&&new URL(request.url).searchParams.get("audit")==="1"){
 const authHeaders={Authorization:auth,apikey:"sb_publishable_fuY9xR6e5pGB-6SnoV4-Hg_LNr23RzE"};
 const role=await fetch("https://dfrppbapaaydbjeflozw.supabase.co/rest/v1/rpc/current_user_role",{method:"POST",headers:{...authHeaders,"Content-Type":"application/json"},body:"{}"});
 if(!role.ok||!["owner","مالک کل"].includes(await role.json()))return reply(403,{error:"Owner required"});
 const page=Number(new URL(request.url).searchParams.get("page")||"0");if(!Number.isSafeInteger(page)||page<0||page>100000)return reply(400,{error:"Invalid page"});
 const q=new URL("https://dfrppbapaaydbjeflozw.supabase.co/rest/v1/profiles");q.searchParams.set("select","id,plato_id,avatar_url");q.searchParams.set("avatar_url","like.plato-land/accounts/*");q.searchParams.set("order","id.asc");q.searchParams.set("limit","25");q.searchParams.set("offset",String(page*25));
 const p=await fetch(q,{headers:authHeaders});if(!p.ok)return reply(503,{error:"Profile lookup unavailable"});
 const rows=await p.json() as {id:string;plato_id:string;avatar_url:string}[];
 const items=await Promise.all(rows.map(async row=>{const prefix="plato-land/accounts/"+row.id+"/avatars/";const key=row.avatar_url;let status="invalid",size=0; if(uuid.test(row.id)&&key.startsWith(prefix)&&/^[0-9a-f-]{36}\.(jpg|png|webp)$/.test(key.slice(prefix.length))){try{const head=await bucket.head(key);status=head&&head.size>0?"verified":"missing";size=head?.size||0;}catch{status="unavailable";}}return {platoId:row.plato_id,status,size};}));
 return reply(200,{items,more:rows.length===25,checkedAt:new Date().toISOString()});
 }
 const prefix="plato-land/accounts/"+user.id+"/avatars/";
 if(request.method==="POST"){
 const type=request.headers.get("Content-Type")||"";
 const ext=({"image/jpeg":"jpg","image/png":"png","image/webp":"webp"} as Record<string,string>)[type];
 if(!ext)return reply(415,{error:"Unsupported image"});
 const reader=request.body?.getReader();if(!reader)return reply(400,{error:"Missing image"});
 const chunks:Uint8Array[]=[];let size=0;
 while(true){const {done,value}=await reader.read();if(done)break;size+=value.byteLength;if(size>max){await reader.cancel();return reply(413,{error:"Image too large"});}chunks.push(value);}
 const bytes=new Uint8Array(size);let offset=0;for(const c of chunks){bytes.set(c,offset);offset+=c.length;}
 const valid=ext==="jpg"?size>3&&bytes[0]===255&&bytes[1]===216&&bytes[2]===255:ext==="png"?size>8&&[137,80,78,71,13,10,26,10].every((v,i)=>bytes[i]===v):size>12&&String.fromCharCode(...bytes.slice(0,4))==="RIFF"&&String.fromCharCode(...bytes.slice(8,12))==="WEBP";
 if(!valid)return reply(415,{error:"Invalid image signature"});
 const key=prefix+crypto.randomUUID()+"."+ext;
 await bucket.put(key,bytes.buffer,{httpMetadata:{contentType:type,cacheControl:"private, no-store"}});
 const head=await bucket.head(key);if(!head||head.size!==size)return reply(502,{error:"Upload verification failed"});
 return reply(200,{ok:true,key,size});
 }
 const key=new URL(request.url).searchParams.get("key")||"";
 if(!key.startsWith(prefix)||!/^([0-9a-f-]{36})\.(jpg|png|webp)$/.test(key.slice(prefix.length))||!uuid.test(key.slice(prefix.length).split(".")[0]))return reply(403,{error:"Object denied"});
 const head=await bucket.head(key);if(!head)return reply(404,{error:"Not found"});
 const type=head.httpMetadata?.contentType||"";if(!["image/jpeg","image/png","image/webp"].includes(type))return reply(415,{error:"Unsupported image"});
 headers.set("Content-Type",type);headers.set("Content-Length",String(head.size));
 if(request.method==="HEAD")return new Response(null,{headers});
 const object=await bucket.get(key);if(!object)return reply(404,{error:"Not found"});
 return new Response(object.body,{headers});
 }catch{return reply(503,{error:"Media service unavailable"});}
}
