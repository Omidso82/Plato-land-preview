import assert from 'node:assert/strict';
import test from 'node:test';
import {createTelegramDelivery} from '../supabase/functions/plato-land-tournament-engine/telegramDelivery.ts';
const secure={P08_TELEGRAM_DELIVERY_ENABLED:'true',P08_TELEGRAM_ALLOWED_DESTINATIONS:'test_group,main_channel',TELEGRAM_BOT_TOKEN:'fixture-token',TELEGRAM_TEST_CHAT_ID:'fixture-test',TELEGRAM_MAIN_CHANNEL_ID:'fixture-main'};
const env=overrides=>key=>({...secure,...overrides})[key];
test('closed by default and invalid config',()=>{
  for(const overrides of [{P08_TELEGRAM_DELIVERY_ENABLED:undefined},{P08_TELEGRAM_DELIVERY_ENABLED:'false'},{P08_TELEGRAM_ALLOWED_DESTINATIONS:'test_group,other'},{P08_TELEGRAM_ALLOWED_DESTINATIONS:'test_group,test_group'},{TELEGRAM_MAIN_CHANNEL_ID:undefined},{TELEGRAM_BOT_TOKEN:undefined}])assert.equal(createTelegramDelivery(env(overrides)),undefined);
});
test('exact explicit allowlist targets and no automatic retry',async()=>{
  const calls=[];
  const mock=async(url,input)=>{calls.push({url,body:JSON.parse(input.body),redirect:input.redirect});return Response.json({ok:true,result:{message_id:123}})};
  const sender=createTelegramDelivery(env({}),mock);
  assert.deepEqual(sender.destinations,['test_group','main_channel']);
  await sender.send('سلام','test_group');await sender.send('سلام','main_channel');
  assert.equal(calls.length,2);
  assert.deepEqual(calls.map(x=>x.body.chat_id),['fixture-test','fixture-main']);
  assert.ok(calls.every(x=>x.url==='https://api.telegram.org/botfixture-token/sendMessage'&&x.redirect==='error'));
  await assert.rejects(sender.send('سلام','forbidden'));await assert.rejects(sender.send('','test_group'));assert.equal(calls.length,2);
});
test('ambiguous and malformed receipts fail without secrets or retry',async()=>{
  let n=0;
  const sender=createTelegramDelivery(env({}),async()=>{n++;throw Error('fixture-token fixture-main')});
  await assert.rejects(sender.send('hello','main_channel'),{message:'Telegram delivery unconfirmed'});assert.equal(n,1);
  const malformed=createTelegramDelivery(env({}),async()=>Response.json({ok:true,result:{}}));
  await assert.rejects(malformed.send('hello','main_channel'),{message:'Telegram delivery unconfirmed'});
});
