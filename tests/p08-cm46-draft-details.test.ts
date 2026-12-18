import { assertEquals,assertThrows } from 'jsr:@std/assert';
import { readTournamentDraftDetails } from '../src/tournamentDraftDetails.ts';
Deno.test('optional existing fields, ISO timestamps and owner draft details validation',()=>{
  assertEquals(readTournamentDraftDetails(undefined),undefined);
  assertEquals(readTournamentDraftDetails({description:'  نمونه  ',requireProfileScreenshot:true})?.description,'نمونه');
  assertEquals(readTournamentDraftDetails({requireProfileScreenshot:true})?.requireProfileScreenshot,true);
  assertEquals(readTournamentDraftDetails({registrationEndsAt:'2026-12-24T12:00:00.000Z',startsAt:'2026-12-25T12:00:00.000Z'})?.registrationEndsAt,'2026-12-24T12:00:00.000Z');
  for(const input of [null,[],{description:1},{publicRules:'x'.repeat(8001)},{requireProfileScreenshot:'false'},
      {startsAt:'2026-12-25'},{registrationStartsAt:'2026-12-25T12:00:00.000Z',registrationEndsAt:'2026-12-24T12:00:00.000Z'},
      {registrationEndsAt:'2026-12-26T12:00:00.000Z',startsAt:'2026-12-25T12:00:00.000Z'}]){
    assertThrows(()=>readTournamentDraftDetails(input));
  }
});

import { tournamentRuntimeRouteAllowed as allowed } from '../supabase/functions/plato-land-tournament-engine/featureGate.ts';
Deno.test('P06 and P07 gates default closed, predictions require publication, unrelated routes stay closed',()=>{
 const path=(name:string)=>'/plato-land-tournament-engine/'+name;
 for(const [publication,predictions] of [[false,false],[false,true],[true,false],[true,true]] as const){
  assertEquals(allowed(path('adaptive-tournament'),publication,predictions),true);
  for(const name of ['published-tournaments','tournament-announcements'])assertEquals(allowed(path(name),publication,predictions),publication);
  for(const name of ['universal-prediction','universal-prediction-admin'])assertEquals(allowed(path(name),publication,predictions),publication&&predictions);
  assertEquals(allowed(path('telegram'),publication,predictions),false);assertEquals(allowed('/unrelated',publication,predictions),false);
 }
});
