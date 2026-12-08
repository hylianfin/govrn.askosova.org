import { createClient as createSupabaseClient } from "@supabase/supabase-js";
import { createMockClient } from "@/lib/supabase/mock";
import { supabaseUrl, supabaseAnonKey } from "@/lib/supabase/env";
import { getAccessToken } from "@/lib/auth/sessions";
export { createAdminClient } from "@/lib/supabase/admin";

/**
 * A database client that acts as the signed-in person, so row-level security applies to them.
 * With no session it acts as an anonymous visitor. Note that `.auth` is not available on it:
 * use getAuthUser() / getCurrentUser() from "@/lib/auth/session" to find out who is signed in.
 */
export async function createClient(): Promise<any> {
  const url = supabaseUrl();
  const key = supabaseAnonKey();
  if (!url || !key) {
    return createMockClient() as any;
  }
  const access = await getAccessToken();
  return createSupabaseClient(url, key, { accessToken: async () => access?.token ?? null });
}
