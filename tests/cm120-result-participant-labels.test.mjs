import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import React from 'react';
import { renderToStaticMarkup } from 'react-dom/server';
import ts from 'typescript';

const source=await readFile(new URL('../src/AdaptiveTournamentAdmin.tsx',import.meta.url),'utf8');
const parsed=ts.createSourceFile('AdaptiveTournamentAdmin.tsx',source,ts.ScriptTarget.Latest,true,ts.ScriptKind.TSX);
const declaration=name=>{
  const node=parsed.statements.find(n=>ts.isFunctionDeclaration(n)&&n.name?.text===name);
  assert.ok(node,'missing function '+name);
  return node.getText(parsed);
};
// Compile the real pure rendering functions without booting auth/network.
const compiled=ts.transpileModule(declaration('resultParticipant')+'\n'+declaration('ResultForm'),{
  compilerOptions:{jsx:ts.JsxEmit.React,target:ts.ScriptTarget.ES2022,module:ts.ModuleKind.None}
}).outputText;
const {resultParticipant,ResultForm}=new Function('React',compiled+'\nreturn {resultParticipant,ResultForm};')(React);
const first=resultParticipant('نمونه الف','test_A'),second=resultParticipant('Sample B','test_B');
const props={submit:async()=>{},busy:false,action:'knockout-result',matchId:'R16-1',revision:0,stageRevision:2,scores:[null,null],participants:[first,second],scoreTiebreak:true,noShow:'forfeit'};

test('named score inputs and both no-show options retain slot order',()=>{
  const html=renderToStaticMarkup(React.createElement(ResultForm,props));
  assert.match(html, /<label><span>امتیاز <bdi>نمونه الف · test_A<\/bdi><\/span><input[^>]*name="one"/);
  assert.match(html, /<label><span>امتیاز <bdi>Sample B · test_B<\/bdi><\/span><input[^>]*name="two"/);
  assert.match(html, /<option value="forfeit-one">عدم حضور Sample B · test_B<\/option>/);
  assert.match(html, /<option value="forfeit-two">عدم حضور نمونه الف · test_A<\/option>/);
  assert.match(html, /<bdi>نمونه الف · test_A<\/bdi><\/span><input[^>]*name="tie-one"/);
  assert.match(html, /<bdi>Sample B · test_B<\/bdi><\/span><input[^>]*name="tie-two"/);
  assert.equal(resultParticipant('Same','Same'),'Same');
  assert.equal(resultParticipant(null,'OnlyID'),'OnlyID');
});

test('named participant labels bind to the exact authoritative group and knockout side',()=>{
  assert.match(source,/participants=\{\[groupResultParticipant\(match\.player_one_id\),groupResultParticipant\(match\.player_two_id\)\]\}/);
  assert.match(source,/const a=resolveKnockoutSlot\(match\.slotOne,plan\.matches\),b=resolveKnockoutSlot\(match\.slotTwo,plan\.matches\)/);
  assert.match(source,/participants=\{\[resultParticipant\(a\?\.displayName,a\?\.platoId\),resultParticipant\(b\?\.displayName,b\?\.platoId\)\]\}/);
  assert.match(source,/disabled=\{!a\|\|!b\}/);
});

test('score and forfeit commands still preserve slot one/two and revision',()=>{
  let commands=[];
  const original=globalThis.FormData;
  try {
    globalThis.FormData=class {constructor(values){this.values=values;}get(k){return this.values[k]??null;}};
    const send=(mode,values={})=>ResultForm({...props,submit:async command=>{commands.push(command)}}).props.onSubmit({preventDefault(){},currentTarget:{mode,reason:'',...values}});
    send('score',{one:'3',two:'1','tie-one':'','tie-two':''});
    send('forfeit-one');
    send('forfeit-two');
    assert.deepEqual(commands.map(c=>c.decision),[{kind:'score',scores:[3,1]},{kind:'forfeit',winner:0},{kind:'forfeit',winner:1}]);
    assert.ok(commands.every(c=>c.matchId==='R16-1'&&c.expectedRevision===2));
  } finally {globalThis.FormData=original;}
});
