// Public read scheduler; no cache, auth or mutation changes.
export function createArchiveAwarePoll({read,onData,onError,isVisible,schedule,clear,intervalMs=15000,errorMs=60000}){
 let disposed=false,archived=false,timer=null,pending=null;
 const cancelTimer=()=>{if(timer!==null){clear(timer);timer=null}};
 const arm=(delay)=>{cancelTimer();if(!disposed&&!archived&&isVisible())timer=schedule(()=>{timer=null;void run()},delay)};
 function run(){
  if(disposed||!isVisible())return Promise.resolve();
  if(pending)return pending;
  cancelTimer();
  let failed=false;
  pending=Promise.resolve().then(read).then(value=>{
   if(disposed)return;
   archived=value?.archived===true;
   onData(value);
  }).catch(error=>{failed=true;if(!disposed)onError(error)}).finally(()=>{
   pending=null;arm(failed?errorMs:intervalMs);
  });
  return pending;
 }
 return {
  start:run,
  async refresh(){if(pending)await pending;if(!disposed)return run()},
  visibilityChanged(){if(!isVisible()){cancelTimer();return}return run()},
  dispose(){disposed=true;cancelTimer()}
 };
}

// Bind a public, non-archiving read to visibility and focus. A focus event
// immediately following visibilitychange must not start a duplicate request.
export function bindVisibleReadPoll({read,onData,onError,intervalMs,doc,win,now=Date.now}){
 let lastStarted=-Infinity;
 const poll=createArchiveAwarePoll({
  read:()=>{lastStarted=now();return read()},
  onData,onError,intervalMs,errorMs:intervalMs,
  isVisible:()=>doc.visibilityState!=='hidden',
  schedule:(fn,delay)=>win.setTimeout(fn,delay),
  clear:id=>win.clearTimeout(id)
 });
 const visibility=()=>{void poll.visibilityChanged()};
 const focus=()=>{if(now()-lastStarted>=2000)void poll.visibilityChanged()};
 doc.addEventListener('visibilitychange',visibility);
 win.addEventListener('focus',focus);
 void poll.start();
 return ()=>{
  doc.removeEventListener('visibilitychange',visibility);
  win.removeEventListener('focus',focus);
  poll.dispose();
 };
}
