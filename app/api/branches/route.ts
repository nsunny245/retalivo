import { NextResponse } from 'next/server';
import { z } from 'zod';
import { authenticatedRequest, smallJson, databaseError } from '@/lib/http';
const create = z.object({ organizationId: z.uuid(), name: z.string().trim().min(2).max(100) }).strict();
const archive = z.object({ organizationId: z.uuid(), branchId: z.uuid(), reason: z.string().trim().min(5).max(300) }).strict();
export async function POST(request: Request) {
  const session = await authenticatedRequest(request); if (session.error) return session.error;
  let parsed; try { parsed = create.safeParse(await smallJson(request)); } catch { return NextResponse.json({ error: 'Invalid request.' }, { status: 400 }); }
  if (!parsed.success) return NextResponse.json({ error: 'Check the branch name and organization.' }, { status: 400 });
  const { data, error } = await session.client.rpc('add_branch', { org: parsed.data.organizationId, branch_name: parsed.data.name });
  if (error) return databaseError(error);
  return NextResponse.json({ branchId: data });
}
export async function PATCH(request: Request) {
  const session = await authenticatedRequest(request); if (session.error) return session.error;
  let parsed; try { parsed = archive.safeParse(await smallJson(request)); } catch { return NextResponse.json({ error: 'Invalid request.' }, { status: 400 }); }
  if (!parsed.success) return NextResponse.json({ error: 'Choose a branch and provide an archive reason.' }, { status: 400 });
  const { error } = await session.client.rpc('archive_branch', { org: parsed.data.organizationId, branch: parsed.data.branchId, archive_reason: parsed.data.reason });
  if (error) return databaseError(error);
  return NextResponse.json({ ok: true });
}
