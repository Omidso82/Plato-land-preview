import {useCallback,useEffect,useRef,useState,type SetStateAction} from 'react';
import {useOptionalAuthProfile} from './AuthProfileContext';
import {resumeScope,readChoice,writeChoice,clearOtherAccounts,routeIdentity,readPosition,writePosition} from './navigationResumeState.js';
import {capturePosition,restorePosition,cancelPositionRestore,positionRestorePending} from './navigationPosition';

type Choice=string|number|boolean|null;
function storage(){try{return window.sessionStorage}catch{return null}}
function scopeFor(auth:ReturnType<typeof useOptionalAuthProfile>){return resumeScope(auth?.sessionStatus??'signed-out',auth?.userId??null)}
// All values are explicitly validated and scoped to the current account and browser tab.
export function useResumeChoice<T extends Choice>(key:string,fallback:T,valid:(value:unknown)=>boolean){
 const scope=scopeFor(useOptionalAuthProfile());
 const [record,setRecord]=useState(()=>({scope,key,value:readChoice(storage(),scope,key,fallback,valid) as T}));
 const value=record.scope===scope&&record.key===key?record.value:readChoice(storage(),scope,key,fallback,valid) as T;
 const live=useRef({scope,key,value,valid});live.current={scope,key,value,valid};
 const setValue=useCallback((action:SetStateAction<T>)=>{
  const current=live.current;if(current.scope!==scope||current.key!==key)return;
  const next=typeof action==='function'?(action as (previous:T)=>T)(current.value):action;
  if(!current.valid(next)||Object.is(next,current.value))return;
  live.current={...current,value:next};setRecord({scope,key,value:next});writeChoice(storage(),scope,key,next,current.valid);
 },[scope,key]);
 return [value,setValue] as const;
}
export const isBoolean=(x:unknown)=>typeof x==='boolean';
export const isPage=(x:unknown)=>typeof x==='number'&&Number.isInteger(x)&&x>=0&&x<=500;
export function isChoice<T>(choices:readonly T[]){return (x:unknown)=>choices.includes(x as T)}
// Private filters and selected record identifiers are held in memory only, never persisted.
const transient=new Map<string,unknown>();
export function useTransientView<T>(key:string,fallback:T){
 const scope=scopeFor(useOptionalAuthProfile());const full=scope?.startsWith('account-')?scope+':'+key:null;
 const read=()=>full&&transient.has(full)?transient.get(full) as T:fallback;
 const [record,setRecord]=useState(()=>({full,value:read()}));
 const value=record.full===full?record.value:read();
 const live=useRef({full,value});live.current={full,value};
 const setValue=useCallback((action:SetStateAction<T>)=>{
  const current=live.current;if(current.full!==full)return;
  const next=typeof action==='function'?(action as (previous:T)=>T)(current.value):action;
  if(Object.is(next,current.value))return;
  live.current={full,value:next};setRecord({full,value:next});if(full)transient.set(full,next);
 },[full]);
 return [value,setValue] as const;
}
// Runs under the shared AuthProfileProvider for public pages, members and every manager role.
export function NavigationResume(){
 const auth=useOptionalAuthProfile();const scope=scopeFor(auth);
 const previous=useRef<string|null>(null);const initial=useRef(true);
 useEffect(()=>{
  if(!scope)return;
  const same=previous.current===scope;previous.current=scope;clearOtherAccounts(storage(),scope);for(const key of transient.keys())if(!key.startsWith(scope+':'))transient.delete(key);
  if(!same)cancelPositionRestore();
  // Preserve the established anonymous browsing contract: no client-side storage.
  if(scope==='guest')return;
  let saveTimer:number|undefined;
  const save=()=>{if(positionRestorePending())return;const value=capturePosition();if(value)writePosition(storage(),scope,value)};
  const resume=()=>restorePosition(readPosition(storage(),scope,routeIdentity(window.location)));
  const visible=()=>{if(document.hidden){save();cancelPositionRestore()}else resume()};
  const onScroll=()=>{if(saveTimer!==undefined)window.clearTimeout(saveTimer);saveTimer=window.setTimeout(save,250)};
  const nav=performance.getEntriesByType('navigation')[0] as PerformanceNavigationTiming|undefined;
  if(initial.current){initial.current=false;if(nav?.type==='reload'||nav?.type==='back_forward')resume();}
  window.addEventListener('pagehide',save);document.addEventListener('visibilitychange',visible);window.addEventListener('scroll',onScroll,{passive:true,capture:true});
  return()=>{window.removeEventListener('pagehide',save);document.removeEventListener('visibilitychange',visible);window.removeEventListener('scroll',onScroll,true);if(saveTimer!==undefined)window.clearTimeout(saveTimer);cancelPositionRestore()};
 },[scope]);
 return null;
}
