import test from 'node:test';
import assert from 'node:assert/strict';
import {onRequest} from '../functions/api/profile-avatar.ts';
const account='00000000-0000-4000-8000-000000000001',photo='00000000-0000-4000-8000-000000000002',key='plato-land/accounts/'+account+'/avatars/'+photo+'.jpg';
test('exact owner evidence, scope, invalid account/key and missing object; legacy audit unchanged',async()=>{
 const original=globalThis.fetch;let role='owner',currentKey=key,head={size:128,httpMetadata:{contentType:'image/jpeg'}},headCalls=0;
 globalThis.fetch=async (input)=>{const u=new URL(String(input));if(u.pathname==='/auth/v1/user')return Response.json({id:account,email_confirmed_at:'2026-01-01'});if(u.pathname.endsWith('/current_user_role'))return Response.json(role);if(u.pathname==='/rest/v1/profiles')return Response.json([{id:account,avatar_url:currentKey,plato_id:'fixture'}]);throw new Error('unexpected network')};
 const bucket={head:async()=>{headCalls++;return head},get:async()=>null,put:async()=>{}};
 const run=(origin='https://platoland.ir',id=account,k=key)=>onRequest({request:new Request('https://fixture.invalid/api/profile-avatar?award_audit=1&account_id='+id+'&key='+encodeURIComponent(k),{headers:{Origin:origin,Authorization:'Bearer fixture'}}),env:{PLATO_MEDIA_BUCKET:bucket}});
 try{
  assert.equal((await run('https://platoland.org')).status,403);role='manager';assert.equal((await run()).status,403);assert.equal(headCalls,0);role='owner';
  assert.equal((await run('https://platoland.ir','invalid')).status,400);
  currentKey='changed';assert.equal((await run()).status,404);assert.equal(headCalls,0);currentKey=key;
  head=null;assert.equal((await run()).status,404);head={size:128,httpMetadata:{contentType:'text/html'}};assert.equal((await run()).status,404);
  head={size:128,httpMetadata:{contentType:'image/jpeg'}};
  const ok=await run();assert.equal(ok.status,200);assert.deepEqual(await ok.json(),{verified:true,size:128,contentType:'image/jpeg'});
  const legacy=await onRequest({request:new Request('https://fixture.invalid/api/profile-avatar?audit=1',{headers:{Origin:'https://platoland.org',Authorization:'Bearer fixture'}}),env:{PLATO_MEDIA_BUCKET:bucket}});
  assert.equal(legacy.status,200);assert.deepEqual((await legacy.json()).items,[{platoId:'fixture',status:'verified',size:128}]);
 }finally{globalThis.fetch=original;}
});
