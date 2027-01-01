import {routeIdentity} from './navigationResumeState.js';
type Position={route:string;y:number;dialogY:number;at:number};
function currentRoute(){return routeIdentity(window.location)}
function modal(){return document.querySelector<HTMLElement>('dialog[open] [data-resume-scroll]')}
export function capturePosition():Position|null{
 const route=currentRoute();if(!route)return null;
 const top=document.body?.style.position==='fixed'?Math.max(0,-parseFloat(document.body.style.top||'0')):window.scrollY;
 return {route,y:Number.isFinite(top)?top:0,dialogY:modal()?.scrollTop??0,at:Date.now()};
}
let cancelPending:(()=>void)|null=null;let pendingPosition:Position|null=null;
// Wait for async content to recover its height, but never override deliberate navigation or user input.
export function restorePosition(position:Position|null){
 cancelPending?.();if(!position||position.route!==currentRoute())return;
 let timeout:number|undefined;let stopped=false;const start=Date.now();
 const events=['pointerdown','touchstart','wheel','keydown','popstate','hashchange'] as const;
 function cancel(){if(stopped)return;stopped=true;if(timeout!==undefined)window.clearTimeout(timeout);for(const name of events)window.removeEventListener(name,cancel,true);if(cancelPending===cancel){cancelPending=null;pendingPosition=null;}}
 cancelPending=cancel;pendingPosition=position;for(const name of events)window.addEventListener(name,cancel,{capture:true,passive:true,once:true});
 function attempt(){
  if(stopped||document.hidden||position!.route!==currentRoute()){cancel();return;}
  const elapsed=Date.now()-start;const dialog=modal();
  const fixed=document.body?.style.position==='fixed';
  const max=Math.max(0,document.documentElement.scrollHeight-window.innerHeight);
  const canWindow=fixed||max+3>=position!.y;
  const canDialog=position!.dialogY===0||!!dialog&&dialog.scrollHeight-dialog.clientHeight+3>=position!.dialogY;
  if((canWindow&&canDialog&&elapsed>=250)||elapsed>=12000){
   if(!fixed){try{window.scrollTo({top:Math.min(position!.y,max),behavior:'instant' as ScrollBehavior})}catch{window.scrollTo(0,Math.min(position!.y,max))}}
   if(dialog)dialog.scrollTop=position!.dialogY;
   cancel();return;
  }
  timeout=window.setTimeout(attempt,100);
 }
 timeout=window.setTimeout(attempt,100);
}

// Mutations/rechecks can temporarily collapse a long page. Honor any newer interaction.
export function beginPositionRefresh(){
 const position=pendingPosition?.route===currentRoute()?pendingPosition:capturePosition();
 let cancelled=false;
 const events=['pointerdown','touchstart','wheel','keydown','popstate','hashchange'] as const;
 const cancel=()=>{cancelled=true;for(const name of events)window.removeEventListener(name,cancel,true)};
 for(const name of events)window.addEventListener(name,cancel,{capture:true,passive:true,once:true});
 const timeout=window.setTimeout(cancel,20000);
 return (restore=true)=>{window.clearTimeout(timeout);const ok=!cancelled;cancel();if(ok&&restore)restorePosition(position)};
}
export function cancelPositionRestore(){cancelPending?.()}
export function positionRestorePending(){return !!cancelPending}

export function pendingPageY(){return pendingPosition?.route===currentRoute()?pendingPosition.y:null}
