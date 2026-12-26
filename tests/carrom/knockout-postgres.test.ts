import { assert, assertEquals, assertRejects } from 'jsr:@std/assert@1';
import pg from 'npm:pg@8.16.3';
import { postgresTournamentKnockout, readVersionedKnockoutDraw } from '../../src/postgresTournamentKnockout.ts';
import { resolveKnockoutSlot } from '../../src/tournamentKnockout.ts';
import { projectPublication } from '../../ops/universal-tournament/p06/projectPublication.ts';
import { createPublicationServer } from '../../ops/universal-tournament/p06/publicationServer.ts';
import { publicBracketForDiagram } from '../../src/publicTournamentReadAdapter.ts';
import type { GroupPgConnection } from '../../src/postgresTournamentGroupStore.ts';
import type { PublishedTournament } from '../../src/publishedTournament.ts';

const id=(n:number)=>'00000000-0000-0000-0000-'+String(n).padStart(12,'0');
const rules={format:'knockout_only',seeding:'random',knockout:{score:{max:1,min:0,no_show:'manual_review',loser_max:0,allow_draw:false,winner_min:1,winner_method:'score'},allow_bye:true,third_place:false,stage_scores:{}},game_code:'carrom',capacity_unit:'players',rules_revision:1,schema_version:1};
const sections={roster:true,memberNames:true,groups:true,groupResults:true,knockout:true,knockoutResults:true};
Deno.test('Carrom: real PostgreSQL writer + production public read; 16 players and 14 players with BYE',async()=>{
  const host=Deno.env.get('P04_PG_SOCKET');
  assert(host?.startsWith('/tmp/'));
  const pool=new pg.Pool({host,port:55432,database:'p04_fixture',user:'postgres'});
  const actor=id(90);
  const auth=()=>({auth:{getUser:()=>Promise.resolve({data:{user:{id:actor}},error:null})}});
  const connect=async()=>{const c=await pool.connect();await c.query("select set_config('fixture.role','owner',false)");return c as unknown as GroupPgConnection;};
  const writer=postgresTournamentKnockout(connect,auth());
  const publicServer=createPublicationServer(connect,auth,undefined,true);
  try{
    await pool.query("insert into private.p02_league_game(league_code,game_code,game_label) values('official_carrom','carrom','Carrom')");
    for(const [size,offset,candidate] of [[16,1000,false],[14,2000,false],[16,3000,true],[14,4000,true]] as const){
      if(offset===3000)await pool.query(await Deno.readTextFile('ops/universal-tournament/p08/CM-CARROM-PUBLIC-RECOVERY-CANDIDATE.sql'));
      const event=id(offset),series=id(offset+1);
      const c=await pool.connect();
      try{
        await c.query('begin');await c.query('set local session_replication_role=replica');
        await c.query("insert into private.p02_external_series(id,league_code,series_number,series_name,lifecycle_status) values($1,'official_carrom',$2,'Synthetic','planned')",[series,offset]);
        await c.query("insert into public.tournaments(id,game_type,status,capacity,registration_open,platform_settings) values($1,'carrom','published',16,false,'{\"publicBracket\":false}')",[event]);
        await c.query('insert into private.p02_registration_config(tournament_id,external_series_id,rules,roster_locked_at) values($1,$2,$3,now())',[event,series,JSON.stringify(rules)]);
        for(let i=0;i<size;i++)await c.query("insert into public.registrations(id,tournament_id,player_id,plato_id,display_name,registration_type,status) values($1,$2,$3,$4,$5,'individual','approved')",[id(offset+100+i),event,id(offset+200+i),'C'+offset+'P'+i,'Synthetic '+i]);
        await c.query('commit');
      }catch(e){await c.query('rollback');throw e;}finally{c.release();}
      const get=()=>publicServer(new Request('http://fixture/api/published-tournaments?id='+event));
      const publicDoc=async():Promise<PublishedTournament>=>{const r=await get();if(r.status!==200)await pool.query('select document from private.p08_read_publication($1::uuid)',[event]);assertEquals(r.status,200,await r.clone().text());return r.json();};
      const project=(visible:boolean)=>projectPublication((sql,values)=>pool.query(sql,values),{id:event,title:'Synthetic Carrom',status:'published',archived:false,public_bracket:visible,rules},sections,1);
      const store=async(visible:boolean)=>{
        const doc=await project(visible);
        await pool.query('insert into private.p06_publication(tournament_id,revision,document) values($1,1,$2) on conflict(tournament_id) do update set document=excluded.document',[event,JSON.stringify(doc)]);
      };
      const setState=async(status:string,visible:boolean)=>{const c=await pool.connect();try{await c.query('begin');await c.query('set local session_replication_role=replica');await c.query("update public.tournaments set status=$2,platform_settings=jsonb_build_object('publicBracket',$3::boolean) where id=$1",[event,status,visible]);await c.query('commit');}finally{c.release();}};
      assertEquals((await get()).status,404,'No publication snapshot = no public page');
      await store(false); // owner has published registration info only
      let state=await writer.createDraw(event);
      assertEquals(state.plan.entrantCount,size);
      assertEquals(state.plan.matches.length,size-1);
      assertEquals(state.plan.matches.filter(m=>m.stage==='third_place').length,0);
      assertEquals(state.plan.byeCount,size===16?0:2);
      await assertRejects(()=>writer.createDraw(event));
      assert(!(await publicDoc()).bracket,'hidden draw is not public');
      await setState('published',true);
      const initial=await publicDoc();
      assertEquals(initial.bracket?.matches.length,size-1,'missing public bracket reconstructed');
      assertEquals(publicBracketForDiagram(initial.bracket!).matches.length,size-1);
      await assertRejects(()=>writer.saveResult({tournamentId:event,matchId:state.plan.matches[0].id,expectedRevision:state.revision,decision:{kind:'score',scores:[1,0]}}),Error,'Official start required');
      await setState('ongoing',true);
      const save=(matchId:string,expectedRevision:number,decision:Parameters<typeof writer.saveResult>[0]['decision'],reason?:string)=>writer.saveResult({tournamentId:event,matchId,expectedRevision,decision,reason});
      const first=state.plan.matches[0];
      await assertRejects(()=>save(first.id,state.revision,{kind:'score',scores:[1,1]}));
      await assertRejects(()=>save(first.id,state.revision,{kind:'score',scores:[2,0]}));
      await assertRejects(()=>save(first.id,state.revision,{kind:'forfeit',winner:0}));
      state=await save(first.id,state.revision,{kind:'score',scores:[1,0]});
      const missing=(await publicDoc()).knockoutMatches!.find(m=>m.matchId===first.id);
      if(candidate){
        assertEquals(missing?.result?.scores,[1,0],'Candidate: reconstructed bracket instantly displays persisted result');
        console.log('FIXED: roster-only snapshot -> draw and result visible without re-publication; size='+size);
      }else{
        assertEquals(missing?.result,undefined,'REPRODUCED: reconstructed bracket lacks podium and stays stale');
        console.log('REPRODUCED: roster-only snapshot -> draw shown, result stale; size='+size);
        await store(true); // explicit full publication control; no further publishing for remaining results
      }
      let doc=await publicDoc();
      if(candidate)await Deno.writeTextFile(host+'/carrom-'+size+'-first.json',JSON.stringify(doc));
      assertEquals(doc.knockoutMatches!.find(m=>m.matchId===first.id)?.result?.scores,[1,0]);
      await assertRejects(()=>save(first.id,state.revision-1,{kind:'score',scores:[1,0]}));
      await assertRejects(()=>save(first.id,state.revision,{kind:'score',scores:[1,0]}));
      const games=state.plan.matches.map(m=>m.id);
      for(const [i,matchId] of games.entries()){
        if(matchId===first.id)continue;
        const match=state.plan.matches.find(m=>m.id===matchId)!;
        const one=resolveKnockoutSlot(match.slotOne,state.plan.matches);
        const two=resolveKnockoutSlot(match.slotTwo,state.plan.matches);
        assert(one&&two,'Both participants resolved from saved feeder winners');
        if(i===1||(candidate&&size===14&&match.stage==='final')){
          state=await save(matchId,state.revision,{kind:'review_pending'},'Synthetic absence review');
          assertEquals(state.plan.matches.find(m=>m.id===matchId)?.winnerRegistrationId,null);
          state=await save(matchId,state.revision,{kind:'forfeit',winner:1},'Synthetic reviewed decision');
        }else state=await save(matchId,state.revision,{kind:'score',scores:i%2?[0,1]:[1,0]});
        const row=(await pool.query('select draw,revision from public.tournament_knockout_draws where tournament_id=$1',[event])).rows[0];
        assertEquals(row.revision,state.revision);
        const persisted=readVersionedKnockoutDraw(row.draw)!;
        assertEquals(persisted,state.plan,'Reloaded DB draw equals returned state');
        doc=await publicDoc();
        const winner=state.plan.matches.find(m=>m.id===matchId)!;
        const winningEntrant=[one,two].find(e=>e.registrationId===winner.winnerRegistrationId)!;
        const published=doc.knockoutMatches!.find(m=>m.matchId===matchId)!;
        assertEquals(published.status,'completed');
        assertEquals(published.result?.scores,[winner.scoreOne,winner.scoreTwo]);
        assertEquals(published.slots.find(slot=>slot.entrant?.platoId===winningEntrant.platoId)?.entrant?.publicId,published.result?.winnerPublicId);
        for(const next of doc.knockoutMatches!)for(const slot of next.slots){
          if(slot.kind==='winner'&&slot.matchId===matchId)assertEquals(slot.entrant?.platoId,winningEntrant.platoId,'Public next round updates without republish');
        }
        assertEquals(publicBracketForDiagram(doc.bracket!).matches.find(m=>m.key===matchId)?.score_one,winner.scoreOne);
      }
      assertEquals(doc.status,'completed');
      assertEquals(doc.podium?.[0].placement,1);
      if(candidate){
        const persisted=(await pool.query('select document from private.p06_publication where tournament_id=$1',[event])).rows[0].document;
        assert(!persisted.bracket&&!persisted.podium,'Candidate did not rewrite owner publication snapshot');
      }
      assertEquals(doc.knockoutMatches!.filter(m=>m.status==='completed').length,size-1);
      const count=(await pool.query('select count(*)::int n from public.tournament_knockout_result_history where tournament_id=$1',[event])).rows[0].n;
      assertEquals(count,size+(candidate&&size===14?1:0)); // n-1 results + manual absence reviews
      if(candidate)await Deno.writeTextFile(host+'/carrom-'+size+'-final.json',JSON.stringify(doc));
      console.log((candidate?'CANDIDATE PASS: ':'BASELINE PASS: ')+size+' players, '+(size-1)+' saved matches, public advancement, podium, completed status, '+count+' history records');
    }
  }finally{await pool.end();}
});
