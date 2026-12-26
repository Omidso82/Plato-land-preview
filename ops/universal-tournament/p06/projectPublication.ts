import type { GroupPgConnection } from '../../../src/postgresTournamentGroupStore.ts';
import { readPostgresGroupStage } from '../../../src/postgresTournamentGroupStore.ts';
import { readVersionedKnockoutDraw } from '../../../src/postgresTournamentKnockout.ts';
import { projectGroupStage, readGroupStage } from '../../../src/tournamentGroupStage.ts';
import { knockoutRankings, resolveKnockoutSlot } from '../../../src/tournamentKnockout.ts';
import { readTournamentRules } from '../../../src/tournamentRules.ts';
import type { TournamentSlot } from '../../../src/tournamentReadModel.ts';
import type { TeamLeg } from '../../../src/teamMatch.ts';
import type { PublicationSections, PublishedEntrant, PublishedMatch, PublishedTournament } from '../../../src/publishedTournament.ts';

export type PublicationEvent = {
  id:string; title:string; status:string; archived:boolean; public_bracket:boolean; rules:unknown;
};

const safeName = (value:string|null|undefined) => (value??'').replace(/[\u0000-\u001f\u007f\u202a-\u202e\u2066-\u2069]/g,'').trim().slice(0,120);

export async function projectPublication(query:GroupPgConnection['query'],event:PublicationEvent,sections:PublicationSections,revision:number):Promise<PublishedTournament> {
  const rules=readTournamentRules(event.rules);
  if(!rules)throw new Error('Invalid tournament rules');
  if(rules.format==='groups_knockout' && sections.knockoutResults && !sections.groupResults)
    throw new Error('Group qualification must be public before knockout results');
  const id=event.id;
  const roster=(await query<{id:string;player_id:string;display_name:string;team_name:string|null}>(`select id,player_id,display_name,
    to_jsonb(r)->>'team_name' as team_name from public.registrations r where tournament_id=$1
    and status in ('approved','registered') and not is_reserve order by id`,[id])).rows;
  const members=sections.memberNames&&rules.team?(await query<{registration_id:string;plato_id:string;name:string;is_captain:boolean}>(`
    select m.registration_id,m.plato_id,to_jsonb(m)->>'display_name' as name,m.is_captain
    from public.registration_members m join public.registrations r on r.id=m.registration_id and r.tournament_id=m.tournament_id
    where r.tournament_id=$1 and r.status in ('approved','registered') and not r.is_reserve
    order by m.is_captain desc,m.plato_id`,[id])).rows:[];
  const byRegistration=new Map<string,PublishedEntrant>();
  const byPlayer=new Map<string,PublishedEntrant>();
  const labels=new Map<string,Map<string,string>>();
  for (const [index,row] of roster.entries()) {
    const visibleMembers=members.filter(member=>member.registration_id===row.id).filter(member=>safeName(member.name));
    const entrant:PublishedEntrant={
      publicId:'E'+(index+1),displayName:safeName(rules.team?row.team_name:row.display_name)||'شرکت‌کننده '+(index+1).toLocaleString('fa-IR'),
      ...(visibleMembers.length?{members:visibleMembers.map(member=>({name:safeName(member.name),captain:member.is_captain}))}:{}),
    };
    byRegistration.set(row.id,entrant);byPlayer.set(row.player_id,entrant);
    labels.set(entrant.publicId!,new Map(visibleMembers.map(member=>[member.plato_id,safeName(member.name)])));
  }
  // Strip resolution and private identifiers from an entrant before using it in fixtures.
  const short = (entrant?:PublishedEntrant) => entrant && {publicId:entrant.publicId,displayName:entrant.displayName};
  const teamLegs=(legs:readonly TeamLeg[]|undefined,a?:PublishedEntrant,b?:PublishedEntrant)=>{
    if(!legs?.length||!a||!b||!sections.memberNames)return undefined;
    const one=labels.get(a.publicId!),two=labels.get(b.publicId!);
    if(legs.some(leg=>!one?.has(leg.first)||!two?.has(leg.second)))return undefined;
    return legs.map(leg=>({first:one!.get(leg.first)!,second:two!.get(leg.second)!,
      ...(leg.scores?{scores:[leg.scores[0],leg.scores[1]] as const}:{forfeitWinner:leg.forfeitWinner})}));
  };
  const doc:PublishedTournament={
    id,title:safeName(event.title),format:rules.format,team:Boolean(rules.team),status:event.status,archived:event.archived,revision,gameCode:rules.game_code,groupDrawAllowed:rules.group?.score.allow_draw,
    ...(sections.roster?{roster:roster.map(row=>byRegistration.get(row.id)!)}:{}),
  };
  const group=sections.groups&&rules.group?await readPostgresGroupStage(query,id,rules):undefined;
  if(group){
    const standings=readGroupStage(group);
    const groupProjection=projectGroupStage(group);
    const groupSource=new Map(group.matches.map(match=>[match.id,match]));
    doc.groups=group.groups.map(item=>{
      const row=standings.find(entry=>entry.groupId===item.id)!;
      return {
        id:item.id,entrants:item.entrants.flatMap(player=>short(byPlayer.get(player.playerId))??[]),
        ...(sections.groupResults?{
          standings:row.standings.flatMap(position=>{
            const entrant=short(byPlayer.get(position.entrant.playerId));
            return entrant?[{entrant,groupId:item.id,rank:position.rank,played:position.played,points:position.points,wins:position.wins,losses:position.losses,draws:position.draws,scoreFor:position.scoreFor,scoreAgainst:position.scoreAgainst,scoreDifference:position.scoreFor-position.scoreAgainst}]:[];
          }),
          qualifiers:row.officialQualifiers.flatMap(player=>short(byPlayer.get(player.playerId))??[]),
        }:{}),
      };
    });
    doc.groupMatches=groupProjection.matches.map(match=>{
      const source=groupSource.get(match.matchId)!;
      const a=byPlayer.get(source.player_one_id),b=byPlayer.get(source.player_two_id);
      const slots:[TournamentSlot,TournamentSlot]=[a,b].map(entrant=>entrant?{kind:'entrant',entrant:short(entrant)!}:{kind:'unknown'}) as [TournamentSlot,TournamentSlot];
      const result=sections.groupResults&&match.result?{
        scores:match.result.scores,winnerPublicId:byPlayer.get(source.winner_id??'')?.publicId,decision:match.result.decision,
        legs:teamLegs(source.teamLegs,a,b),
      }:undefined;
      return {matchId:match.matchId,stage:match.stage,groupId:match.groupId,round:match.round,scheduledAt:match.scheduledAt,
        status:result?'completed':'scheduled',slots,result};
    });
  }
  if(sections.knockout&&event.public_bracket){
    const raw=(await query<{draw:unknown}>('select draw from public.tournament_knockout_draws where tournament_id=$1',[id])).rows[0];
    const plan=readVersionedKnockoutDraw(raw?.draw);
    if(plan){
      const idsVisible=sections.knockoutResults||rules.format==='knockout_only'||sections.groups&&sections.groupResults;
      doc.knockoutMatches=plan.matches.map((match):PublishedMatch=>{
        const toSlot=(slot:typeof match.slotOne):TournamentSlot=>{
          if(slot.kind==='entrant'){
            const entrant=idsVisible?short(byRegistration.get(slot.entrant.registrationId)):undefined;
            if(!entrant)return {kind:'unknown'};
            return {kind:plan.byeEntrants.some(bye=>bye.registrationId===slot.entrant.registrationId)?'bye':'entrant',entrant};
          }
          const resolved=sections.knockoutResults?resolveKnockoutSlot(slot,plan.matches):null;
          return {kind:slot.kind,matchId:slot.matchId,entrant:resolved?short(byRegistration.get(resolved.registrationId)):undefined};
        };
        const decision=match.recordedDecision;
        const result=sections.knockoutResults&&decision&&(match.winnerRegistrationId||decision.kind==='double_no_show')?{
          scores:[match.scoreOne,match.scoreTwo] as const,winnerPublicId:byRegistration.get(match.winnerRegistrationId??'')?.publicId,
          decision:decision.kind==='score'?(decision.tiebreak?{method:'tiebreak' as const,scores:decision.tiebreak}:{method:'score' as const})
            :decision.kind==='forfeit'?{method:'forfeit' as const}:undefined,
          legs:decision.kind==='score'?teamLegs(decision.teamLegs,
            byRegistration.get(resolveKnockoutSlot(match.slotOne,plan.matches)?.registrationId??''),
            byRegistration.get(resolveKnockoutSlot(match.slotTwo,plan.matches)?.registrationId??'')):undefined,
        }:undefined;
        return {matchId:match.id,stage:match.stage,round:match.round,scheduledAt:match.scheduledAt,slots:[toSlot(match.slotOne),toSlot(match.slotTwo)],
          status:result?'completed':'scheduled',result};
      });
      if(sections.knockoutResults) doc.podium=knockoutRankings(plan).filter(row=>row.placement<=4)
        .map(row=>({placement:row.placement,entrants:row.entrants.flatMap(entrant=>short(byRegistration.get(entrant.registrationId))??[])}))
        .filter(row=>row.entrants.length>0);
      doc.bracket={tournamentId:id,sourceRevision:revision,entrantCount:plan.entrantCount,mainRoundSize:plan.mainRoundSize,
        preliminaryCount:plan.preliminaryCount,byeCount:plan.byeCount,
        matches:doc.knockoutMatches.map(match=>({...match,round:match.round!}))};
    }
  }
  return doc;
}
