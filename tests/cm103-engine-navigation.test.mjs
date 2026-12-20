import test from 'node:test';
import assert from 'node:assert/strict';
import * as n from '../src/engineNavigation.ts';
const id='777c18b8-5500-4bb0-948e-f84377dfd78a';
const other='11111111-2222-3333-4444-555555555555';
const u=href=>new URL(href,'https://platoland.ir');
for(const view of ['active','upcoming','archive']){
 test('directory '+view+' roundtrip',()=>{
  const entry=u(n.engineExperienceLink('/?tournament='+id,view));
  assert.equal(entry.searchParams.get('tournament'),id);
  assert.equal(n.publicDirectoryBack(entry.searchParams.get('from')).href,'/#temporary-'+view);
  const pub=u(n.directoryPublicationLink(id,view));
  assert.equal(n.publicationBack(id,pub.searchParams.get('from')).href,'/#temporary-'+view);
  const pred=u(n.publicPredictionLink(id,pub.searchParams.get('from')));
  assert.equal(n.predictionBack(false,id,'',pred.searchParams.get('from')).href,pub.pathname+pub.search);
 });
}
for(const [origin,back] of [['telegram','telegram'],['adaptive-predictions','adaptive-predictions']]){
 test('owner predictions to original announcements '+origin,()=>{
  const pred=u(n.ownerPredictionLink(id,origin));
  const parent=u(n.predictionBack(true,id,'',pred.searchParams.get('from')).href);
  assert.equal(parent.pathname,'/tournament-announcements');
  assert.equal(parent.searchParams.get('id'),id);
  assert.equal(parent.searchParams.get('from'),back);
 });
 test('publication and public prediction preserve announcement origin '+origin,()=>{
  const pub=u(n.enginePublicationLink(id,origin==='telegram'?'telegram':'telegram-adaptive'));
  const pred=u(n.publicPredictionLink(id,pub.searchParams.get('from')));
  assert.equal(n.predictionBack(false,id,'',pred.searchParams.get('from')).href,pub.pathname+pub.search);
  const parent=u(n.publicationBack(id,pub.searchParams.get('from')).href);
  assert.equal(parent.searchParams.get('id'),id);
  assert.equal(parent.searchParams.get('from'),back);
 });
}
test('publication archive and active list',()=>{
 for(const view of ['active','archive'])assert.equal(n.publicationBack(id,'publication-'+view).href,'/tournament-publication?view='+view);
});
test('adaptive, bank and owner card parents',()=>{
 assert.equal(n.adaptiveParent('predictions').href,'/account/?page=admin&section=predictions');
 assert.equal(n.adaptiveParent('requests').href,'/account/?page=admin&section=requests');
 assert.equal(n.adaptiveParent(null).href,'/account/?page=admin&section=tournaments');
 assert.equal(n.predictionBack(true,'','player',null).href,'/account/?page=admin&section=players&tool=players');
 assert.equal(n.announcementBack(id,'telegram').href,'/account/?page=admin&section=telegram');
 assert.equal(n.announcementBack(id,'adaptive-predictions').href,'/adaptive-tournament-admin?id='+id+'&from=predictions&view=predictions');
});
test('invalid input cannot inject a return URL or choose a missing tournament',()=>{
 assert.equal(n.publicationBack(id,'https://example.invalid',true).href,'/#temporary-archive');
 assert.equal(n.announcementBack(id,'//example.invalid').href,'/account/?page=admin&section=telegram');
 assert.equal(n.validEventId('invalid'),'');
 assert.equal(n.eventFromList(id,[{id:other},{id}]),id);
 assert.equal(n.eventFromList('invalid',[{id:other},{id}]),other);
 assert.equal(n.eventFromList(id,[]),'');
});

test('CM106 publication registration roundtrip retains exact tournament and allowlisted parent',()=>{
 for(const origin of ['directory-active','directory-upcoming','publication-active','telegram','telegram-adaptive',null]){
  const registration=u(n.publicationRegistrationLink(id,origin));
  assert.equal(registration.searchParams.get('tournament'),id);
  assert.equal(registration.searchParams.get('from'),'publication-detail');
  const parent=n.tournamentExperienceBack(id,registration.searchParams.get('from'),registration.searchParams.get('publicationFrom'));
  assert.equal(parent.href,n.enginePublicationLink(id,origin??undefined));
 }
 const malicious=u(n.publicationRegistrationLink(id,'https://evil.invalid'));
 assert.equal(malicious.searchParams.has('publicationFrom'),false);
 assert.equal(n.tournamentExperienceBack(id,'publication-detail','//evil.invalid').href,n.enginePublicationLink(id));
 assert.equal(n.tournamentExperienceBack('invalid','publication-detail','telegram','upcoming').href,'/#temporary-upcoming');
});
