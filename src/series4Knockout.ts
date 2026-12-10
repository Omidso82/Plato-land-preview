export type Series4Qualifier = {
  plato_id: string;
  group: string;
  rank: number;
  points: number;
  diff: number;
  setsFor: number;
};

export type Series4Playoff = {
  player_a: string;
  player_b: string;
  score_a: number;
  score_b: number;
  group_versions: Record<string,number>;
};

export class Series4PlayoffRequired extends Error {
  constructor(public players:[Series4Qualifier,Series4Qualifier]) {
    super('رتبه هشتم و نهم نفرات سوم برابر است. نتیجه پلی‌آف را ثبت کن.');
  }
}

export const series4KnockoutStages:Record<string,string>={
  R32:'یک‌شانزدهم نهایی',R16:'یک‌هشتم نهایی',R8:'یک‌چهارم نهایی',
  R4:'نیمه‌نهایی',R2:'فینال',THIRD:'رده‌بندی',
};

export type Series4Slot={plato_id:string;group:string;rank:number;label:string};
export type Series4SlotBracket={firstRound:Array<{id:string;a:Series4Slot;b:Series4Slot}>;laterRounds:Array<Array<{id:string;fromA:string;fromB:string}>>};

/** Creates the immutable 16-slot path before group results exist. */
export function buildSeries4SlotBracket(randomBytes:(array:Uint32Array)=>Uint32Array=(a)=>crypto.getRandomValues(a)):Series4SlotBracket {
  const slots:Series4Slot[]='ABCDEFGH'.split('').flatMap(group=>[1,2].map(rank=>({
    plato_id:`${group}${rank}`,group,rank,label:`نفر ${rank} گروه ${group}`,
  })));
  const rand=(max:number)=>{
    if(!Number.isSafeInteger(max)||max<1)throw new Error('محدوده تصادفی معتبر نیست.');
    const ceiling=Math.floor(0x100000000/max)*max;
    for(let attempt=0;attempt<128;attempt++){
      const value=new Uint32Array(1);
      const bytes=randomBytes(value);
      if(!(bytes instanceof Uint32Array)||bytes.length<1)throw new Error('مولد تصادفی معتبر نیست.');
      if(bytes[0]<ceiling)return bytes[0]%max;
    }
    throw new Error('مولد تصادفی پاسخ معتبر نداد.');
  };
  const shuffle=<T,>(items:T[])=>{
    const result=[...items];
    for(let i=result.length-1;i>0;i--){const j=rand(i+1);[result[i],result[j]]=[result[j],result[i]];}
    return result;
  };
  const pairs:Array<[Series4Slot,Series4Slot]>=[];
  const pair=(remaining:Series4Slot[]):boolean=>{
    if(!remaining.length)return true;
    const a=remaining[0];
    for(const b of shuffle(remaining.slice(1).filter(slot=>slot.group!==a.group))){
      const next=remaining.filter(slot=>slot!==a&&slot!==b);
      pairs.push([a,b]);
      if(pair(next))return true;
      pairs.pop();
    }
    return false;
  };
  if(!pair(shuffle(slots)))throw new Error('ساخت قرعه بدون رویارویی هم‌گروهی‌ها ممکن نیست.');
  const firstRound=pairs.map(([a,b],index)=>({id:`R16-${index+1}`,a,b}));
  const laterRounds:Array<Array<{id:string;fromA:string;fromB:string}>>=[];
  let previous=firstRound.map(match=>match.id),roundSize=8;
  while(previous.length>1){
    const next=Array.from({length:previous.length/2},(_,index)=>({id:`R${roundSize}-${index+1}`,fromA:previous[index*2],fromB:previous[index*2+1]}));
    laterRounds.push(next);previous=next.map(match=>match.id);roundSize/=2;
  }
  return {firstRound,laterRounds};
}

export function selectSeries4Qualifiers(
  groups: Series4Qualifier[][],
  playoff?:Series4Playoff|null,
): Series4Qualifier[] {
  if (![8,12].includes(groups.length) || groups.some(group=>group.length!==4)) {
    throw new Error('تعداد گروه‌ها یا بازیکنان کامل نیست.');
  }
  const places = groups.length===12 ? 3 : 2;
  const direct = groups.flatMap(group=>{
    if (group.slice(0,places).some((player,index)=>player.rank!==index+1 || player.rank===group[index+1]?.rank)) {
      throw new Error('رتبه‌های صعود در گروه '+group[0].group+' هنوز قطعی نیستند.');
    }
    return group.slice(0,2);
  });
  if (places===2) return direct;
  const compare = (a:Series4Qualifier,b:Series4Qualifier) => b.points-a.points || b.diff-a.diff || b.setsFor-a.setsFor;
  const thirds=groups.map(group=>group[2]).sort(compare);
  if(compare(thirds[7],thirds[8])===0) {
    const [a,b]=[thirds[7],thirds[8]];
    if(compare(thirds[6],a)===0||compare(b,thirds[9])===0)
      throw new Error('بیش از دو نفر در مرز صعود هم‌رتبه‌اند. صعود تا تعیین تکلیف متوقف است.');
    if(!playoff||!([playoff.player_a,playoff.player_b].includes(a.plato_id)
      &&[playoff.player_a,playoff.player_b].includes(b.plato_id)))throw new Series4PlayoffRequired([a,b]);
    const winner=playoff.score_a>playoff.score_b?playoff.player_a:playoff.player_b;
    return [...direct,...thirds.slice(0,7),winner===a.plato_id?a:b];
  }
  return [...direct,...thirds.slice(0,8)];
}

export function buildSeries4Knockout(qualifiers: Series4Qualifier[]) {
  if (![16,32].includes(qualifiers.length) || new Set(qualifiers.map(player=>player.plato_id.toLowerCase())).size!==qualifiers.length) {
    throw new Error('فهرست صعودکنندگان معتبر نیست.');
  }
  const shuffled=[...qualifiers];
  const random=new Uint32Array(1);
  for(let index=shuffled.length-1;index>0;index--) {
    crypto.getRandomValues(random);
    const other=Math.floor(random[0]/0x100000000*(index+1));
    [shuffled[index],shuffled[other]]=[shuffled[other],shuffled[index]];
  }
  const pool=new Map<string,Series4Qualifier[]>();
  const thirds=shuffled.filter(player=>player.rank===3);
  for(const player of shuffled.filter(player=>player.rank!==3)) {
    if(!pool.has(player.group)) pool.set(player.group,[]);
    pool.get(player.group)!.push(player);
  }
  if([...pool.values()].some(group=>group.length>qualifiers.length/2)) throw new Error('قرعه بدون برخورد هم‌گروهی‌ها ممکن نیست.');
  const remainingGroups=()=>[...pool.values()].sort((left,right)=>right.length-left.length);
  const pairs=thirds.map(a=>{
    const opponents=remainingGroups().find(group=>group.length && group[0].group!==a.group);
    if(!opponents) throw new Error('برای نفر سوم حریف معتبر پیدا نشد.');
    return {a,b:opponents.shift()!};
  });
  while(pairs.length<qualifiers.length/2) {
    const [a,b]=remainingGroups();
    if(!a?.length || !b?.length) throw new Error('قرعه بدون برخورد هم‌گروهی‌ها ممکن نیست.');
    pairs.push({a:a.shift()!,b:b.shift()!});
  }
  for(let index=pairs.length-1;index>0;index--) {
    crypto.getRandomValues(random);
    const other=Math.floor(random[0]/0x100000000*(index+1));
    [pairs[index],pairs[other]]=[pairs[other],pairs[index]];
  }
  const firstRound=pairs.map((pair,index)=>({...pair,id:'R'+qualifiers.length+'-'+(index+1)}));
  const laterRounds=[];
  let previous=firstRound.map(match=>match.id);
  while(previous.length>1) {
    const matches=Array.from({length:previous.length/2},(_,index)=>({
      id:'R'+previous.length+'-'+(index+1),
      fromA:previous[2*index],fromB:previous[2*index+1],
    }));
    laterRounds.push(matches);
    previous=matches.map(match=>match.id);
  }
  const semifinals=laterRounds.at(-2)!;
  return {firstRound,laterRounds,thirdPlace:{id:'THIRD-1',fromA:semifinals[0].id,fromB:semifinals[1].id}};
}

export function resolveSeries4Matches(
  bracket: Pick<ReturnType<typeof buildSeries4Knockout>, 'laterRounds' | 'thirdPlace'> & {
    firstRound: Array<{id:string; a:Pick<Series4Qualifier, 'plato_id'>; b:Pick<Series4Qualifier, 'plato_id'>}>;
  },
  scores:Array<{match_id:string;score_a:number;score_b:number}>,
) {
  const byId=new Map(scores.map(score=>[score.match_id,score]));
  const players=new Map<string,[string|undefined,string|undefined]>();
  for(const match of bracket.firstRound)players.set(match.id,[match.a.plato_id,match.b.plato_id]);
  function advance(id:string,loser=false) {
    const score=byId.get(id);
    return score?players.get(id)?.[(score.score_a>score.score_b)!==loser?0:1]:undefined;
  }
  for(const round of bracket.laterRounds) {
    for(const match of round)players.set(match.id,[advance(match.fromA),advance(match.fromB)]);
  }
  const third=bracket.thirdPlace;
  players.set(third.id,[advance(third.fromA,true),advance(third.fromB,true)]);
  return {players,byId};
}
