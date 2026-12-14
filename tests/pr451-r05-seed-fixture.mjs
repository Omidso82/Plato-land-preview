import { readFile } from 'node:fs/promises';
import { createClient } from '@supabase/supabase-js';

const url=process.env.SUPABASE_URL;
const key=process.env.SUPABASE_SERVICE_ROLE_KEY;
const fixturePath=process.env.R02_FIXTURE_PATH;
if(!url||!key||!fixturePath) throw new Error('R05 local fixture environment is incomplete');
const fixture=JSON.parse(await readFile(fixturePath,'utf8'));
const admin=createClient(url,key,{auth:{persistSession:false,autoRefreshToken:false}});
const tournament=await admin.from('tournaments').select('platform_settings').eq('id',fixture.manch).single();
if(tournament.error) throw tournament.error;
const updated=await admin.from('tournaments').update({
 title:'R05 TEST ONLY — منچ انفرادی',
 platform_settings:{...tournament.data.platform_settings,progression:'knockout_only'},
 registration_open:true,status:'published',
}).eq('id',fixture.manch);
if(updated.error) throw updated.error;
const seeded=await admin.from('registrations').insert([
 {tournament_id:fixture.manch,player_id:fixture.playerId,status:'approved',registration_type:'individual',is_reserve:false,slot_count:1,display_name:'R05 Synthetic Player One',plato_id:'R05SyntheticOne',rules_text:fixture.rules},
 {tournament_id:fixture.manch,player_id:fixture.rejectId,status:'approved',registration_type:'individual',is_reserve:false,slot_count:1,display_name:'R05 Synthetic Player Two',plato_id:'R05SyntheticTwo',rules_text:fixture.rules},
]);
if(seeded.error) throw seeded.error;
console.log(JSON.stringify({fixture:'local synthetic only',tournamentId:fixture.manch,confirmedPlayers:2,registrationOpen:true}));
