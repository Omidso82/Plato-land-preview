import test from 'node:test';
import assert from 'node:assert/strict';
import {avatarUploadUrl,readAvatarMedia} from '../src/profileAvatarMedia.js';
const ir='https://platoland.ir',other='https://platoland.org';
const uid='00000000-0000-4000-8000-000000000001',key='plato-land/accounts/'+uid+'/avatars/00000000-0000-4000-8000-000000000002.jpg';
const local=ir+'/api/ir-profile-avatar',legacy='https://plato-land-media-pages.pages.dev/api/profile-avatar';
const image=()=>new Response(new Uint8Array([1,2,3]),{headers:{'Content-Type':'image/jpeg','Content-Length':'3'}});
test('upload switches only on the exact IR origin with both flags enabled',()=>{
 assert.equal(avatarUploadUrl(ir,true,true),local);assert.equal(avatarUploadUrl(ir,true,false),legacy);assert.equal(avatarUploadUrl(ir,false,true),legacy);assert.equal(avatarUploadUrl(other,true,true),legacy);
});
test('local read success does not contact R2',async()=>{
 const calls=[];const b=await readAvatarMedia(ir,true,key,uid,'fixture',async(url,opts)=>{calls.push(url);assert.equal(opts.redirect,'error');assert.equal(opts.headers.Authorization,'Bearer fixture');return image()});
 assert.equal(b.size,3);assert.deepEqual(calls,[local+'?key='+encodeURIComponent(key)]);
});
test('explicit 404 allows one legacy fallback',async()=>{
 const calls=[];const b=await readAvatarMedia(ir,true,key,uid,'fixture',async url=>{calls.push(url);return calls.length===1?new Response(null,{status:404}):image()});
 assert.equal(b.size,3);assert.deepEqual(calls,[local,legacy].map(x=>x+'?key='+encodeURIComponent(key)));
});
test('auth errors, server failures, bad type and network errors never fall back',async()=>{
 for(const failure of [401,403,503,200,'network']){
  let n=0;assert.equal(await readAvatarMedia(ir,true,key,uid,'fixture',async()=>{n++;if(failure==='network')throw Error('offline');return new Response(null,{status:failure});}),null);assert.equal(n,1);
 }
});
test('non-IR and disabled-read flag use existing path; other-user key never requests media',async()=>{
 for(const [origin,flag] of [[ir,false],[other,true]]){let called='';await readAvatarMedia(origin,flag,key,uid,'fixture',async url=>{called=url;return image()});assert.ok(called.startsWith(legacy+'?'));}
 let n=0;assert.equal(await readAvatarMedia(ir,true,key,'unrelated','fixture',async()=>{n++;return image()}),null);assert.equal(n,0);
});
