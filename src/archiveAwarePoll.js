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
