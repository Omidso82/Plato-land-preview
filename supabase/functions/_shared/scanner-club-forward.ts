// CM109 — manual, owner-forwarded Scanner receipt. No activity is imported here.
type Day={date_key:string;scan_count:number;reviewed_images:number;ids:string[]};
export type ScannerClubArchive={archive_date:string;plato_ids:string[]};
export function normalizeScannerClubId(raw:unknown):string|null {
  if(typeof raw!=="string")return null;
  const id=raw.trim().replace(/^@/,"").toLowerCase();
  if(!id||id.length>128||id.startsWith("@")||/\s|[\u0000-\u001f\u007f]/u.test(id))return null;
  return id;
}
export function scannerClubArchive(days:Day[],isOwner:boolean,periodKey:string,today:string):ScannerClubArchive|null {
  if(!isOwner||days.length!==1)return null;
  const d=days[0];
  if(periodKey!==d.date_key+".."+d.date_key||d.date_key>=today||d.scan_count<1||d.scan_count!==d.reviewed_images||!d.ids.length)return null;
  const normalized=d.ids.map(normalizeScannerClubId);
  if(normalized.some(x=>x===null))return null;
  const date=new Date(d.date_key+"T12:00:00Z");
  if(!Number.isFinite(date.getTime())||date.toISOString().slice(0,10)!==d.date_key)return null;
  const parts=new Intl.DateTimeFormat("en-US-u-ca-persian-nu-latn",{timeZone:"Asia/Tehran",year:"numeric",month:"2-digit",day:"2-digit"}).formatToParts(date);
  const get=(k:string)=>parts.find(x=>x.type===k)?.value??"";
  const archive_date=get("year")+"-"+get("month")+"-"+get("day");
  if(!/^\d{4}-\d{2}-\d{2}$/.test(archive_date))return null;
  return {archive_date,plato_ids:[...new Set(normalized as string[])].sort()};
}
const instruction="این پیام را عیناً به ربات نتایج فوروارد کنید.";
export function scannerClubMessage(archive:ScannerClubArchive,receipt:string):string {
  return `بایگانی ${archive.archive_date} (${archive.plato_ids.length} نفر):\nارجاع اسکنر: ${receipt}\n${instruction}`;
}
export function parseScannerClubMessage(text:unknown):{archive_date:string;declared_count:number;report_version_id:string}|null {
  if(typeof text!=="string")return null;
  const lines=text.replace(/\r\n/g,"\n").trim().split("\n");
  if(lines.length!==3||lines[2]!==instruction)return null;
  const header=lines[0].match(/^بایگانی (\d{4}-\d{2}-\d{2}) \((\d+) نفر\):$/u);
  const receipt=lines[1].match(/^ارجاع اسکنر: ([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})$/);
  if(!header||!receipt)return null;
  const count=Number(header[2]);
  if(!Number.isSafeInteger(count)||count<1)return null;
  return {archive_date:header[1],declared_count:count,report_version_id:receipt[1]};
}
