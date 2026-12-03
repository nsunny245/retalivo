import { NextResponse } from 'next/server';
import { z } from 'zod';
import { authenticatedRequest, smallJson, databaseError } from '@/lib/http';
const schema = z.object({ name: z.string().trim().min(2).max(120), branch: z.string().trim().min(2).max(100), timezone: z.enum(['Asia/Karachi','Asia/Dubai','Asia/Kolkata','Europe/London','UTC']) }).strict();
export async function POST(request: Request) {
  const session = await authenticatedRequest(request); if (session.error) return session.error;
  let parsed; try { parsed = schema.safeParse(await smallJson(request)); } catch { return NextResponse.json({ error: 'Invalid request.' }, { status: 400 }); }
  if (!parsed.success) return NextResponse.json({ error: 'Check the organization, branch and timezone fields.' }, { status: 400 });
  const { data, error } = await session.client.rpc('bootstrap_organization', { organization_name: parsed.data.name, branch_name: parsed.data.branch, organization_timezone: parsed.data.timezone });
  if (error) return databaseError(error);
  return NextResponse.json({ organizationId: data });
}
