'use client';
import { useState } from 'react';
import { useRouter } from 'next/navigation';
export function AddBranch({ organizationId }: { organizationId: string }) {
  const [busy,setBusy]=useState(false),[error,setError]=useState('');const router=useRouter();
  return <form className="branch-add" onSubmit={async e=>{e.preventDefault();setBusy(true);setError('');const form=e.currentTarget;try{const response=await fetch('/api/branches',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({organizationId,name:new FormData(form).get('name')})});const result=await response.json();if(!response.ok)throw Error(result.error);form.reset();router.refresh();}catch(err){setError((err as Error).message)}finally{setBusy(false)}}}><label className="field">New branch name<input name="name" required minLength={2} maxLength={100} placeholder="Name your next location"/></label><button className="button" disabled={busy}>{busy?'Adding branch…':'Add branch'}</button>{error&&<p className="form-status" role="alert">{error}</p>}</form>;
}
export function ArchiveBranch({ organizationId, branchId, name }: { organizationId:string; branchId:string; name:string }) {
  const[confirm,setConfirm]=useState(false),[busy,setBusy]=useState(false),[error,setError]=useState('');const router=useRouter();
  if(!confirm)return <button className="text-button" onClick={()=>setConfirm(true)}>Archive branch</button>;
  return <form className="archive-confirm" onSubmit={async e=>{e.preventDefault();setBusy(true);setError('');try{const response=await fetch('/api/branches',{method:'PATCH',headers:{'Content-Type':'application/json'},body:JSON.stringify({organizationId,branchId,reason:new FormData(e.currentTarget).get('reason')})});const result=await response.json();if(!response.ok)throw Error(result.error);setConfirm(false);router.refresh();}catch(err){setError((err as Error).message)}finally{setBusy(false)}}}><p>Archive {name}? Its history will be retained.</p><label className="field">Reason<input name="reason" required minLength={5} maxLength={300}/></label><div className="inline-actions"><button type="button" className="button outline small" onClick={()=>setConfirm(false)}>Cancel</button><button className="button danger small" disabled={busy}>{busy?'Archiving…':'Confirm archive'}</button></div>{error&&<p role="alert">{error}</p>}</form>;
}
