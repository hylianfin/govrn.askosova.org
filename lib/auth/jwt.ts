import "server-only";

import { createHmac } from "node:crypto";

/**
 * Short-lived JWTs that let Supabase (PostgREST and Realtime) apply row-level security for the
 * person signed in with our own session table. They are signed with the project's JWT secret,
 * so auth.uid() resolves to profiles.id exactly as it did under Supabase Auth.
 *
 * The long-lived credential is the session cookie. This token expires quickly, and a new one is
 * minted for every server request and on demand for the browser (see /api/auth/token).
 */
export const ACCESS_TOKEN_TTL_SECONDS = 10 * 60;

const encode = (value: object) => Buffer.from(JSON.stringify(value)).toString("base64url");

export function signAccessToken(claims: { userId: string; email: string; sessionId: string }) {
  const secret = process.env.SUPABASE_JWT_SECRET;
  if (!secret) throw new Error("SUPABASE_JWT_SECRET is not configured.");

  const issuedAt = Math.floor(Date.now() / 1000);
  const expiresAt = issuedAt + ACCESS_TOKEN_TTL_SECONDS;
  const unsigned = `${encode({ alg: "HS256", typ: "JWT" })}.${encode({
    aud: "authenticated",
    role: "authenticated",
    sub: claims.userId,
    email: claims.email,
    session_id: claims.sessionId,
    iat: issuedAt,
    exp: expiresAt,
  })}`;
  const signature = createHmac("sha256", secret).update(unsigned).digest("base64url");
  return { token: `${unsigned}.${signature}`, expiresAt };
}
