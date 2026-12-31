import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {adminCards,adminCardGroups,ownerSections,managerSections,adminRole,canOpenAdminSection,cardForSection} from '../../src/adminCardRoutes.ts';
test('R26-MAP-01: 15 unique cards, 7/4/4 groups and unique internal routes',()=>{
 assert.deepEqual(adminCardGroups.map(g=>g.cards.length),[7,4,4]);
 assert.equal(adminCards.length,15);
 assert.equal(new Set(adminCards.map(c=>c.id)).size,15);
 assert.equal(new Set(ownerSections).size,ownerSections.length);
 for(const card of adminCards){assert.equal(cardForSection(card.id)?.id,card.id);assert.ok(canOpenAdminSection('owner',card.id));}
});
test('R26-ROLE-01: deny unknown, signed-out, loading and manager owner routes',()=>{
 assert.equal(adminRole(true,true,'مالک کل'),'denied');
 assert.equal(adminRole(false,false,'مالک کل'),'denied');
 assert.equal(adminRole(true,false,'مالک کل'),'owner');
 assert.equal(adminRole(true,false,'مدیر مسابقات'),'manager');
 for(const section of ownerSections){
  assert.equal(canOpenAdminSection('manager',section),managerSections.includes(section));
  assert.equal(canOpenAdminSection('denied',section),false);
 }
 assert.equal(canOpenAdminSection('owner','unknown'),false);
});
test('R26-LEGACY-03: existing temporary and direct routes retained',()=>{
 assert.ok(canOpenAdminSection('owner','temporary'));
 for(const section of ['requests','schedule','results','managers','exports','workspace','help','bulk','maintenance'])assert.ok(ownerSections.includes(section));
});
test('R26-LAZY-02: no prior mounted-section cache; legacy selection is conditional',()=>{
 const app=readFileSync(new URL('../../src/App.tsx',import.meta.url),'utf8');
 assert.doesNotMatch(app,/visitedAdminSections|visitedCentralAdminCategories/);
 assert.match(app,/centralAdminCategory&&<div data-r26-legacy-category/);
 const legacy=readFileSync(new URL('../../src/Series2SlidesManager.tsx',import.meta.url),'utf8');
 assert.match(legacy,/!allowed && !embedded/);
 assert.match(legacy,/part\('users'\)&&<ScannerOperatorAccess\s*\/>/);
 assert.match(legacy,/part\('tools'\)&&<section/);
 assert.match(legacy,/manageCampaigns=\{!category\}/);
});
