import test from 'node:test';
import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import React from 'react';
import {renderToStaticMarkup} from 'react-dom/server';
import ts from 'typescript';
const navigationSource=await readFile(new URL('../src/engineNavigation.ts',import.meta.url),'utf8');
const navigationCompiled=ts.transpileModule(navigationSource,{compilerOptions:{target:ts.ScriptTarget.ES2022,module:ts.ModuleKind.CommonJS}}).outputText;
const n=new Function('exports',navigationCompiled+'\nreturn exports;')({});

const id='91000000-0000-4000-8000-000000000001';
const other='91000000-0000-4000-8000-000000000002';
const ids=new Set([id]);
const href='/?tournament='+id;
const entry={id:'tournament-'+id,knockoutId:id,href,title:'Example event',game:'Domino'};
const source=await readFile(new URL('../src/PublicTournamentDirectory.tsx',import.meta.url),'utf8');
const parsed=ts.createSourceFile('PublicTournamentDirectory.tsx',source,ts.ScriptTarget.Latest,true,ts.ScriptKind.TSX);
const labels=parsed.statements.find(s=>ts.isVariableStatement(s)&&s.declarationList.declarations.some(d=>d.name.getText(parsed)==='statusLabels'));
const cards=parsed.statements.find(s=>ts.isFunctionDeclaration(s)&&s.name?.text==='TournamentCards');
assert.ok(labels&&cards);
const compiled=ts.transpileModule(labels.getText(parsed)+'\n'+cards.getText(parsed),{compilerOptions:{jsx:ts.JsxEmit.React,target:ts.ScriptTarget.ES2022,module:ts.ModuleKind.None}}).outputText;
const TournamentCards=new Function('React','directoryTournamentLink','persianDisplayText',compiled+'\nreturn TournamentCards;')(React,n.directoryTournamentLink,x=>x);
const render=(state,view='active',knockoutId=id,link=href)=>renderToStaticMarkup(React.createElement(TournamentCards,{entries:[{...entry,state,knockoutId,href:link}],publicationIds:ids,view}));
const links=html=>[...html.matchAll(/<a\b[^>]*href="([^"]+)"/g)].map(m=>m[1].replaceAll('&amp;','&'));

test('a card always has exactly one action; open registration never links to publication',()=>{
 for(const [state,view] of [['registration','active'],['upcoming','upcoming'],['published','active'],['active','active'],['archive','archive'],['cancelled','archive']]){
  const html=render(state,view);
  assert.equal(links(html).length,1,state);
  assert.doesNotMatch(html,/برنامه و نتایج/);
  const target=links(html)[0];
  if(state==='registration'||state==='upcoming')assert.equal(target,n.engineExperienceLink(href,view));
  else assert.equal(target,n.directoryPublicationLink(id,view));
 }
 assert.match(render('registration'),/>ثبت‌نام<\/a>/);
 assert.match(render('published'),/ثبت‌نام بسته/);
 assert.match(render('active'),/>مشاهدهٔ مسابقه<\/a>/);
});
test('unpublished and legacy events retain their own safe destinations',()=>{
 assert.deepEqual(links(render('active','active',other,'/?tournament='+other)),[n.engineExperienceLink('/?tournament='+other,'active')]);
 assert.deepEqual(links(render('archive','archive',null,'/series4-archive/')),['/series4-archive/']);
 assert.equal(n.directoryTournamentLink(href,id,'active','active',new Set()),n.engineExperienceLink(href,'active'));
});
test('old registration URLs resolve only an exact publicly published event and retain allowed parent',()=>{
 assert.equal(n.experiencePublicationLink(id,'directory-active',null,ids),n.directoryPublicationLink(id,'active'));
 assert.equal(n.experiencePublicationLink(id,'publication-detail','telegram',ids),n.enginePublicationLink(id,'telegram'));
 assert.equal(n.experiencePublicationLink(id,'https://evil.invalid',null,ids),n.enginePublicationLink(id));
 assert.equal(n.experiencePublicationLink(other,'directory-active',null,ids),'');
 assert.equal(n.experiencePublicationLink('invalid',null,null,ids),'');
});
test('lifecycle transitions distinguish registration, closing, active and archive',()=>{
 const now=100;
 const state=(status,open,starts=0,ends=200,begin=300)=>n.tournamentLifecycleState(status,open,starts,ends,begin,now);
 assert.equal(state('published',true),'registration');
 assert.equal(state('published',false),'published');
 assert.equal(state('published',true,0,100),'published');
 assert.equal(state('published',true,101),'upcoming');
 assert.equal(state('published',false,101),'upcoming');
 assert.equal(state('ongoing',false),'active');
 assert.equal(state('completed',false),'archive');
 assert.equal(state('cancelled',false),'cancelled');
});
test('closed detail follows public index and publication places schedule ahead of full roster and info',async()=>{
 const experience=await readFile(new URL('../src/PublicTournamentExperience.tsx',import.meta.url),'utf8');
 assert.match(experience,/data\.registration_available\|\|data\.registration_upcoming/);
 assert.match(experience,/experiencePublicationLink\(tournamentId,params\.get\('from'\),params\.get\('publicationFrom'\),ids\)/);
 assert.match(experience,/window\.location\.replace\(href\)/);
 assert.match(experience,/برنامه، قرعه‌کشی و نتایج پس از انتشار رسمی/);
 const publication=await readFile(new URL('../src/TournamentPublicationPage.tsx',import.meta.url),'utf8');
 assert.ok(publication.indexOf('{detail.bracket&&<PublicKnockoutDiagram')<publication.indexOf('{detail.roster?.length>0'));
 assert.ok(publication.indexOf('{detail.knockoutMatches?.length>0')<publication.indexOf('{!showDetailsFirst&&eventDetails}'));
 assert.match(publication,/showDetailsFirst=!hasPublishedSchedule\|\|experience\?\.registration_available===true/);
});
