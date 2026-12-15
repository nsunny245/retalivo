import {redirect} from 'next/navigation';import {verifiedSession} from './supabase/server';
export async function founderContext(){const s=await verifiedSession();if(!s.client||!s.user)redirect('/sign-in');const r=await s.client.rpc('platform_access');if(r.error)throw Error('Unable to verify platform access.');return {...s,access:r.data as {founder:boolean;mfa:boolean}}}
