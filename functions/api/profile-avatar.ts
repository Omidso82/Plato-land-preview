interface Bucket {
 head(key:string):Promise<{size:number;httpMetadata?:{contentType?:string}}|null>;
 get(key:string):Promise<{body:ReadableStream<Uint8Array>}|null>;
 put(key:string,bytes:ArrayBuffer,options:{httpMetadata:{contentType:string;cacheControl:string}}):Promise<unknown>;
}
const origin="https://platoland.org";
const max=2*1024*1024;
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
export async function onRequest({request,env}:{request:Request;env:{PLATO_MEDIA_BUCKET?:Bucket}}):Promise<Response>{
 const headers=new Headers({"Cache-Control":"private, no-store","X-Content-Type-Options":"nosniff","Vary":"Origin"});
 if(request.headers.get("Origin")===origin){headers.set("Access-Control-Allow-Origin",origin);headers.set("Access-Control-Allow-Methods","GET, HEAD, POST, OPTIONS");headers.set("Access-Control-Allow-Headers","Authorization, Content-Type");}
 const reply=(status:number,data:unknown)=>new Response(JSON.stringify(data),{status,headers:new Headers([...headers.entries(),["Content-Type","application/json"]])});
 if(request.headers.get("Origin")!==origin && !(request.method==="GET"||request.method==="HEAD") )return reply(403,{error:"Origin denied"});
 if(request.method==="OPTIONS")return new Response(null,{status:204,headers});
 if(!["GET","HEAD","POST"].includes(request.method))return reply(405,{error:"Method denied"});
 const publicKey=new URL(request.url).searchParams.get("publicKey");
 if(publicKey!==null){
 if(!["GET","HEAD"].includes(request.method)||!/^plato-land\/public-profile-avatars\/[0-9a-f-]{36}\/[0-9a-f-]{36}\.(jpg|png|webp)$/.test(publicKey))return reply(403,{error:"Object denied"});
 const lookup=new URL("https://dfrppbapaaydbjeflozw.supabase.co/rest/v1/recent_tournament_champions");
 lookup.searchParams.set("select","public_avatar_path");
 lookup.searchParams.set("public_avatar_path","eq."+publicKey);
 lookup.searchParams.set("limit","1");
 let allowed=false;
 try{const check=await fetch(lookup,{headers:{apikey:"sb_publishable_fuY9xR6e5pGB-6SnoV4-Hg_LNr23RzE"},cache:"no-store"});if(!check.ok)return reply(503,{error:"Publication verification unavailable"});const rows=await check.json() as {public_avatar_path:string}[];allowed=Array.isArray(rows)&&rows.some(row=>row.public_avatar_path===publicKey);}catch{return reply(503,{error:"Publication verification unavailable"});}
 if(!allowed)return reply(404,{error:"Not found"});
 const bucket=env.PLATO_MEDIA_BUCKET;if(!bucket)return reply(503,{error:"Storage unavailable"});
 const head=await bucket.head(publicKey);if(!head)return reply(404,{error:"Not found"});
 const type=head.httpMetadata?.contentType||"";if(!["image/jpeg","image/png","image/webp"].includes(type))return reply(415,{error:"Unsupported image"});
 headers.set("Content-Type",type);headers.set("Content-Length",String(head.size));
 if(request.method==="HEAD")return new Response(null,{headers});
 const object=await bucket.get(publicKey);return object?new Response(object.body,{headers}):reply(404,{error:"Not found"});
 }
 const auth=request.headers.get("Authorization")||"";
 if(!/^Bearer [^ ]+$/.test(auth)||auth.length>8192)return reply(401,{error:"Authentication required"});
 try{
 const u=await fetch("https://dfrppbapaaydbjeflozw.supabase.co/auth/v1/user",{headers:{Authorization:auth,apikey:"sb_publishable_fuY9xR6e5pGB-6SnoV4-Hg_LNr23RzE"}});
 if(!u.ok)return reply(401,{error:"Invalid session"});
 const user=await u.json() as {id?:string;email_confirmed_at?:string};
 if(!user.id||!uuid.test(user.id)||!user.email_confirmed_at)return reply(403,{error:"Verified account required"});
 const bucket=env.PLATO_MEDIA_BUCKET;if(!bucket)return reply(503,{error:"Storage unavailable"});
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
 const publicKey="plato-land/public-profile-avatars/"+user.id+"/"+crypto.randomUUID()+"."+ext;
 await bucket.put(publicKey,bytes.buffer,{httpMetadata:{contentType:type,cacheControl:"private, no-store"}});
 const publicHead=await bucket.head(publicKey);if(!publicHead||publicHead.size!==size)return reply(502,{error:"Public image verification failed"});
 return reply(200,{ok:true,key,publicKey,size});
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
