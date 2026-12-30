export type ScannerIdentity = { plato_id: string; member_status: string; identity_status: string };
export type IdentityWarning = { observed: string; suggestions: string[] };
const normalize = (id: string) => id.trim().replace(/^@/, '').toLowerCase();
const valid = (id: string) => /^[a-z0-9_]+$/.test(id) && /[a-z0-9]/.test(id);
function oneEdit(a: string, b: string): boolean {
  if (Math.abs(a.length-b.length)>1 || a===b) return false;
  if (a.length>b.length) [a,b]=[b,a];
  let i=0,j=0,edits=0;
  while(i<a.length&&j<b.length){
    if(a[i]===b[j]){i++;j++;continue;}
    if(++edits>1)return false;
    if(a.length===b.length)i++;
    j++;
  }
  return edits+(b.length-j)===1;
}
/** Advisory only: never normalize/replace the ID persisted by scanner review. */
export function scannerIdentityWarnings(draft: string, records: readonly ScannerIdentity[]): IdentityWarning[] {
  const members=new Map<string,ScannerIdentity>();
  for(const record of records){
    if(typeof record.plato_id!=='string'||record.identity_status!=='verified')continue;
    const id=normalize(record.plato_id);
    if(valid(id))members.set(id,record);
  }
  const seen=new Set<string>();
  const warnings: IdentityWarning[]=[];
  for(const token of draft.split(/\s+/)){
    const id=normalize(token);
    if(!valid(id)||seen.has(id)||members.has(id))continue;
    seen.add(id);
    const bare=id.replace(/_/g,'');
    const suggestions=[...members].filter(([candidate,record])=>record.member_status==='active'&&(
      (bare.length>=2&&bare===candidate.replace(/_/g,''))||
      (id.length>=4&&candidate.length>=4&&oneEdit(id,candidate))
    )).map(([,record])=>record.plato_id).sort((a,b)=>a.localeCompare(b));
    if(suggestions.length)warnings.push({observed:token,suggestions});
  }
  return warnings;
}
