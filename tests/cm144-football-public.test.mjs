import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {footballTournamentRulePreset} from '../src/tournamentRulePresets.ts';
import {createGroupStage,recordGroupResult,readGroupStage} from '../src/tournamentGroupStage.ts';
const read=p=>readFileSync(new URL('../'+p,import.meta.url),'utf8');

test('decisive football group rules reject ties and accept proper score',()=>{
 const rules=footballTournamentRulePreset(3,5);
 rules.rules_revision=2;
 rules.group.score.allow_draw=false;
 rules.group.points.draw=0;
 let i=0;
 const stage=createGroupStage({tournamentId:'football',rules,optedIn:true,rosterLocked:true,tournamentStatus:'published',hasOfficialKnockout:false,entrants:Array.from({length:4},(_,j)=>({playerId:'p'+j,publicId:'E'+j})),existingMatches:[],random:()=>0.5,matchId:()=>String(++i)});
 const match=stage.matches[0];
 for(const scores of [[0,0],[1,1],[2,2],[3,3],[2,1],[4,2]])assert.throws(()=>recordGroupResult(stage,{tournamentId:'football',matchId:match.id,expectedRevision:0,result:{kind:'score',scores}}));
 const updated=recordGroupResult(stage,{tournamentId:'football',matchId:match.id,expectedRevision:0,result:{kind:'score',scores:[3,2]}}).stage;
 assert.equal(updated.matches.find(m=>m.id===match.id).winner_id,match.player_one_id);
 const rows=readGroupStage(updated)[0].standings;
 assert.equal(rows.find(r=>r.entrant.playerId===match.player_one_id).points,3);
 assert.equal(rows.find(r=>r.entrant.playerId===match.player_two_id).points,0);
});
test('football public dashboard reuses series four layout and shows only actual official data',()=>{
 const page=read('src/TournamentPublicationPage.tsx'), football=read('src/FootballPublicDashboard.tsx'),admin=read('src/AdaptiveTournamentAdmin.tsx');
 assert.match(page,/detail\?\.gameCode==='football'&&detail.groupDrawAllowed===false/);
 for(const cls of ['series4-title','series4-tabs','series4-standings','series4-fixture-grid','series4-knockout-list'])assert.ok(football.includes(cls));
 for(const label of ['گروه‌ها و جدول‌ها','سیدبندی','برنامه و نتایج','مسیر تا قهرمانی','برد','باخت'])assert.ok(football.includes(label));
 assert.doesNotMatch(football,/row\.draws|برد\/مساوی\/باخت/);
 assert.match(football,/detail\.knockoutMatches/);
 assert.match(football,/detail\.seeding\?\.entries/);
 assert.match(admin,/footballNoDraw&&pair\[0\]===pair\[1\]/);
 const sql=read('supabase/migrations/20261226013700_cm144_football_no_draw.sql');
 assert.match(sql,/jsonb_set\(jsonb_set\(jsonb_set\(old_rules,'\{group,score,allow_draw\}','false'\)/);
 assert.match(sql,/groupDrawAllowed/);
 assert.match(sql,/status<>'scheduled'/);
});
