import test from 'node:test';
import assert from 'node:assert/strict';
import {AVATAR_INPUT_MAX,AVATAR_UPLOAD_MAX,validateAvatarInput,sniffAvatarType,avatarHttpError} from '../src/profileAvatarCompression.js';
test('valid aliases, missing/generic MIME and native phone formats preserve 10 MiB cap',()=>{
 for(const [type,name] of [['image/jpg','x.jpg'],['image/pjpeg','x.jpeg'],['application/octet-stream','x.png'],['','x.webp'],['image/heic','x.heic'],['image/heif','x.heif'],['image/avif','x.avif']])assert.doesNotThrow(()=>validateAvatarInput({type,name,size:AVATAR_INPUT_MAX}));
 for(const file of [{type:'image/jpeg',size:AVATAR_INPUT_MAX+1},{type:'image/svg+xml',name:'x.jpg',size:300},{type:'application/pdf',name:'x.jpg',size:200},{type:'',name:'x.svg',size:1},{type:'image/jpeg',size:0}])assert.throws(()=>validateAvatarInput(file));
 assert.equal(AVATAR_UPLOAD_MAX,512000);
});
test('sniff real photo formats, reject disguised SVG and arbitrary bytes',()=>{
 assert.equal(sniffAvatarType(Uint8Array.from([255,216,255])),'image/jpeg');
 assert.equal(sniffAvatarType(Uint8Array.from([137,80,78,71,13,10,26,10])),'image/png');
 assert.equal(sniffAvatarType(Buffer.from('RIFF0000WEBP')),'image/webp');
 const iso=(brand)=>Buffer.concat([Buffer.from([0,0,0,16]),Buffer.from('ftyp'+brand+'0000')]);
 assert.equal(sniffAvatarType(iso('avif')),'image/avif');
 assert.equal(sniffAvatarType(iso('heic')),'image/heic');
 assert.equal(sniffAvatarType(Buffer.from('<svg></svg>')),'');
 assert.equal(sniffAvatarType(Buffer.from('hello')),'');
});
test('rate limit, format, storage and auth errors are distinguishable',()=>{
 assert.equal(new Set([401,413,415,429,507,503].map(avatarHttpError)).size,6);
});
