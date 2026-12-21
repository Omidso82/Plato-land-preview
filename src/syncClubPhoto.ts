import {supabase} from './supabase';
// Never accept an object key or account ID from the browser. The Edge Function verifies both.
export async function syncClubPhoto(bulk=false,after:string|null=null){
 if(typeof window==='undefined'||window.location.origin!=='https://platoland.ir'||!supabase)return null;
 const {data,error}=await supabase.functions.invoke('rewards-cm113-photo',{body:{bulk,after}});
 if(error)throw error;
 return data as {credited:number;duplicate:number;skipped:number;retry:number;next:string|null};
}
