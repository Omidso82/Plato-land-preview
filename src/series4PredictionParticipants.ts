type Series4Score={match_id:string;score_a:number;score_b:number};
type Series4PredictionBracket={firstRound:Array<{id:string;a:{plato_id:string};b:{plato_id:string}}>;laterRounds:Array<Array<{id:string;fromA:string;fromB:string}>>;thirdPlace:{id:string;fromA:string;fromB:string};resolvedSlots?:Record<string,unknown>};
export type Series4PredictionParticipants=[string|null,string|null];

/** Resolve only official, completed bracket slots. Unresolved group-slot tokens stay unavailable. */
export function resolveSeries4PredictionParticipants(bracket:Series4PredictionBracket,scores:Series4Score[]):Map<string,Series4PredictionParticipants>{
 const byId=new Map(scores.map(score=>[score.match_id,score]));
 const raw=new Map<string,[string|undefined,string|undefined]>();
 for(const match of bracket.firstRound)raw.set(match.id,[match.a.plato_id,match.b.plato_id]);
 const advance=(id:string,loser=false)=>{
  const score=byId.get(id),pair=raw.get(id);
  return score&&pair?pair[(score.score_a>score.score_b)!==loser?0:1]:undefined;
 };
 for(const round of bracket.laterRounds)for(const match of round)raw.set(match.id,[advance(match.fromA),advance(match.fromB)]);
 raw.set(bracket.thirdPlace.id,[advance(bracket.thirdPlace.fromA,true),advance(bracket.thirdPlace.fromB,true)]);
 const slots=bracket.resolvedSlots||{};
 const participant=(value:string|undefined):string|null=>{
  if(!value)return null;
  const resolved=slots[value];
  if(typeof resolved==='string'&&resolved.trim()&&!/^[A-L][1-3]$/i.test(resolved.trim()))return resolved.trim();
  if(/^[A-L][1-3]$/i.test(value.trim()))return null;
  return value.trim();
 };
 return new Map([...raw].map(([id,pair])=>[id,[participant(pair[0]),participant(pair[1])] as Series4PredictionParticipants]));
}

/** Use the current real IDs for new campaigns and recognize old campaigns saved with slot tokens. */
export function series4ExactScoringParticipants(
 actual:[string,string],
 configured:[string,string],
 slotAliasToCurrentId:Map<string,string>,
):[string,string]{
 const normalized=(value:string)=>value.trim().toLowerCase();
 const samePair=(pair:[string,string])=>pair.every(value=>configured.some(option=>normalized(option)===normalized(value)))
  &&configured.every(option=>pair.some(value=>normalized(option)===normalized(value)));
 if(samePair(actual))return actual;
 const legacy=actual.map(id=>{
  for(const [slot,current] of slotAliasToCurrentId)if(normalized(current)===normalized(id)&&configured.some(option=>normalized(option)===normalized(slot)))return slot;
  return '';
 }) as [string,string];
 return legacy.every(Boolean)&&samePair(legacy)?legacy:actual;
}

export function series4PredictionParticipantId(value:string,slotAliasToCurrentId:Map<string,string>):string{
 const normalized=value.trim().toLowerCase();
 return slotAliasToCurrentId.get(normalized)||value.trim();
}
