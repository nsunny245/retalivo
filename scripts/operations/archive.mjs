import {createCipheriv,createDecipheriv,createPublicKey,createPrivateKey,randomBytes,publicEncrypt,privateDecrypt,constants,createHash} from 'node:crypto';
import {createReadStream,createWriteStream} from 'node:fs';
import fs from 'node:fs/promises';import {pipeline} from 'node:stream/promises';
const magic=Buffer.from('RETALIVO-BACKUP-1\n');
export async function encryptArchive(input,output,recipientPem){
 if(!/-----BEGIN (?:RSA )?PUBLIC KEY-----/.test(recipientPem.toString()))throw Error('The backup runner requires a public recipient, never a private identity.');
 const recipient=createPublicKey(recipientPem);
 if(recipient.asymmetricKeyType!=='rsa'||(recipient.asymmetricKeyDetails?.modulusLength||0)<3072)throw Error('Use an RSA public recipient key of at least 3072 bits.');
 const key=randomBytes(32),nonce=randomBytes(12);
 const metadata={format:'pgdump-custom',cipher:'aes-256-gcm',wrap:'rsa-oaep-sha256',createdAt:new Date().toISOString(),recipient:createHash('sha256').update(recipient.export({type:'spki',format:'der'})).digest('hex'),nonce:nonce.toString('base64'),wrappedKey:publicEncrypt({key:recipient,oaepHash:'sha256',padding:constants.RSA_PKCS1_OAEP_PADDING},key).toString('base64')};
 const header=Buffer.from(JSON.stringify(metadata)+'\n');
 const handle=await fs.open(output,'wx',0o600);await handle.close();
 try{
  await fs.appendFile(output,Buffer.concat([magic,header]));
  const cipher=createCipheriv('aes-256-gcm',key,nonce);cipher.setAAD(Buffer.concat([magic,header]));
  await pipeline(input,cipher,createWriteStream(output,{flags:'a',mode:0o600}));
  await fs.appendFile(output,cipher.getAuthTag());
 }catch(e){await fs.rm(output,{force:true});throw e;}finally{key.fill(0);}
}
export async function decryptArchive(input,output,identityPem,passphrase){
 const h=await fs.open(input,'r');let prefix,stat;
 try{stat=await h.stat();prefix=Buffer.alloc(Math.min(8192,stat.size));await h.read(prefix,0,prefix.length,0);}finally{await h.close();}
 if(!prefix.subarray(0,magic.length).equals(magic))throw Error('Unknown backup format.');
 const end=prefix.indexOf(10,magic.length);if(end<0)throw Error('Invalid backup header.');
 const header=prefix.subarray(magic.length,end+1),metadata=JSON.parse(header.toString());
 if(metadata.cipher!=='aes-256-gcm'||metadata.wrap!=='rsa-oaep-sha256'||metadata.format!=='pgdump-custom'||stat.size<=end+17)throw Error('Invalid backup envelope.');
 const identity=createPrivateKey({key:identityPem,passphrase});const key=privateDecrypt({key:identity,oaepHash:'sha256',padding:constants.RSA_PKCS1_OAEP_PADDING},Buffer.from(metadata.wrappedKey,'base64'));
 const nonce=Buffer.from(metadata.nonce,'base64');if(key.length!==32||nonce.length!==12)throw Error('Invalid backup key.');
 const tag=Buffer.alloc(16),tagFile=await fs.open(input,'r');try{await tagFile.read(tag,0,16,stat.size-16);}finally{await tagFile.close();}
 const decipher=createDecipheriv('aes-256-gcm',key,nonce);decipher.setAAD(prefix.subarray(0,end+1));decipher.setAuthTag(tag);
 await fs.writeFile(output,'',{flag:'wx',mode:0o600});
 try{await pipeline(createReadStream(input,{start:end+1,end:stat.size-17}),decipher,createWriteStream(output,{flags:'w',mode:0o600}));}
 catch(e){await fs.rm(output,{force:true});throw e;}finally{key.fill(0);}
 return metadata;
}
