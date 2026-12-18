import { publicPublicationIds, publicationPage } from '../src/publishedTournament.ts';

Deno.test('publication links are joined by exact public tournament ID', () => {
  const first = '91000000-0000-4000-8000-000000000001';
  const second = '91000000-0000-4000-8000-000000000002';
  const legacy = '91000000-0000-4000-8000-000000000003';
  const ids = publicPublicationIds([{id:first,title:'same'}, {id:second,title:'same'}, {id:first}, null, {id:'invalid'}, {title:'same'}]);
  if (ids.size !== 2 || !ids.has(first) || !ids.has(second) || ids.has(legacy)) throw Error('incorrect public IDs');
  if (publicationPage(first) !== '/tournament-publication?id='+first) throw Error('incorrect event link');
  if (publicPublicationIds([]).size || publicPublicationIds({error:'not available'}).size) throw Error('non-public data must not produce links');
});
