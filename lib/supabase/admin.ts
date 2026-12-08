import "server-only";

import { createClient } from "@supabase/supabase-js";
import { createMockClient } from "@/lib/supabase/mock";
import { supabaseUrl } from "@/lib/supabase/env";

/** Server-only database access for credentials and sessions. Never import this from a Client Component. */
export function createAdminClient(): any {
  const url = supabaseUrl();
  const key = process.env.SUPABASE_SERVICE_ROLE_KEY;
  if (!url || !key) return createMockClient() as any;
  return createClient(url, key, { auth: { autoRefreshToken: false, persistSession: false } });
}
