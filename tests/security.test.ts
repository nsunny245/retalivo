import {test} from 'node:test';
import assert from 'node:assert/strict';
import {boundedJson,securityHeaders} from '../lib/security.ts';
test('production CSP allows only nonce scripts and scoped Supabase connections',()=>{
 const h=securityHeaders('testnonce',true,'https://example.supabase.co');
 const script=h['Content-Security-Policy'].split(';').find(s=>s.includes('script-src'))!;
 assert.ok(script.includes("'nonce-testnonce'")); assert.ok(!script.includes('unsafe-inline'));assert.ok(!script.includes('unsafe-eval'));
 assert.ok(h['Content-Security-Policy'].includes('connect-src \'self\' https://example.supabase.co wss://example.supabase.co'));
 assert.equal(h['X-Frame-Options'],'DENY');assert.ok(h['Strict-Transport-Security']);
 assert.ok(!securityHeaders('n',false)['Content-Security-Policy'].includes('upgrade-insecure-requests'));
});
test('streamed JSON byte boundary rejects multibyte and chunked oversized bodies',async()=>{
 const request=(s:string)=>new Request('https://example.invalid',{method:'POST',body:s});
 assert.deepEqual(await boundedJson(request('{"a":1}'),7),{a:1});
 await assert.rejects(boundedJson(request('{"a":"é"}'),9),/too large/);
 let cancelled=false;
 const stream=new ReadableStream({start(c){c.enqueue(new Uint8Array(8));c.enqueue(new Uint8Array(8));},cancel(){cancelled=true;}});
 const r=new Request('https://example.invalid',{method:'POST',body:stream,duplex:'half'} as RequestInit);
 await assert.rejects(boundedJson(r,10),/too large/);assert.ok(cancelled);
 await assert.rejects(boundedJson(new Request('https://example.invalid',{method:'POST',headers:{'content-length':'100'},body:'{}'}),10),/too large/);
});
