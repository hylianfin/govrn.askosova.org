import { createClient as createSupabaseClient } from "@supabase/supabase-js";
import { createMockClient } from "@/lib/supabase/mock";
import { supabaseUrl, supabaseAnonKey } from "@/lib/supabase/env";

// The session cookie is HttpOnly, so the browser cannot read it. Instead it asks our own
// /api/auth/token endpoint for a short-lived database token and reuses it until just before it expires.
let cached: { token: string | null; expiresAt: number } | undefined;
let pending: Promise<string | null> | undefined;
let browserClient: any;

async function fetchToken(): Promise<string | null> {
  if (cached && cached.expiresAt - 60_000 > Date.now()) return cached.token;
  pending ??= (async () => {
    try {
      const res = await fetch("/api/auth/token", { credentials: "same-origin", cache: "no-store" });
      const body = res.ok ? ((await res.json()) as { token: string | null; expiresAt: number | null }) : null;
      const token = body?.token ?? null;
      // A signed-out visitor is rechecked soon, in case they sign in without a full page load.
      cached = { token, expiresAt: token && body?.expiresAt ? body.expiresAt * 1000 : Date.now() + 30_000 };
      return token;
    } catch {
      return null;
    } finally {
      pending = undefined;
    }
  })();
  return pending;
}

/** Forget the cached token. Sign-in and sign-out do a full page load, which does this too. */
export function resetBrowserAuth() {
  cached = undefined;
  pending = undefined;
  browserClient = undefined;
}

export function createClient(): any {
  const url = supabaseUrl();
  const key = supabaseAnonKey();
  if (!url || !key) {
    return createMockClient() as any;
  }
  browserClient ??= createSupabaseClient(url, key, { accessToken: fetchToken });
  return browserClient;
}
