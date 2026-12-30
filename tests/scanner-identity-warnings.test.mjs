import test from 'node:test';
import assert from 'node:assert/strict';
import { scannerIdentityWarnings } from '../src/plato-id-scanner-identity-warnings.ts';
const member=(plato_id,member_status='active',identity_status='verified')=>({plato_id,member_status,identity_status});
test('missing underscore is advisory; input stays unchanged',()=>{
 const draft='@Ab_c2\n@Exact';
 const before=draft;
 assert.deepEqual(scannerIdentityWarnings(draft,[member('Ab__c2'),member('Exact')]),[{observed:'@Ab_c2',suggestions:['Ab__c2']}]);
 assert.equal(draft,before);
});
test('case-insensitive exact match takes precedence over similarity',()=>{
 assert.deepEqual(scannerIdentityWarnings('@AB_C2',[member('Ab_c2'),member('Ab__c2')]),[]);
});
test('multiple possible identities are shown separately, never auto merged',()=>{
 const out=scannerIdentityWarnings('@ab_c2',[member('a_bc2'),member('ab__c2')]);
 assert.deepEqual(new Set(out[0].suggestions),new Set(['a_bc2','ab__c2']));
});
test('unknown, short, inactive and unverified IDs do not get false suggestions',()=>{
 assert.deepEqual(scannerIdentityWarnings('@x\n@unrelated\n@abc1\n@xyz1',[member('y'),member('abc2','inactive'),member('xyz2','active','unverified')]),[]);
});
test('one edit supports substitution, insertion and deletion; two changes ignored',()=>{
 const out=scannerIdentityWarnings('@rabc\n@rabbc\n@rbc\n@zzzz',[member('rabd'),member('rabcx'),member('rabbbc')]);
 assert.ok(out.find(row=>row.observed==='@rabc')?.suggestions.includes('rabd'));
 assert.ok(out.find(row=>row.observed==='@rabbc')?.suggestions.includes('rabbbc'));
 assert.ok(!out.some(row=>row.observed==='@zzzz'));
});
test('duplicate tokens are only warned once; invalid IDs ignored',()=>{
 assert.equal(scannerIdentityWarnings('@ab_c2 @AB_C2 @___ @bad-id',[member('ab__c2')]).length,1);
});
