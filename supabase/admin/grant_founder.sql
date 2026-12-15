-- Database-administrator-only bootstrap. Replace the placeholder only after explicit
-- approval for this specific account. This never disables MFA or creates credentials.
-- Do not put this file in supabase/migrations or expose it through an application RPC.
begin;
do $$declare approved_email text:='<APPROVED_VERIFIED_EMAIL>';actor uuid;begin
 if approved_email='<APPROVED_VERIFIED_EMAIL>' then raise exception 'Supply the explicitly approved verified founder email.';end if;
 select id into actor from auth.users where lower(email)=lower(btrim(approved_email)) and email_confirmed_at is not null;
 if actor is null then raise exception 'Approved verified account does not exist. No access granted.';end if;
 insert into platform_private.admins(user_id,enabled,reason)values(actor,true,'Explicit account-owner approval for MFA-enforced founder administration')on conflict(user_id)do update set enabled=true,reason=excluded.reason;
 -- The founder_grant_audit trigger records this change. MFA AAL2 is still required.
end$$;
commit;
