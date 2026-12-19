// Store owner-entered metadata in the existing tournament record.
export function readTournamentDraftDetails(value: unknown) {
  if(value===undefined)return undefined;
  if(!value||typeof value!=='object'||Array.isArray(value))throw new Error('جزئیات مسابقه معتبر نیست.');
  const raw=value as Record<string,unknown>;
  function str(key:string,max:number){
    const v=raw[key];
    if(v===undefined)return '';
    if(typeof v!=='string'||v.length>max)throw new Error('متن جزئیات مسابقه معتبر نیست.');
    return v.trim();
  }
  function time(key:string):string|null{
    const v=raw[key];
    if(v===undefined||v===null)return null;
    if(typeof v!=='string'||!Number.isFinite(Date.parse(v))||new Date(v).toISOString()!==v)
      throw new Error('زمان‌بندی مسابقه معتبر نیست.');
    return v;
  }
  const registrationStartsAt=time('registrationStartsAt'),registrationEndsAt=time('registrationEndsAt'),startsAt=time('startsAt');
  if((registrationStartsAt&&registrationEndsAt&&registrationStartsAt>=registrationEndsAt)||
     (registrationStartsAt&&startsAt&&registrationStartsAt>=startsAt)||
     (registrationEndsAt&&startsAt&&registrationEndsAt>startsAt))throw new Error('ترتیب زمان ثبت‌نام و شروع مسابقه معتبر نیست.');
  if(raw.requireProfileScreenshot!==undefined&&typeof raw.requireProfileScreenshot!=='boolean')throw new Error('تنظیم مدرک ثبت‌نام معتبر نیست.');
  return {description:str('description',4000),publicRules:str('publicRules',8000),prize:str('prize',2000),
    registrationStartsAt,registrationEndsAt,startsAt,requireProfileScreenshot:raw.requireProfileScreenshot===true};
}
