import { SUPABASE_PUBLISHABLE_KEY, SUPABASE_URL } from './supabase';
import {boundedReadFetch} from './readPerformance';

export async function fetchTournamentApi(path: string, init?:RequestInit) {
  let response:Response;
  const read=['GET','HEAD'].includes((init?.method||'GET').toUpperCase());
  const request=(url:string,options:RequestInit)=>read?boundedReadFetch(fetch,url,options):fetch(url,options);
  if(import.meta.env.VITE_P08_API_TRANSPORT==='supabase'){
    const headers=new Headers(init?.headers);
    headers.set('apikey',SUPABASE_PUBLISHABLE_KEY);
    response=await request(SUPABASE_URL+'/functions/v1/plato-land-tournament-engine/'+path.slice('/api/'.length),
      {...init,headers,redirect:'error'});
  } else {
    response=await request(path,{...init,redirect:'error'});
  }
  if(!(response.headers.get('Content-Type')??'').includes('application/json')){
    throw new Error('سرویس موتور مسابقات در دسترس نیست.');
  }
  return response;
}
