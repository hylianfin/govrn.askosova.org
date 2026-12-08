import "server-only";

import { cache } from "react";
import { cookies, headers } from "next/headers";
import { createAdminClient } from "@/lib/supabase/admin";
import { supabaseUrl } from "@/lib/supabase/env";
import { signAccessToken } from "@/lib/auth/jwt";
import { hashToken, newToken } from "@/lib/auth/token";
import { SESSION_COOKIE } from "@/lib/auth/constants";

const SESSION_DAYS = 14;
/** How often an active session is stamped as seen, so reads do not become writes. */
const TOUCH_INTERVAL_MS = 60 * 60 * 1000;

export type AuthSession = { sessionId: string; userId: string; email: string };

function databaseConfigured() {
  return Boolean(supabaseUrl() && process.env.SUPABASE_SERVICE_ROLE_KEY);
}

/** Start a session and set its cookie. Call from a Server Action or Route Handler. */
export async function createSession(userId: string) {
  const db = createAdminClient();
  const token = newToken();
  const expiresAt = new Date(Date.now() + SESSION_DAYS * 24 * 60 * 60 * 1000);
  const userAgent = ((await headers()).get("user-agent") ?? "").slice(0, 300);

  const { error } = await db.from("auth_sessions").insert({
    user_id: userId,
    token_hash: hashToken(token),
    expires_at: expiresAt.toISOString(),
    user_agent: userAgent,
  });
  if (error) throw new Error("Could not start a session.");

  // Opportunistic cleanup; failure here must never block a sign-in.
  void db.rpc("purge_expired_auth").then(() => null, () => null);

  (await cookies()).set(SESSION_COOKIE, token, {
    httpOnly: true,
    secure: process.env.NODE_ENV === "production",
    sameSite: "lax",
    path: "/",
    expires: expiresAt,
  });
}

/**
 * The signed-in session for this request, or null. The cookie is checked against the database
 * on every request (once per request, thanks to cache), so signing out, suspending an account
 * or resetting a password takes effect immediately.
 */
export const getSession = cache(async (): Promise<AuthSession | null> => {
  if (!databaseConfigured()) return null;
  const token = (await cookies()).get(SESSION_COOKIE)?.value;
  if (!token || token.length > 128) return null;

  const db = createAdminClient();
  const { data } = await db
    .from("auth_sessions")
    .select("id, user_id, expires_at, last_seen_at, profiles!inner(email, account_status, email_verified)")
    .eq("token_hash", hashToken(token))
    .maybeSingle();
  if (!data || Array.isArray(data)) return null;

  const profile = Array.isArray(data.profiles) ? data.profiles[0] : data.profiles;
  const now = Date.now();
  if (!profile || new Date(data.expires_at).getTime() <= now) return null;
  if (profile.account_status !== "active" || !profile.email_verified) return null;

  if (now - new Date(data.last_seen_at).getTime() > TOUCH_INTERVAL_MS) {
    await db.from("auth_sessions").update({ last_seen_at: new Date(now).toISOString() }).eq("id", data.id);
  }
  return { sessionId: data.id as string, userId: data.user_id as string, email: profile.email as string };
});

/** A fresh database access token for the current session, or null when signed out. */
export const getAccessToken = cache(async () => {
  const session = await getSession();
  return session ? signAccessToken(session) : null;
});

/** End this browser's session and clear its cookie. Call from a Server Action or Route Handler. */
export async function destroySession() {
  const store = await cookies();
  const token = store.get(SESSION_COOKIE)?.value;
  if (token && databaseConfigured()) {
    await createAdminClient().from("auth_sessions").delete().eq("token_hash", hashToken(token));
  }
  store.delete(SESSION_COOKIE);
}

/** Sign a person out everywhere, for example after a password reset. */
export async function destroyAllSessions(userId: string) {
  await createAdminClient().from("auth_sessions").delete().eq("user_id", userId);
}
