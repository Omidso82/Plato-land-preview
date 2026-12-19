import { SUPABASE_PUBLISHABLE_KEY, SUPABASE_URL } from './supabase';

export async function fetchTournamentApi(path: string, init?:RequestInit) {
  let response:Response;
  if(import.meta.env.VITE_P08_API_TRANSPORT==='supabase'){
    const headers=new Headers(init?.headers);
    headers.set('apikey',SUPABASE_PUBLISHABLE_KEY);
    response=await fetch(SUPABASE_URL+'/functions/v1/plato-land-tournament-engine/'+path.slice('/api/'.length),
      {...init,headers,redirect:'error'});
  } else {
    response=await fetch(path,{...init,redirect:'error'});
  }
  if(!(response.headers.get('Content-Type')??'').includes('application/json')){
    throw new Error('سرویس موتور مسابقات در دسترس نیست.');
  }
  return response;
}
