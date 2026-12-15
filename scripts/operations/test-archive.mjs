import assert from 'node:assert/strict';import {generateKeyPairSync,createPrivateKey} from 'node:crypto';import {Readable} from 'node:stream';import fs from 'node:fs/promises';import os from 'node:os';import path from 'node:path';
import {encryptArchive,decryptArchive} from './archive.mjs';import {monitor} from './monitor.mjs';
const dir=await fs.mkdtemp(path.join(os.tmpdir(),'retalivo-envelope-test-'));
try{
 const {publicKey,privateKey}=generateKeyPairSync('rsa',{modulusLength:3072,publicKeyEncoding:{type:'spki',format:'pem'},privateKeyEncoding:{type:'pkcs8',format:'pem'}});
 const input=Buffer.from('PGDMP-SYNTHETIC-FINANCIAL-RECORDS'),encrypted=path.join(dir,'backup'),decrypted=path.join(dir,'plain');
 await assert.rejects(encryptArchive(Readable.from([input]),path.join(dir,'private-recipient'),privateKey),/public recipient/);
 await encryptArchive(Readable.from([input]),encrypted,publicKey);assert.ok(!(await fs.readFile(encrypted)).includes(input));
 await decryptArchive(encrypted,decrypted,privateKey);assert.deepEqual(await fs.readFile(decrypted),input);
 const protectedIdentity=createPrivateKey(privateKey).export({type:'pkcs8',format:'pem',cipher:'aes-256-cbc',passphrase:'synthetic-test-only'});
 await decryptArchive(encrypted,path.join(dir,'protected'),protectedIdentity,'synthetic-test-only');
 await assert.rejects(decryptArchive(encrypted,path.join(dir,'bad-passphrase'),protectedIdentity,'wrong'));
 const original=await fs.readFile(decrypted);await assert.rejects(decryptArchive(encrypted,decrypted,privateKey));assert.deepEqual(await fs.readFile(decrypted),original);
 const tampered=await fs.readFile(encrypted);tampered[tampered.length-18]^=1;await fs.writeFile(encrypted,tampered);
 await assert.rejects(decryptArchive(encrypted,path.join(dir,'tampered'),privateKey));await assert.rejects(fs.access(path.join(dir,'tampered')));
 const wrong=generateKeyPairSync('rsa',{modulusLength:3072,privateKeyEncoding:{type:'pkcs8',format:'pem'},publicKeyEncoding:{type:'spki',format:'pem'}}).privateKey;
 await assert.rejects(decryptArchive(encrypted,path.join(dir,'wrong'),wrong));
 const fake=async url=>new Response(JSON.stringify({status:'ok'}),{status:String(url).includes('/api/account')?401:200,headers:{'Cache-Control':'private, no-store'}});
 assert.equal((await monitor('https://example.invalid',fake)).checks,3);
 await assert.rejects(monitor('https://example.invalid',async()=>new Response('{}',{status:503})),/unexpected HTTP/);
 await assert.rejects(monitor('https://user:secret@example.invalid',fake),/credentials/);
 console.log('PASS authenticated encryption round-trip, tamper/wrong-key rejection, plaintext cleanup and monitor success/failure');
}finally{await fs.rm(dir,{recursive:true,force:true});}
