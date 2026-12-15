// Deliberately refuses production and nonempty targets. This command never drops/cleans data.
import {spawnSync} from 'node:child_process';import fs from 'node:fs/promises';import os from 'node:os';import path from 'node:path';
import {decryptArchive} from './archive.mjs';
const {PGHOST,PGDATABASE,BACKUP_IDENTITY_FILE,BACKUP_INPUT,PG_RESTORE_BIN='pg_restore',PSQL_BIN='psql'}=process.env;
if(!['127.0.0.1','localhost','::1'].includes(PGHOST)||!/^retalivo_restore_[a-z0-9_]+$/.test(PGDATABASE||''))throw Error('Restore only to an isolated loopback database named retalivo_restore_*.');
if(!BACKUP_IDENTITY_FILE||!BACKUP_INPUT)throw Error('Supply an offline identity file and encrypted backup.');
const empty=spawnSync(PSQL_BIN,['--no-password','--tuples-only','--no-align','--command',"select (select count(*) from pg_catalog.pg_class c join pg_catalog.pg_namespace n on n.oid=c.relnamespace where n.nspname !~ '^pg_' and n.nspname <> 'information_schema')+(select count(*) from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid=p.pronamespace where n.nspname !~ '^pg_' and n.nspname <> 'information_schema');"],{encoding:'utf8',stdio:['ignore','pipe','ignore']});
if(empty.status!==0||empty.stdout.trim()!=='0')throw Error('Restore target is unavailable or not empty. No restore attempted.');
const directory=await fs.mkdtemp(path.join(os.tmpdir(),'retalivo-restore-'));await fs.chmod(directory,0o700);
try{
 const archive=path.join(directory,'authenticated.dump');
 await decryptArchive(BACKUP_INPUT,archive,await fs.readFile(BACKUP_IDENTITY_FILE),process.env.BACKUP_IDENTITY_PASSPHRASE);
 const restored=spawnSync(PG_RESTORE_BIN,['--no-password','--exit-on-error','--single-transaction','--no-owner','--dbname',PGDATABASE,archive],{stdio:['ignore','ignore','ignore']});
 if(restored.status!==0)throw Error('Restore failed and rolled back. Check target roles/extensions/client compatibility.');
 console.log(JSON.stringify({event:'isolated_restore_completed',at:new Date().toISOString()}));
}catch{console.error('Authenticated isolated restore failed; production was not changed.');process.exitCode=1;}
finally{await fs.rm(directory,{recursive:true,force:true});}
