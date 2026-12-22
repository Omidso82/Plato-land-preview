import { publicPublicationIds, publicationPage, publicCompletedPublicationIds, publicDirectoryDisplayState, publicPublicationInArchive } from '../src/publishedTournament.ts';

Deno.test('publication links are joined by exact public tournament ID', () => {
  const first = '91000000-0000-4000-8000-000000000001';
  const second = '91000000-0000-4000-8000-000000000002';
  const legacy = '91000000-0000-4000-8000-000000000003';
  const ids = publicPublicationIds([{id:first,title:'same'}, {id:second,title:'same'}, {id:first}, null, {id:'invalid'}, {title:'same'}]);
  if (ids.size !== 2 || !ids.has(first) || !ids.has(second) || ids.has(legacy)) throw Error('incorrect public IDs');
  if (publicationPage(first) !== '/tournament-publication?id='+first) throw Error('incorrect event link');
  if (publicPublicationIds([]).size || publicPublicationIds({error:'not available'}).size) throw Error('non-public data must not produce links');
});

Deno.test('CM128 public completion changes only the matching active listing', () => {
  const complete='91000000-0000-4000-8000-000000000001', ongoing='91000000-0000-4000-8000-000000000002';
  const ids = publicCompletedPublicationIds([{id:complete,status:'completed',archived:false},{id:ongoing,status:'ongoing'},{id:'invalid',status:'completed'},null]);
  if(ids.size!==1||!ids.has(complete)||ids.has(ongoing))throw Error('wrong public completion IDs');
  if(publicDirectoryDisplayState('active',complete,ids)!=='archive'||publicDirectoryDisplayState('active',ongoing,ids)!=='active')throw Error('wrong directory status');
  if(publicDirectoryDisplayState('registration',complete,ids)!=='registration'||publicDirectoryDisplayState('cancelled',complete,ids)!=='cancelled'||publicDirectoryDisplayState('active',undefined,ids)!=='active')throw Error('unrelated state changed');
  if(publicDirectoryDisplayState('active',complete,new Set())!=='active')throw Error('correction did not restore active status');
  if(!publicPublicationInArchive({status:'completed',archived:false})||publicPublicationInArchive({status:'ongoing',archived:false}))throw Error('public archive grouping');
});
