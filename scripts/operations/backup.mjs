import {spawn} from 'node:child_process';import {once} from 'node:events';import fs from 'node:fs/promises';import path from 'node:path';
import {encryptArchive} from './archive.mjs';
const {PGHOST,PGDATABASE,PGUSER,BACKUP_RECIPIENT_FILE,BACKUP_OUTPUT,PG_DUMP_BIN='pg_dump',PGSSLMODE}=process.env;
if(!PGHOST||!PGDATABASE||!PGUSER||!BACKUP_RECIPIENT_FILE||!BACKUP_OUTPUT)throw Error('Set PGHOST, PGDATABASE, PGUSER, BACKUP_RECIPIENT_FILE and BACKUP_OUTPUT. Use PGPASSFILE for credentials.');
if(!['localhost','127.0.0.1','::1'].includes(PGHOST)&&!['require','verify-ca','verify-full'].includes(PGSSLMODE))throw Error('Remote backups require verified/encrypted PostgreSQL transport.');
if(!BACKUP_OUTPUT.endsWith('.retalivo-backup'))throw Error('Use the .retalivo-backup extension outside source control.');
const output=path.resolve(BACKUP_OUTPUT),partial=output+'.part';
try{await fs.access(output);throw Error('Output already exists; choose a fresh timestamped name.');}catch(e){if(e.code!=='ENOENT')throw e;}
const dump=spawn(PG_DUMP_BIN,['--format=custom','--compress=0','--no-owner','--no-password'],{stdio:['ignore','pipe','ignore']});
dump.stdout.on('error',()=>{}); // Pipeline still receives the stored stream error; avoid a pre-attachment unhandled event.
const completion=once(dump,'close').then(([code])=>code,()=>-1);
dump.on('error',()=>dump.stdout.destroy(Error('Export client unavailable.')));
try{
 await encryptArchive(dump.stdout,partial,await fs.readFile(BACKUP_RECIPIENT_FILE));
 const code=await completion;if(code!==0)throw Error('Database export failed; no usable backup created.');
 // Link refuses overwrite, including a file created by a competing backup.
 await fs.link(partial,output);await fs.unlink(partial);
 console.log(JSON.stringify({event:'backup_encrypted',bytes:(await fs.stat(output)).size,at:new Date().toISOString()}));
}catch{dump.kill();await fs.rm(partial,{force:true});console.error('Encrypted backup failed. Review credentials/client version without printing secrets.');process.exitCode=1;}
