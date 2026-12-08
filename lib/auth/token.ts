import "server-only";

import { createHash, randomBytes } from "node:crypto";

/** 256 bits of randomness, URL-safe. This is what goes in a cookie or an emailed link. */
export function newToken() {
  return randomBytes(32).toString("base64url");
}

/** Only this hash is stored, so a copy of the database cannot be replayed as a cookie or link. */
export function hashToken(token: string) {
  return createHash("sha256").update(token).digest("hex");
}
