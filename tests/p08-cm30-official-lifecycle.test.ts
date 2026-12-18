import { assert, assertEquals, assertRejects } from 'jsr:@std/assert@1';
import { createAdaptiveAdmin } from '../ops/universal-tournament/p05/adaptiveAdmin.ts';
import { postgresTournamentGroupStore, type GroupPgConnection } from '../src/postgresTournamentGroupStore.ts';
import { postgresTournamentKnockout } from '../src/postgresTournamentKnockout.ts';
import { tournamentRulePreset } from '../src/tournamentRulePresets.ts';
import type { GroupFixture } from '../src/tournamentGroupStage.ts';

const id='00000000-0000-4000-8000-000000000001', series='00000000-0000-4000-8000-000000000002';
const session={auth:{getUser:()=>Promise.resolve({data:{user:{id}},error:null})}};
const rules=tournamentRulePreset('mench')!;
function connection(run:(sql:string,params?:unknown[])=>unknown[]):GroupPgConnection {
  return {query:<Row>(sql:string,params?:unknown[])=>Promise.resolve({rows:run(sql,params) as Row[],rowCount:1}),release:()=>{}};
}
Deno.test('official start command requires owner and commits the existing status update only when ready',async()=>{
  for(const [owner,ready,wanted] of [[false,true,403],[true,false,409],[true,true,200]] as const){
    const statements:string[]=[];
    const event={id,title:'Fixture',status:'published',registration_open:!ready,roster_locked_at:ready?'locked':null,
      rules,series_id:null,external_series_id:series,public_bracket:false};
    const handler=createAdaptiveAdmin(async()=>connection(sql=>{
      statements.push(sql);
      if(sql.includes(' as owner'))return [{owner}];
      if(sql.includes('select t.id,t.title,t.status,t.registration_open'))return [event];
      if(sql.includes('select permission from unnest'))return [{permission:'registrations'},{permission:'results'}];
      if(sql.includes("set status='ongoing'"))event.status='ongoing';
      return [];
    }),()=>session);
    const response=await handler(new Request('https://example.test/api/adaptive-tournament?id='+id,{method:'POST',body:JSON.stringify({kind:'start'})}));
    assertEquals(response.status,wanted);
    assertEquals(statements.filter(s=>s.includes("set status='ongoing'")).length,wanted===200?1:0);
    if(wanted===200){const body=await response.json();assertEquals(body.event.status,'ongoing');assertEquals(body.officialStartRequired,true);}
  }
});
Deno.test('group result writer rejects a new external series before start, allows ongoing and unchanged legacy',async()=>{
  const match={id,tournament_id:id,player_one_id:id,player_two_id:series,status:'completed',revision:1} as GroupFixture;
  for(const [status,external,allowed] of [['published',series,false],['ongoing',series,true],['published',null,true]] as const){
    const statements:string[]=[];
    const store=postgresTournamentGroupStore(async()=>connection(sql=>{
      statements.push(sql);
      if(sql.includes('select c.rules,t.status'))return [{rules:tournamentRulePreset('backgammon'),status,external_series_id:external}];
      if(sql.includes(' as allowed'))return [{allowed:true}];
      return [];
    }),id);
    const run=()=>store.withTournamentLock(id,tx=>tx.saveMatch(match,0));
    if(allowed)await run();else await assertRejects(run,Error,'Official start required');
    assertEquals(statements.some(s=>s.includes('update public.matches set player_one_score')),allowed);
    assertEquals(statements.at(-1),allowed?'commit':'rollback');
  }
});
Deno.test('knockout result writer refuses published external series before reading or writing results',async()=>{
  const statements:string[]=[];
  const store=postgresTournamentKnockout(async()=>connection(sql=>{
    statements.push(sql);
    if(sql.includes('select c.rules,t.status'))return [{rules,status:'published',registration_open:false,external_series_id:series}];
    return [];
  }),session);
  await assertRejects(()=>store.saveResult({tournamentId:id,matchId:'F',expectedRevision:1,decision:{kind:'score',scores:[4,0]}}),Error,'Official start required');
  assert(!statements.some(s=>s.includes('select revision,draw')||s.includes('insert into public.tournament_knockout_result_history')));
  assertEquals(statements.at(-1),'rollback');
});
