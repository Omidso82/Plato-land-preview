// CM133: IR-only, fail-closed, staged media routing. Legacy host is retained only for unmigrated reads.
// Keep this reader enabled on IR in future releases, including the rollback baseline.
export const IR_AVATAR_UPLOAD_READY=false;
const IR='https://platoland.ir';
const LOCAL=IR+'/api/ir-profile-avatar';
const LEGACY='https://plato-land-media-pages.pages.dev/api/profile-avatar';
const uuid='[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}';
const keyRE=new RegExp('^plato-land/accounts/('+uuid+')/avatars/('+uuid+')\\.(jpg|png|webp)$');
const contentTypes={jpg:'image/jpeg',png:'image/png',webp:'image/webp'};
export function avatarUploadUrl(origin,localRead,localUpload){
 return origin===IR?(localRead===true&&localUpload===true?LOCAL:null):LEGACY;
}
export async function readAvatarMedia(origin,localRead,key,userId,token,fetcher=fetch){
 const match=typeof key==='string'?keyRE.exec(key):null;
 if(!match||match[1]!==userId||typeof token!=='string'||!token)return null;
 const opts={headers:{Authorization:'Bearer '+token},cache:'no-store',redirect:'error'};
 const read=(base)=>fetcher(base+'?key='+encodeURIComponent(key),opts);
 try{
  let res=await read(origin===IR&&localRead===true?LOCAL:LEGACY);
  if(origin===IR&&localRead===true&&res.status===404)res=await read(LEGACY);
  if(!res.ok||res.headers.get('Content-Type')!==contentTypes[match[3]])return null;
  const length=res.headers.get('Content-Length');
  if(length!==null&&(!/^[0-9]+$/.test(length)||Number(length)<=0||Number(length)>2097152))return null;
  const blob=await res.blob();
  return blob.size>0&&blob.size<=2097152?blob:null;
 }catch{return null;}
}
