import { assert, assertEquals } from 'jsr:@std/assert';
import { fixturePool, fixtureAuth, request, id } from './p06-fixture.ts';
import { createPublicationServer, type DeliveryOptions } from '../ops/universal-tournament/p06/publicationServer.ts';
import type { GroupPgConnection } from '../src/postgresTournamentGroupStore.ts';
import { renderTournamentTelegram } from '../src/publishedTournamentTelegram.ts';

// Only the existing synthetic P03 tournament is used. No P05 define/draw/results mutations.
Deno.test('CM102 restricted real PostgreSQL publication/preview/destination/receipt and failure safety', async () => {
  const pool=fixturePool();
  const sent:Array<{text:string,destination:string}>=[];
  let fail=false;
  const delivery:DeliveryOptions={destinations:['test_group','main_channel'],async send(text,destination){
    sent.push({text,destination}); if(fail)throw Error('synthetic ambiguous transport failure');
  }};
  const connect=async()=> {
    const db=await pool.connect();
    try { await db.query('set role p08_ir_service'); }
    catch(error) { db.release(true); throw error; }
    return { query:(sql:string,params?:unknown[])=>db.query(sql,params),release:()=>db.release(true) } as GroupPgConnection;
  };
  const server=createPublicationServer(connect,fixtureAuth,delivery,true);
  const disabled=createPublicationServer(connect,fixtureAuth,undefined,true);
  const base='/api/tournament-announcements?id='+id(1),path=base+'&template=overview';
  const sections={roster:true,memberNames:false,groups:false,groupResults:false,knockout:false,knockoutResults:false};
  const get=(token='fixture-owner')=>server(request(path,undefined,token));
  const send=(key:string,destination='test_group',confirmed=true,token='fixture-owner')=>server(request(path,{kind:'send',key,destination,confirmed,part:0},token));
  const publish=()=>server(request(base,{kind:'publish',sections}));
  try {
    assertEquals((await get('')).status,401);
    assertEquals((await get('fixture-manager')).status,403);
    assertEquals((await get('fixture-user')).status,403);
    assertEquals((await get()).status,404);
    const publication=await publish();
    if(publication.status!==200)throw Error('restricted publication: '+publication.status+' '+await publication.text());
    const publicResponse=await server(request('/api/published-tournaments?id='+id(1),undefined,''));
    assertEquals(publicResponse.status,200);
    const doc=await publicResponse.json();
    const expectedRoster=(await pool.query("select count(*)::int count from public.registrations where tournament_id=$1 and status in ('approved','registered') and not is_reserve",[id(1)])).rows[0].count;
    assert(expectedRoster>0);
    assertEquals(doc.roster.length,expectedRoster);
    assert(!JSON.stringify(doc).includes('registration_id'));
    const preview=await get();
    if(preview.status!==200)throw Error('restricted preview: '+preview.status+' '+await preview.text());
    const packet=await preview.json();
    assertEquals(packet.pages,renderTournamentTelegram(doc,'overview'));
    assertEquals(packet.destinations,['test_group','main_channel']);
    assertEquals(packet.history,[]);
    assertEquals(sent.length,0);
    assertEquals((await disabled(request(path,{kind:'send',key:packet.key,destination:'test_group',confirmed:true,part:0}))).status,409);
    assertEquals((await send(packet.key,'test_group',false)).status,400);
    assertEquals((await send(packet.key,'not_allowed')).status,400);
    assertEquals((await send(packet.key,'test_group',true,'fixture-manager')).status,403);
    assertEquals((await send('wrong')).status,409);
    assertEquals(sent.length,0);
    const race=await Promise.all([send(packet.key),send(packet.key)]);
    const outcomes=race.map(r=>r.status).sort();
    if(JSON.stringify(outcomes)!=='[200,409]')throw Error('test-group race: '+JSON.stringify(outcomes)+' '+JSON.stringify(await Promise.all(race.map(r=>r.text()))));
    assertEquals(sent,[{text:packet.pages[0],destination:'test_group'}]);
    assertEquals((await send(packet.key,'main_channel')).status,200);
    assertEquals((await send(packet.key,'main_channel')).status,409);
    assertEquals(sent,[{text:packet.pages[0],destination:'test_group'},{text:packet.pages[0],destination:'main_channel'}]);
    const history=await(await get()).json();
    assertEquals(history.history.map((row:{destination:string;state:string})=>row.destination+':'+row.state).sort(),['main_channel:sent','test_group:sent']);
    const db=await pool.connect();
    try {
      await db.query('begin');
      await db.query("select set_config('request.jwt.claim.sub',$1,true)",[id(90)]);
      await db.query('set local role p08_ir_service');
      assertEquals((await db.query('select count(*)::int count from private.p06_delivery where tournament_id=$1',[id(1)])).rows[0].count,2);
      await db.query('savepoint wrong_actor');
      let refused=false;
      try{await db.query("insert into private.p06_delivery(tournament_id,revision,template,part,actor_id,state,destination) values($1,99,'overview',0,$2,'reserved','test_group')",[id(1),id(91)]);}catch{refused=true;}
      assert(refused);await db.query('rollback to savepoint wrong_actor');
      await db.query("select set_config('request.jwt.claim.sub',$1,true)",[id(91)]);
      assertEquals((await db.query('select count(*)::int count from private.p06_delivery where tournament_id=$1',[id(1)])).rows[0].count,0);
    }finally{await db.query('rollback');db.release();}
    // Stale previews and uncertain network sends must never cause a duplicate.
    assertEquals((await publish()).status,200);
    const next=await(await get()).json();
    assertEquals((await send(packet.key)).status,409);
    fail=true;
    const uncertain=await send(next.key,'main_channel');
    assertEquals(uncertain.status,502);
    assertEquals((await uncertain.json()).state,'unconfirmed');
    assertEquals((await send(next.key,'main_channel')).status,409);
    assertEquals(sent.length,3);
    const third=await(await get()).json();
    assert(third.history.some((entry:{destination:string;state:string})=>entry.destination==='main_channel'&&entry.state==='unconfirmed'));
    // Existing legacy destination-unknown receipts conservatively block both destinations.
    assertEquals((await publish()).status,200);
    const legacy=await(await get()).json();
    await pool.query("insert into private.p06_delivery(tournament_id,revision,template,part,actor_id,state) values($1,$2,'overview',0,$3,'sent')",[id(1),legacy.revision,id(90)]);
    assertEquals((await send(legacy.key,'test_group')).status,409);
    assertEquals((await send(legacy.key,'main_channel')).status,409);
    assertEquals(sent.length,3);
    assertEquals((await server(request(base,{kind:'revoke'}))).status,200);
    assertEquals((await get()).status,404);
    assertEquals((await server(request('/api/published-tournaments?id='+id(1),undefined,''))).status,404);
  } finally {await pool.end();}
});
