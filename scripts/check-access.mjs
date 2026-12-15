import assert from 'node:assert/strict';
const base=process.env.TEST_BASE_URL||'http://localhost:3000';
for(const path of ['/api/onboarding','/api/branches','/api/invitations','/api/employees','/api/attendance','/api/kiosk','/api/shifts','/api/attendance-requests','/api/catalog','/api/stock','/api/receiving', '/api/transfers', '/api/inventory', '/api/checkout', '/api/pos-actions', '/api/finance', '/api/platform']){
  const denied=await fetch(base+path,{method:'POST',headers:{Origin:base,'Content-Type':'application/json'},body:'{}'});
  assert.equal(denied.status,401,path+' requires authentication');
  const foreign=await fetch(base+path,{method:'POST',headers:{Origin:'https://untrusted.example','Content-Type':'application/json'},body:'{}'});
  assert.equal(foreign.status,403,path+' denies foreign origin');
}
assert.equal((await fetch(base+'/api/dashboard')).status,401);
assert.equal((await fetch(base+'/api/exports')).status,401);
assert.equal((await fetch(base+'/api/account')).status,401);
assert.equal((await fetch(base+'/api/receiving')).status,401);
assert.equal((await fetch(base+'/api/transfers')).status,401);
assert.equal((await fetch(base+'/api/inventory')).status,401);
assert.equal((await fetch(base+'/api/checkout')).status,401);
assert.equal((await fetch(base+'/api/pos-actions')).status,401);
assert.equal((await fetch(base+'/api/attendance-reports')).status,401);
assert.equal((await fetch(base+'/auth/signout',{method:'POST',headers:{Origin:'https://untrusted.example'}})).status,403);
const page=await fetch(base+'/app?org=00000000-0000-0000-0000-000000000000');
const html=await page.text();
assert.ok(page.url.endsWith('/sign-in')||html.includes('/sign-in'));
console.log('PASS: anonymous API denial, cross-origin mutation denial, protected workspace redirect');
