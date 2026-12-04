'use client';
import { useState } from 'react';
import { useRouter } from 'next/navigation';
async function submit(body:object) {
  const response=await fetch('/api/invitations',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify(body)});
  const result=await response.json();if(!response.ok)throw Error(result.error||'Unable to update invitation.');return result;
}
export function InviteStaff({organizationId,branches}:{organizationId:string;branches:{id:string;name:string}[]}) {
 const [busy,setBusy]=useState(false),[error,setError]=useState(''),[message,setMessage]=useState('');const router=useRouter();
 return <form className="branch-add" onSubmit={async e=>{e.preventDefault();const form=e.currentTarget,data=new FormData(form);setBusy(true);setError('');setMessage('');try{await submit({action:'create',organizationId,email:String(data.get('email')).trim(),role:data.get('role'),branchId:data.get('branch')});form.reset();setMessage('Invitation saved for 7 days. No email was sent. Ask your colleague to sign up with this email and open Invitations.');router.refresh();}catch(err){setError((err as Error).message)}finally{setBusy(false)}}}>
 <label className="field">Staff email<input type="email" name="email" autoComplete="email" maxLength={254} required/></label>
 <label className="field">Role<select name="role" defaultValue="employee"><option value="employee">Employee · own attendance</option><option value="cashier">Cashier · assigned branch</option><option value="manager">Manager · assigned branch</option></select></label>
 <label className="field">Assigned branch<select name="branch" required>{branches.map(b=><option key={b.id} value={b.id}>{b.name}</option>)}</select></label>
 <button className="button" disabled={busy||!branches.length}>{busy?'Saving…':'Save invitation'}</button>{error&&<p role="alert">{error}</p>}{message&&<p role="status">{message}</p>}
 </form>;
}
export function InvitationAction({id,action}:{id:string;action:'accept'|'revoke'}) {
 const [confirm,setConfirm]=useState(false),[busy,setBusy]=useState(false),[error,setError]=useState('');const router=useRouter();
 return <div>{action==='revoke'&&!confirm?<button className="text-button" onClick={()=>setConfirm(true)}>Revoke invitation</button>:<div className="inline-actions">{action==='revoke'&&<><span>Revoke this invitation?</span><button className="button outline small" disabled={busy} onClick={()=>setConfirm(false)}>Cancel</button></>}<button className="button small" disabled={busy} onClick={async()=>{setBusy(true);setError('');try{const result=await submit({action,invitationId:id});if(action==='accept')router.push(`/app?org=${result.organizationId}`);router.refresh();setConfirm(false);}catch(err){setError((err as Error).message)}finally{setBusy(false)}}}>{busy?'Saving…':action==='accept'?'Accept invitation':'Confirm revoke'}</button></div>}{error&&<p role="alert">{error}</p>}</div>;
}
