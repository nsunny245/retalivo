import { NextResponse } from 'next/server';
import { z } from 'zod';
import { authenticatedRequest, smallJson, databaseError } from '@/lib/http';
const schema = z.discriminatedUnion('action', [
  z.object({ action:z.literal('create'), organizationId:z.uuid(), email:z.email().max(254), role:z.enum(['manager','cashier','employee']), branchId:z.uuid() }).strict(),
  z.object({ action:z.literal('accept'), invitationId:z.uuid() }).strict(),
  z.object({ action:z.literal('revoke'), invitationId:z.uuid() }).strict(),
]);
export async function POST(request:Request) {
  const session=await authenticatedRequest(request); if(session.error)return session.error;
  let parsed;try { parsed=schema.safeParse(await smallJson(request)); } catch { return NextResponse.json({error:'Invalid request.'},{status:400}); }
  if(!parsed.success)return NextResponse.json({error:'Check the invitation details.'},{status:400});
  const input=parsed.data;
  const result=input.action==='create'
    ?await session.client.rpc('invite_staff',{org:input.organizationId,invite_email:input.email,staff_role:input.role,branch:input.branchId})
    :input.action==='accept'?await session.client.rpc('accept_staff_invitation',{invitation:input.invitationId})
    :await session.client.rpc('revoke_staff_invitation',{invitation:input.invitationId});
  if(result.error)return databaseError(result.error);
  return NextResponse.json({ok:true,organizationId:input.action==='accept'?result.data:undefined});
}
