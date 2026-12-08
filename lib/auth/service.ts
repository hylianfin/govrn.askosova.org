import "server-only";

import { createAdminClient } from "@/lib/supabase/admin";
import { burnPasswordTime, hashPassword, verifyPassword } from "@/lib/auth/password";
import { hashToken, newToken } from "@/lib/auth/token";
import type { Role } from "@/lib/types";

export type AuthProfile = {
  id: string;
  email: string;
  full_name: string | null;
  email_verified: boolean;
  account_status: "active" | "suspended";
};

export type TokenPurpose = "verify_email" | "reset_password";
export type PasswordCheck = "ok" | "bad" | "locked" | "none";

const MAX_FAILED_ATTEMPTS = 5;
const LOCK_MS = 15 * 60 * 1000;
const TOKEN_TTL_MS: Record<TokenPurpose, number> = { verify_email: 24 * 60 * 60 * 1000, reset_password: 60 * 60 * 1000 };
/** Stops anyone from using the forms to flood an inbox. */
const TOKEN_COOLDOWN_MS = 60 * 1000;
const TOKENS_PER_HOUR = 5;

const db = () => createAdminClient();
const one = <T>(data: unknown): T | null => (data && !Array.isArray(data) ? (data as T) : null);

export async function findProfileByEmail(email: string): Promise<AuthProfile | null> {
  const { data } = await db()
    .from("profiles")
    .select("id, email, full_name, email_verified, account_status")
    .eq("email", email)
    .maybeSingle();
  return one<AuthProfile>(data);
}

export async function getRoles(userId: string): Promise<Role[]> {
  const { data } = await db().from("user_roles").select("role").eq("user_id", userId);
  return ((data ?? []) as { role: Role }[]).map((r) => r.role);
}

export async function setPassword(userId: string, password: string) {
  const { error } = await db().from("user_credentials").upsert(
    {
      user_id: userId,
      password_hash: await hashPassword(password),
      password_changed_at: new Date().toISOString(),
      failed_attempts: 0,
      locked_until: null,
    },
    { onConflict: "user_id" },
  );
  return !error;
}

/** Create the profile, its default role and its password. Returns the new id, or null on failure. */
export async function createAccount(email: string, fullName: string, password: string) {
  const d = db();
  const { data, error } = await d
    .from("profiles")
    .insert({ email, full_name: fullName, email_verified: false, account_status: "active" })
    .select("id")
    .single();
  const id = one<{ id: string }>(data)?.id;
  if (error || !id) return null;

  const { error: roleError } = await d.from("user_roles").insert({ user_id: id, role: "student" });
  const passwordSaved = !roleError && (await setPassword(id, password));
  if (!passwordSaved) {
    await d.from("profiles").delete().eq("id", id);
    return null;
  }
  return id;
}

/** Check a password with lockout: five wrong guesses lock the account for 15 minutes. */
export async function checkPassword(userId: string, password: string): Promise<PasswordCheck> {
  const d = db();
  const { data } = await d
    .from("user_credentials")
    .select("password_hash, failed_attempts, locked_until")
    .eq("user_id", userId)
    .maybeSingle();
  const credentials = one<{ password_hash: string; failed_attempts: number; locked_until: string | null }>(data);
  if (!credentials) {
    await burnPasswordTime(password);
    return "none";
  }
  if (credentials.locked_until && new Date(credentials.locked_until).getTime() > Date.now()) return "locked";

  if (await verifyPassword(password, credentials.password_hash)) {
    if (credentials.failed_attempts > 0 || credentials.locked_until) {
      await d.from("user_credentials").update({ failed_attempts: 0, locked_until: null }).eq("user_id", userId);
    }
    return "ok";
  }
  const failed = credentials.failed_attempts + 1;
  const lock = failed >= MAX_FAILED_ATTEMPTS;
  await d
    .from("user_credentials")
    .update({ failed_attempts: lock ? 0 : failed, locked_until: lock ? new Date(Date.now() + LOCK_MS).toISOString() : null })
    .eq("user_id", userId);
  return "bad";
}

/** Create a one-time token, or return null when this person asked too recently or too often. */
export async function issueToken(userId: string, purpose: TokenPurpose): Promise<string | null> {
  const d = db();
  const { data: recent } = await d
    .from("auth_tokens")
    .select("created_at")
    .eq("user_id", userId)
    .eq("purpose", purpose)
    .gt("created_at", new Date(Date.now() - 60 * 60 * 1000).toISOString())
    .order("created_at", { ascending: false });
  const rows = (recent ?? []) as { created_at: string }[];
  if (rows.length >= TOKENS_PER_HOUR) return null;
  if (rows[0] && Date.now() - new Date(rows[0].created_at).getTime() < TOKEN_COOLDOWN_MS) return null;

  const token = newToken();
  const { error } = await d.from("auth_tokens").insert({
    user_id: userId,
    purpose,
    token_hash: hashToken(token),
    expires_at: new Date(Date.now() + TOKEN_TTL_MS[purpose]).toISOString(),
  });
  return error ? null : token;
}

/** Look at a token without using it up. */
export async function peekToken(token: string, purpose: TokenPurpose): Promise<{ userId: string } | null> {
  if (!token || token.length > 128) return null;
  const { data } = await db()
    .from("auth_tokens")
    .select("user_id")
    .eq("token_hash", hashToken(token))
    .eq("purpose", purpose)
    .is("used_at", null)
    .gt("expires_at", new Date().toISOString())
    .maybeSingle();
  const row = one<{ user_id: string }>(data);
  return row ? { userId: row.user_id } : null;
}

/** Use a token up. Atomic, so two requests with the same link cannot both succeed. */
export async function consumeToken(token: string, purpose: TokenPurpose): Promise<{ userId: string } | null> {
  if (!token || token.length > 128) return null;
  const { data } = await db()
    .from("auth_tokens")
    .update({ used_at: new Date().toISOString() })
    .eq("token_hash", hashToken(token))
    .eq("purpose", purpose)
    .is("used_at", null)
    .gt("expires_at", new Date().toISOString())
    .select("user_id")
    .maybeSingle();
  const row = one<{ user_id: string }>(data);
  return row ? { userId: row.user_id } : null;
}

export async function invalidateTokens(userId: string, purpose: TokenPurpose) {
  await db()
    .from("auth_tokens")
    .update({ used_at: new Date().toISOString() })
    .eq("user_id", userId)
    .eq("purpose", purpose)
    .is("used_at", null);
}

export async function markEmailVerified(userId: string) {
  await db().from("profiles").update({ email_verified: true }).eq("id", userId);
}
