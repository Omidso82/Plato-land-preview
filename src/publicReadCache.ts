import {useEffect, useState, useSyncExternalStore} from 'react';
import {readWithDeadline} from './readPerformance';

type Snapshot<T> = {value:T; updatedAt:number};
const snapshots=new Map<string,Snapshot<unknown>>();
const inFlight=new Map<string,{promise:Promise<unknown>;version:number}>();
const versions=new Map<string,number>();
const listeners=new Set<()=>void>();
let activePublicReads=0;
let timedOut=false;

function publish(){for(const listener of listeners)listener()}
function subscribe(listener:()=>void){listeners.add(listener);return()=>listeners.delete(listener)}
function begin(){if(activePublicReads===0)timedOut=false;activePublicReads++;publish()}
function end(){activePublicReads=Math.max(0,activePublicReads-1);publish()}

export function trackDataRead<T>(load:(signal:AbortSignal)=>PromiseLike<T>|T,timeoutMs=15_000):Promise<T>{
 begin();
 return readWithDeadline(load,timeoutMs).catch(error=>{if(error instanceof Error&&error.message.includes('زمان دریافت اطلاعات طولانی شد')){timedOut=true;publish()}throw error}).finally(end);
}

export function peekPublicRead<T>(key:string):Snapshot<T>|undefined{
 if(!key.startsWith('public:'))throw new Error('Public cache keys must use the public: namespace.');
 return snapshots.get(key) as Snapshot<T>|undefined;
}

export function requestPublicRead<T>(key:string,ttlMs:number,load:(signal:AbortSignal)=>Promise<T>,force=false,timeoutMs=15_000):Promise<T>{
 if(!key.startsWith('public:'))return Promise.reject(new Error('Only explicitly public reads may use this cache.'));
 const cached=snapshots.get(key) as Snapshot<T>|undefined;
 if(!force&&cached&&Date.now()-cached.updatedAt<ttlMs)return Promise.resolve(cached.value);
 const version=versions.get(key)||0;
 const existing=inFlight.get(key) as {promise:Promise<T>;version:number}|undefined;
 if(existing?.version===version)return existing.promise;
 const request=trackDataRead(load,timeoutMs).then(value=>{
  if((versions.get(key)||0)===version&&inFlight.get(key)?.promise===request){
   snapshots.delete(key);
   snapshots.set(key,{value,updatedAt:Date.now()});
   while(snapshots.size>80)snapshots.delete(snapshots.keys().next().value as string);
  }
  return value;
 }).finally(()=>{if(inFlight.get(key)?.promise===request)inFlight.delete(key)});
 inFlight.set(key,{promise:request,version});
 return request;
}

export function invalidatePublicRead(key:string){
 if(!key.startsWith('public:'))throw new Error('Public cache keys must use the public: namespace.');
 versions.set(key,(versions.get(key)||0)+1);
 const cached=snapshots.get(key);
 if(cached)snapshots.set(key,{...cached,updatedAt:0});
}

export function usePublicReadTimedOut():boolean{return useSyncExternalStore(subscribe,()=>timedOut&&activePublicReads===0,()=>false)}

export function usePublicReadBusy():boolean{
 return useSyncExternalStore(subscribe,()=>activePublicReads>0,()=>false);
}

export function useDelayedPublicRead(active:boolean,delayMs=280):boolean{
 const busy=usePublicReadBusy();
 const [visible,setVisible]=useState(false);
 useEffect(()=>{
  if(!active||!busy){setVisible(false);return}
  const timer=window.setTimeout(()=>setVisible(true),delayMs);
  return()=>window.clearTimeout(timer);
 },[active,busy,delayMs]);
 return visible;
}
