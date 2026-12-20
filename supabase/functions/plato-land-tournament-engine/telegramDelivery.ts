import type { DeliveryOptions, TelegramDestination } from '../../../ops/universal-tournament/p06/publicationServer.ts';

const keys:Record<TelegramDestination,string>={test_group:'TELEGRAM_TEST_CHAT_ID',main_channel:'TELEGRAM_MAIN_CHANNEL_ID'};
export function createTelegramDelivery(env:(key:string)=>string|undefined,request:typeof fetch=fetch):DeliveryOptions|undefined {
  if(env('P08_TELEGRAM_DELIVERY_ENABLED')!=='true')return undefined;
  const raw=env('P08_TELEGRAM_ALLOWED_DESTINATIONS')?.split(',').map(value=>value.trim())??[];
  if(!raw.length||raw.length>2||raw.some(value=>!Object.prototype.hasOwnProperty.call(keys,value))||new Set(raw).size!==raw.length)return undefined;
  const destinations=raw as TelegramDestination[];
  const token=env('TELEGRAM_BOT_TOKEN');
  if(!token||!destinations.every(destination=>Boolean(env(keys[destination]))))return undefined;
  const chats=new Map(destinations.map(destination=>[destination,env(keys[destination])!]));
  return {destinations,async send(text,destination){
    const chat=chats.get(destination);
    if(!chat||!text||text.length>3900)throw new Error('Telegram delivery unavailable');
    try {
      const result=await request('https://api.telegram.org/bot'+token+'/sendMessage',{
        method:'POST',headers:{'Content-Type':'application/json'},redirect:'error',signal:AbortSignal.timeout(8000),
        body:JSON.stringify({chat_id:chat,text,disable_web_page_preview:true}),
      });
      const receipt=await result.json();
      if(!result.ok||receipt?.ok!==true||!Number.isInteger(receipt?.result?.message_id))throw new Error();
    }catch{throw new Error('Telegram delivery unconfirmed');}
  }};
}
