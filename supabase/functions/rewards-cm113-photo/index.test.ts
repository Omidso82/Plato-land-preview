import {handlePhoto,type Deps} from './index.ts';
const id='00000000-0000-4000-8000-000000000315',other='00000000-0000-4000-8000-000000000316',key='plato-land/accounts/'+id+'/avatars/00000000-0000-4000-8000-000000000321.jpg';
const eq=(a:unknown,b:unknown)=>{if(a!==b)throw new Error('assertion mismatch: '+String(a)+' != '+String(b));};
Deno.test('authenticated own photo: actual HEAD only, no client target or proof, no invalid metadata credit',async()=>{
 let credit=0,head=0,verified=true,target=id;
 const fetcher:typeof fetch=async(input,init)=>{
  const u=new URL(String(input));
  if(u.pathname==='/auth/v1/user')return Response.json({id,email_confirmed_at:'confirmed'});
  if(u.pathname.endsWith('/rewards_cm113_photo_targets'))return Response.json([{account_id:target,object_key:key}]);
  if(u.hostname==='plato-land-media-pages.pages.dev'){head++;eq(init?.method,'HEAD');eq(new Headers(init?.headers).get('Origin'),'https://platoland.ir');return new Response(null,{status:verified?200:404,headers:{'Content-Length':'128','Content-Type':'image/jpeg'}});}
  if(u.pathname.endsWith('/rewards_cm113_photo_credit')){credit++;const b=JSON.parse(String(init?.body));eq(b.p_account,id);eq(b.p_actor,id);eq(b.p_size,128);return Response.json('credited');}
  throw new Error('unexpected network');
 };
 const deps:Deps={base:'https://fixture.invalid',anon:'anon-placeholder',service:'service-placeholder',fetcher};
 const call=(b:unknown,origin='https://platoland.ir')=>handlePhoto(new Request('https://fixture.invalid',{method:'POST',headers:{Origin:origin,Authorization:'Bearer fixture'},body:JSON.stringify(b)}),deps);
 eq((await call({},'https://platoland.org')).status,403);
 eq((await call({account_id:other})).status,400);
 verified=false;eq((await (await call({})).json()).skipped,1);eq(credit,0);
 target=other;await call({});eq(head,1);eq(credit,0);
 target=id;verified=true;eq((await (await call({})).json()).credited,1);eq(credit,1);
});
Deno.test('bulk requires trusted target RPC, exact owner media attestation, denied proof never credits',async()=>{
 let media=0,credit=0,allowed=false,proof=true;
 const fetcher:typeof fetch=async(input,init)=>{
  const u=new URL(String(input));
  if(u.pathname==='/auth/v1/user')return Response.json({id:other,email_confirmed_at:'confirmed'});
  if(u.pathname.endsWith('/rewards_cm113_photo_targets'))return allowed?Response.json([{account_id:id,object_key:key}]):new Response(null,{status:403});
  if(u.hostname==='plato-land-media-pages.pages.dev'){media++;eq(init?.method,'GET');eq(u.searchParams.get('award_audit'),'1');eq(u.searchParams.get('account_id'),id);eq(u.searchParams.get('key'),key);return Response.json({verified:proof,size:128,contentType:'image/jpeg'});}
  if(u.pathname.endsWith('/rewards_cm113_photo_credit')){credit++;return Response.json('credited');}
  throw new Error('unexpected network');
 };
 const deps:Deps={base:'https://fixture.invalid',anon:'anon-placeholder',service:'service-placeholder',fetcher};
 const call=()=>handlePhoto(new Request('https://fixture.invalid',{method:'POST',headers:{Origin:'https://platoland.ir',Authorization:'Bearer fixture'},body:JSON.stringify({bulk:true})}),deps);
 eq((await call()).status,403);eq(media,0);allowed=true;proof=false;eq((await (await call()).json()).skipped,1);eq(credit,0);proof=true;eq((await (await call()).json()).credited,1);eq(credit,1);
});

Deno.test('local proof uses exact IR endpoint and falls back only on explicit 404',async()=>{
 let localStatus=200,legacy=0,local=0,credit=0;
 const fetcher:typeof fetch=async(input,init)=>{
  const u=new URL(String(input));
  if(u.pathname==='/auth/v1/user')return Response.json({id,email_confirmed_at:'confirmed'});
  if(u.pathname.endsWith('/rewards_cm113_photo_targets'))return Response.json([{account_id:id,object_key:key}]);
  if(u.hostname==='platoland.ir'){local++;eq(u.pathname,'/api/ir-profile-avatar');eq(init?.method,'HEAD');eq(u.searchParams.get('key'),key);return new Response(null,{status:localStatus,headers:{'Content-Length':'128','Content-Type':'image/jpeg'}});}
  if(u.hostname==='plato-land-media-pages.pages.dev'){legacy++;return new Response(null,{headers:{'Content-Length':'128','Content-Type':'image/jpeg'}});}
  if(u.pathname.endsWith('/rewards_cm113_photo_credit')){credit++;return Response.json('credited');}
  throw new Error('unexpected network');
 };
 const deps:Deps={base:'https://fixture.invalid',anon:'anon-placeholder',service:'service-placeholder',fetcher,localProof:true};
 const call=async()=>await (await handlePhoto(new Request('https://fixture.invalid',{method:'POST',headers:{Origin:'https://platoland.ir',Authorization:'Bearer fixture'},body:'{}'}),deps)).json();
 eq((await call()).credited,1);eq(legacy,0);eq(local,1);
 localStatus=404;eq((await call()).credited,1);eq(legacy,1);
 localStatus=403;eq((await call()).retry,1);eq(legacy,1);eq(credit,2);
});

Deno.test('local bulk proof only requests owner metadata and falls back on missing object, never on denied proof',async()=>{
 let status=200,legacy=0,credit=0;
 const fetcher:typeof fetch=async(input,init)=>{
  const u=new URL(String(input));
  if(u.pathname==='/auth/v1/user')return Response.json({id:other,email_confirmed_at:'confirmed'});
  if(u.pathname.endsWith('/rewards_cm113_photo_targets'))return Response.json([{account_id:id,object_key:key}]);
  if(u.hostname==='platoland.ir'||u.hostname==='plato-land-media-pages.pages.dev'){
   eq(init?.method,'GET');eq(u.searchParams.get('award_audit'),'1');eq(u.searchParams.get('account_id'),id);eq(u.searchParams.get('key'),key);
   if(u.hostname==='platoland.ir'&&status!==200)return new Response(null,{status});
   if(u.hostname!=='platoland.ir')legacy++;
   return Response.json({verified:true,size:128,contentType:'image/jpeg'});
  }
  if(u.pathname.endsWith('/rewards_cm113_photo_credit')){credit++;return Response.json('credited');}
  throw new Error('unexpected network');
 };
 const deps:Deps={base:'https://fixture.invalid',anon:'anon-placeholder',service:'service-placeholder',fetcher,localProof:true};
 const call=async()=>await (await handlePhoto(new Request('https://fixture.invalid',{method:'POST',headers:{Origin:'https://platoland.ir',Authorization:'Bearer fixture'},body:'{"bulk":true}'}),deps)).json();
 eq((await call()).credited,1);eq(legacy,0);status=404;eq((await call()).credited,1);eq(legacy,1);status=403;eq((await call()).retry,1);eq(legacy,1);eq(credit,2);
});
