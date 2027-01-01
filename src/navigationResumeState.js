// Navigation metadata only. Never store tokens, records, form values or free-text searches.
export const RESUME_PREFIX='plato.navigation.v1:';
export function resumeScope(status,userId){
 if(status==='signed-in'&&typeof userId==='string'&&/^[a-zA-Z0-9_-]{1,100}$/.test(userId))return 'account-'+userId;
 if(status==='signed-out')return 'guest';
 return null;
}
export function readChoice(storage,scope,key,fallback,valid){
 if(!scope||scope==='guest')return fallback;
 try{const raw=storage?.getItem(RESUME_PREFIX+scope+':view:'+key);if(raw===null||raw===undefined)return fallback;const value=JSON.parse(raw);return valid(value)?value:fallback;}catch{return fallback;}
}
export function writeChoice(storage,scope,key,value,valid){
 if(!scope||scope==='guest'||!valid(value))return;
 try{storage?.setItem(RESUME_PREFIX+scope+':view:'+key,JSON.stringify(value));}catch{/* storage can be disabled or full */}
}
export function clearOtherAccounts(storage,scope){
 if(!scope)return;
 try{for(let i=storage.length-1;i>=0;i--){const key=storage.key(i);if(key?.startsWith(RESUME_PREFIX+'guest:')||(key?.startsWith(RESUME_PREFIX+'account-')&&!key.startsWith(RESUME_PREFIX+scope+':')))storage.removeItem(key);}}catch{}
}
export function routeIdentity(location){
 const path=location.pathname.replace(/\/+$/,'')||'/';
 if(!/^\/(?:[a-z0-9-]+(?:\.html)?)?$/.test(path))return null;
 const query=new URLSearchParams(location.search);
 const allowed=new Set(['page','section','tournament','id','view','from']);
 for(const [key,value] of query){if(!allowed.has(key)||!/^[a-zA-Z0-9_-]{1,100}$/.test(value)||query.getAll(key).length!==1)return null;}
 if(['login','signup','reset','recovery'].includes(query.get('page'))||/(?:reset|recovery|callback)/i.test(path))return null;
 const hash=location.hash||'';
 if(hash&&!/^#temporary-(?:active|archive|upcoming|competition-entry)$/.test(hash))return null;
 query.sort();
 return path+(query.toString()?'?'+query.toString():'')+hash;
}
export function readPosition(storage,scope,route){
 if(!scope||scope==='guest'||!route)return null;
 try{const value=JSON.parse(storage?.getItem(RESUME_PREFIX+scope+':position')??'null');return value?.route===route&&Number.isFinite(value.y)&&value.y>=0&&value.y<=1000000&&Number.isFinite(value.dialogY)&&value.dialogY>=0&&value.dialogY<=1000000&&Number.isFinite(value.at)&&Date.now()-value.at<24*3600000&&value.at<=Date.now()+1000?value:null;}catch{return null;}
}
export function writePosition(storage,scope,position){
 if(!scope||scope==='guest'||!position?.route)return;
 try{storage?.setItem(RESUME_PREFIX+scope+':position',JSON.stringify(position));}catch{}
}
