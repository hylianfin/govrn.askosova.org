import 'server-only';
import { createAdminClient } from '@/lib/supabase/admin';
import type { Office } from '@/lib/government';

export type PublicMember = { name: string; office: Office };

// Public output is deliberately limited to names and offices of active, verified members.
export async function getPublicMembers(): Promise<{ members: PublicMember[]; unavailable: boolean }> {
  if (!process.env.NEXT_PUBLIC_SUPABASE_URL || !process.env.SUPABASE_SERVICE_ROLE_KEY) return { members: [], unavailable: true };
  const db = createAdminClient();
  const { data, error } = await db.from('government_members')
    .select('office, profiles!government_members_user_id_fkey!inner(full_name, email_verified, account_status)')
    .eq('status', 'active').eq('profiles.email_verified', true).eq('profiles.account_status', 'active');
  if (error || !Array.isArray(data)) return { members: [], unavailable: true };
  const members: PublicMember[] = [];
  for (const row of data) {
    const profile = Array.isArray(row.profiles) ? row.profiles[0] : row.profiles;
    if (profile?.full_name && typeof row.office === 'string' && /^(hs|ms)_(president|vice_president|secretary|treasurer|senator)$/.test(row.office)) {
      members.push({ name: profile.full_name, office: row.office as Office });
    }
  }
  return { members, unavailable: false };
}
