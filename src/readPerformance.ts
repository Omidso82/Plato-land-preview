// Bounded, cancellable reads only. Never use for writes or automatic retries.
export function startBoundedRead<T>(load:(signal:AbortSignal)=>PromiseLike<T>|T,timeoutMs=15_000){
 const controller=new AbortController();
 let timer:ReturnType<typeof setTimeout>;
 let settled=false;
 let rejectPending:(reason:Error)=>void=()=>{};
 const limit=new Promise<never>((_,reject)=>{
  rejectPending=reject;
  timer=setTimeout(()=>{reject(new Error('زمان دریافت اطلاعات طولانی شد؛ دوباره تلاش کنید.'));controller.abort()},timeoutMs);
 });
 const request=Promise.resolve().then(()=>{if(controller.signal.aborted)throw new Error('درخواست لغو شد.');return load(controller.signal)});
 const promise=Promise.race([request,limit]).finally(()=>{settled=true;clearTimeout(timer)});
 const cancel=()=>{if(settled)return;rejectPending(new Error('درخواست لغو شد.'));controller.abort()};
 return {promise,cancel};
}
export function needsTournamentCatalog(page:string,section='overview'):boolean{
 return ['home','tournaments','register'].includes(page)||(page==='admin'&&['overview','tournaments','requests','schedule','results','players','managers'].includes(section));
}
export function isFreshRead(updatedAt:number,now=Date.now(),ttl=20_000):boolean{
 return updatedAt>0&&now>=updatedAt&&now-updatedAt<ttl;
}

/** The transport wrapper deliberately excludes all writes and unknown RPCs. */
const READ_RPC_NAMES=new Set([
 'rewards_king_state','rewards_king_home_visibility','rewards_king_results_access','rewards_king_results_grants','plato_king_public_summary','rewards_king_opening_state','rewards_king_rewards_state','rewards_king_period','current_user_role','admin_list_site_users','weekly_game_poll_get',
 'plato_temp_public_series3_active','plato_temp_public_archive_status','plato_temp_public_series1_archive','plato_temp_public_series4_active','plato_temp_public_series4_archive',
 'plato_public_prediction_series_status','plato_public_prediction_campaigns','plato_public_prediction_archive',
 'series4_public_prediction_campaigns','series4_public_features_status','series4_public_rules_video_key',
 'rewards_pip_my_state','rewards_pip_owner_state','rewards_challenge_public','rewards_challenge_state','rewards_challenge_results_access',
 'rewards_challenge_results_state','rewards_challenge_owner_result_operators','rewards_challenge_owner_state',
 'rewards_my_status_h38','rewards_my_wallet','rewards_catalog_list','rewards_my_requests','rewards_my_history','rewards_my_history_v2',
 'rewards_manager_capabilities','rewards_manager_jobs','rewards_manager_launch_readiness','rewards_manager_rules',
 'rewards_manager_catalog','rewards_manage_requests','rewards_manager_budgets','rewards_delivery_queue','rewards_manager_reviews',
 'rewards_manager_report_reconciliation','rewards_manager_members_h38','rewards_manager_identity_queue','rewards_manager_tiers','rewards_manager_security_audit',
 'rewards_club_directory_sorted','rewards_club_member_profile','rewards_my_referrals','rewards_owner_referrals','rewards_owner_referrals_progress','rewards_cm115_owner_member_history'
]);
export function isReadRpc(name:string){return READ_RPC_NAMES.has(name)}
export function readWithDeadline<T>(load:(signal:AbortSignal)=>PromiseLike<T>|T,timeoutMs=15_000){return startBoundedRead(load,timeoutMs).promise}
export function isBoundedSupabaseRead(url:string,method:string,baseUrl:string){
 try{
  const path=new URL(url,baseUrl),base=new URL(baseUrl);if(path.origin!==base.origin)return false;
  const verb=method.toUpperCase();
  if(verb==='GET'||verb==='HEAD')return path.pathname.startsWith('/rest/v1/')||path.pathname==='/auth/v1/user';
  if(verb!=='POST'||!path.pathname.startsWith('/rest/v1/rpc/'))return false;
  return isReadRpc(path.pathname.slice('/rest/v1/rpc/'.length));
 }catch{return false}
}
/** Deadline includes response body; return the original response with all metadata intact.
 * The outer caller signal still cancels the request. No automatic network retries. */
export async function boundedReadFetch(fetcher:typeof fetch,input:RequestInfo|URL,init?:RequestInit,timeoutMs=15_000):Promise<Response>{
 const outer=init?.signal||(typeof Request!=='undefined'&&input instanceof Request?input.signal:undefined);
 const read=startBoundedRead(async signal=>{
  const response=await fetcher(input,{...init,signal});
  // JSON/read endpoints are finite. Consume a clone so the caller still owns the original body.
  if(response.body)await response.clone().arrayBuffer();
  return response;
 },timeoutMs);
 const cancel=()=>read.cancel();
 if(outer?.aborted)cancel();else outer?.addEventListener('abort',cancel,{once:true});
 try{return await read.promise}finally{outer?.removeEventListener('abort',cancel)}
}
export function createBoundedSupabaseFetch(baseUrl:string,fetcher:typeof fetch){
 return (input:RequestInfo|URL,init?:RequestInit)=>{
  const request=typeof Request!=='undefined'&&input instanceof Request?input:null;
  const url=request?request.url:String(input),method=init?.method||request?.method||'GET';
  return isBoundedSupabaseRead(url,method,baseUrl)?boundedReadFetch(fetcher,input,init):fetcher(input,init);
 };
}
