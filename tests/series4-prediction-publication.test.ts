import test from 'node:test';
import assert from 'node:assert/strict';
import {series4PublicationGate} from '../src/series4PredictionPublication.ts';

test('closed responses on a published campaign transition atomically to closed',()=>{
 assert.deepEqual(series4PublicationGate('published',false),{ok:true,status:'closed'});
});

test('already closed campaign remains closed when publishing or updating a result',()=>{
 assert.deepEqual(series4PublicationGate('closed',false),{ok:true,status:'closed'});
});

test('a reopened campaign cannot publish a final result',()=>{
 assert.deepEqual(series4PublicationGate('published',true),{ok:false,reason:'responses_open'});
 assert.deepEqual(series4PublicationGate('closed',true),{ok:false,reason:'responses_open'});
});

test('draft and archived campaigns cannot publish a final result',()=>{
 assert.deepEqual(series4PublicationGate('draft',false),{ok:false,reason:'invalid_status'});
 assert.deepEqual(series4PublicationGate('archived',false),{ok:false,reason:'invalid_status'});
});

test('unknown statuses fail closed',()=>{
 assert.deepEqual(series4PublicationGate('unexpected',false),{ok:false,reason:'invalid_status'});
});
