import test from 'node:test';
import assert from 'node:assert/strict';
import {publicCampaign,buildMessage,tehranDate} from '../supabase/functions/plato-land-series4-prediction-announcements/message.mjs';
const now=Date.parse('2026-12-15T12:00:00Z');
const base={id:'12345678-1234-1234-1234-123456789abc',event_key:'series4',status:'published',campaign_type:'champion',
 title:'قهرمان',description:'توضیح عمومی',prize_rules:{description:'۵۰ پیپ',secret:'PRIVATE'},is_open:true,
 opens_at:'2026-12-15T11:00:00Z',closes_at:'2026-12-15T13:00:00Z',questions:[{actualAnswer:'PRIVATE'}],public_config:{secret:'PRIVATE'}};
test('only published series four campaigns of supported types are exposed',()=>{
 for(const patch of [{status:'draft'},{status:'archived'},{status:'closed'},{event_key:'series3'},{id:'../bad'},{campaign_type:'unknown'}])
  assert.equal(publicCampaign({...base,...patch},now),null);
 for(const campaign_type of ['champion','match_predictions','custom']){
  const c=publicCampaign({...base,campaign_type},now);assert.equal(c.type,campaign_type);assert.equal(c.available,true);
  const msg=buildMessage([c]);assert.match(msg,/https:\/\/platoland\.ir\/series4-predictions#campaign-12345678/);
  assert.match(msg,/۵۰ پیپ/);assert.doesNotMatch(msg,/PRIVATE/);
 }
});
test('closed, future and invalid deadlines cannot be announced',()=>{
 for(const patch of [{is_open:false},{opens_at:'2026-12-15T14:00:00Z'},{closes_at:'2026-12-15T12:00:00Z'},{closes_at:'bad'}]){
  const c=publicCampaign({...base,...patch},now);assert.equal(c.available,false);assert.throws(()=>buildMessage([c]));
 }
});
test('Tehran time, multi selection, input length and control characters',()=>{
 assert.match(tehranDate(base.closes_at),/۱۶:۳۰/);
 const c=publicCampaign({...base,title:'قهرمان\u202e'},now);
 const msg=buildMessage([c,{...c,title:'دوم'}]);assert.match(msg,/دوم/);assert.doesNotMatch(msg,/\u202e/);
 assert.throws(()=>buildMessage([{...c,description:'x'.repeat(4096)}]));
});
