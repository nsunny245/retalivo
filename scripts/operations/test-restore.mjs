// Called only by the disposable loopback PostgreSQL harness, with synthetic records.
import {generateKeyPairSync} from 'node:crypto';import {spawn} from 'node:child_process';import fs from 'node:fs/promises';import path from 'node:path';import os from 'node:os';import assert from 'node:assert/strict';
async function command(file,env){return await new Promise((resolve,reject)=>{const p=spawn(process.execPath,[file],{env:{...process.env,...env},stdio:['ignore','pipe','ignore']});let text='';p.stdout.on('data',d=>text+=d);p.on('error',reject);p.on('close',code=>resolve({code,text}));});}
async function snapshot(client){
 const tables=(await client.query("select n.nspname schema,c.relname name,c.relrowsecurity rls from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname in ('public','auth','attendance_private','inventory_private','platform_private','security_private','operations_private') and c.relkind='r' order by 1,2")).rows;
 const result=[];for(const t of tables){const qualified='"'+t.schema+'"."'+t.name+'"';const r=(await client.query(`select count(*)::text rows,md5(coalesce(string_agg(to_jsonb(r)::text,E'\\n' order by to_jsonb(r)::text),'')) digest from ${qualified} r`)).rows[0];result.push({...t,...r});}
 const functions=(await client.query("select n.nspname,p.proname,pg_get_function_identity_arguments(p.oid) args,p.prosecdef,p.proconfig,has_function_privilege('anon',p.oid,'execute') anon_execute,has_function_privilege('authenticated',p.oid,'execute') authenticated_execute,has_function_privilege('service_role',p.oid,'execute') service_execute from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname in ('public','auth','attendance_private','inventory_private','platform_private','security_private','operations_private') order by 1,2,3")).rows;
 const grants=(await client.query("select table_schema,table_name,grantee,privilege_type from information_schema.role_table_grants where table_schema in ('public','auth','attendance_private','inventory_private','platform_private','security_private','operations_private') order by 1,2,3,4")).rows;
 return {tables:result,functions,grants};
}
export async function runRestoreDrill({admin,runtime,port}){
 const start=Date.now(),directory=await fs.mkdtemp(path.join(os.tmpdir(),'retalivo-recovery-drill-'));await fs.chmod(directory,0o700);let restored;
 try{
  const expected=await snapshot(admin);
  const {publicKey,privateKey}=generateKeyPairSync('rsa',{modulusLength:3072,publicKeyEncoding:{type:'spki',format:'pem'},privateKeyEncoding:{type:'pkcs8',format:'pem'}});
  const recipient=path.join(directory,'recipient.pem'),identity=path.join(directory,'identity.pem'),backup=path.join(directory,'fixture.retalivo-backup');
  await fs.writeFile(recipient,publicKey,{mode:0o600});await fs.writeFile(identity,privateKey,{mode:0o600});
  const env={PGHOST:'127.0.0.1',PGPORT:String(port),PGDATABASE:'postgres',PGUSER:'postgres',PGPASSWORD:admin.connectionParameters.password,PGSSLMODE:'disable',BACKUP_RECIPIENT_FILE:recipient,BACKUP_OUTPUT:backup,BACKUP_IDENTITY_FILE:identity,BACKUP_INPUT:backup};
  assert.equal((await command('scripts/operations/backup.mjs',env)).code,0,'encrypted dump must succeed');
  const bytes=(await fs.stat(backup)).size;assert.ok(bytes>10000);
  await admin.query('create database retalivo_restore_drill');
  assert.equal((await command('scripts/operations/restore-local.mjs',{...env,PGDATABASE:'retalivo_restore_drill'})).code,0,'isolated authenticated restore must succeed');
  restored=runtime.getPgClient('retalivo_restore_drill','127.0.0.1');await restored.connect();
  assert.deepEqual(await snapshot(restored),expected,'all retained rows, RLS, function ACLs and table grants must restore exactly');
  for(const file of (await fs.readdir('supabase/tests')).filter(f=>f.endsWith('.sql')).sort()){await restored.query(await fs.readFile('supabase/tests/'+file,'utf8'));}
  assert.equal((await command('scripts/operations/restore-local.mjs',{...env,PGDATABASE:'retalivo_restore_drill'})).code,1,'nonempty target must refuse restore');
  assert.equal((await command('scripts/operations/restore-local.mjs',{...env,PGHOST:'production.example.invalid',PGDATABASE:'retalivo_restore_drill'})).code,1,'nonloopback target must refuse restore');
  console.log(JSON.stringify({event:'synthetic_restore_drill_passed',tables:expected.tables.length,rows:expected.tables.reduce((n,t)=>n+Number(t.rows),0),sqlSuites:(await fs.readdir('supabase/tests')).filter(f=>f.endsWith('.sql')).length,encryptedBytes:bytes,elapsedSeconds:Math.ceil((Date.now()-start)/1000),checks:['exact_data_fingerprints','rls','function_acl','table_grants','restored_sql_suites','nonempty_target_refusal','remote_target_refusal']}));
 }finally{if(restored)await restored.end();await fs.rm(directory,{recursive:true,force:true});}
}
