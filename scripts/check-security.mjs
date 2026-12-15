import assert from 'node:assert/strict';
const base=process.env.TEST_BASE_URL||'http://localhost:3000';
let priorNonce;
for(const path of ['/','/sign-in','/workspace','/app/security','/founder','/api/account']) {
 const r=await fetch(base+path);const csp=r.headers.get('content-security-policy')||'';
 assert.ok(csp.includes("frame-ancestors 'none'"),path+' CSP');
 assert.equal(r.headers.get('x-content-type-options'),'nosniff');
 assert.equal(r.headers.get('x-frame-options'),'DENY');
 assert.ok(r.headers.get('cache-control')?.includes('no-store'));
 if(base.startsWith('https:')) {assert.ok(r.headers.get('strict-transport-security'));assert.ok(!csp.includes('unsafe-eval'));}
 const nonce=csp.match(/'nonce-([^']+)'/)?.[1];assert.ok(nonce);assert.notEqual(nonce,priorNonce);priorNonce=nonce;
 if(r.headers.get('content-type')?.includes('text/html')) {
  const html=await r.text();const scripts=[...html.matchAll(/<script\b([^>]*)>/g)];
  assert.ok(scripts.length);for(const script of scripts)assert.ok(script[1].includes(`nonce="${nonce}"`),path+' unnonced script');
 }
}
const foreign=await fetch(base+'/api/leads',{method:'POST',headers:{Origin:'https://untrusted.example','Content-Type':'application/json'},body:'{}'});assert.equal(foreign.status,403);
console.log('PASS production security headers, unique SSR nonces on every script, private responses and marketing origin guard');
