import {normalizeScannerClubId,scannerClubArchive,scannerClubMessage,parseScannerClubMessage} from "../../supabase/functions/_shared/scanner-club-forward.ts";
const eq=(a:unknown,b:unknown)=>{if(JSON.stringify(a)!==JSON.stringify(b))throw Error("unexpected result "+JSON.stringify(a));};
Deno.test("canonical scanner aliases and reject malformed IDs",()=>{
eq(normalizeScannerClubId(" @OMD82 "),"omd82");eq(normalizeScannerClubId("@@omd82"),null);eq(normalizeScannerClubId("x y"),null);eq(normalizeScannerClubId(""),null);
});
const day={date_key:"2026-12-21",scan_count:1,reviewed_images:1,ids:["@OMD82","omd82","Player2"]};
Deno.test("owner-only completed full single day, distinct aliases",()=>{
const archive=scannerClubArchive([day],true,"2026-12-21..2026-12-21","2026-12-22");
eq(archive,{archive_date:"1405-09-30",plato_ids:["omd82","player2"]});
eq(scannerClubArchive([day],true,"2026-12-21..2026-12-21","2026-12-21"),null);
eq(scannerClubArchive([day],false,"2026-12-21..2026-12-21","2026-12-22"),null);
eq(scannerClubArchive([{...day,scan_count:2}],true,"2026-12-21..2026-12-21","2026-12-22"),null);
eq(scannerClubArchive([day,day],true,"2026-12-21..2026-12-21","2026-12-22"),null);
});
Deno.test("receipt is strict; legacy and malformed messages are not scanner receipts",()=>{
const id="00000000-0000-4000-8000-000000000001";
const message=scannerClubMessage({archive_date:"1405-09-30",plato_ids:["omd82"]},id);
eq(parseScannerClubMessage(message),{archive_date:"1405-09-30",declared_count:1,report_version_id:id});
eq(parseScannerClubMessage(message+"\nextra"),null);eq(parseScannerClubMessage("بایگانی 1405-09-30 (1 نفر):\nomd82"),null);
});
