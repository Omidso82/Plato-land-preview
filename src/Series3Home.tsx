import React,{useEffect,useState} from 'react';
import Series3Gallery from './Series3Gallery';
import {supabase} from './supabase';

export default function Series3Home() {
  const [series4Active,setSeries4Active]=useState<boolean|null>(null);

  useEffect(()=>{
    const client=supabase;
    if(!client)return;
    let active=true;
    let latestRequest=0;
    async function refresh(){
      if(!client)return;
      const request=++latestRequest;
      try{
        const {data,error}=await client.rpc('plato_public_prediction_series_status',{p_event_key:'series4'});
        if(active&&request===latestRequest){
          setSeries4Active(!error&&data?.lifecycle_status==='started');
        }
      }catch{
        if(active&&request===latestRequest)setSeries4Active(false);
      }
    }

    void refresh();
    window.addEventListener('focus',refresh);
    const interval=window.setInterval(refresh,60_000);
    return ()=>{
      active=false;
      window.removeEventListener('focus',refresh);
      window.clearInterval(interval);
    };
  },[]);

  return <Series3Gallery showTournamentEntry tournamentEntriesPending={series4Active===null} tournamentEntries={series4Active ? [{
    id:'series4',
    title:'سری چهارم تخته‌نرد',
    game:'تخته‌نرد',
    state:'active',
    href:'/series4/',
  }] : []}/>;
}
