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
