import "server-only";

import { sendEmail } from "@/lib/email";
import { renderAuthEmail, type AuthEmailKind } from "@/lib/auth/email-template";

/**
 * Links in emails are built from NEXT_SITE_URL, never from the request's Host header, so a
 * forged Host header cannot make us email a reset link that points at someone else's site.
 */
function siteUrl() {
  const configured = process.env.NEXT_SITE_URL?.trim().replace(/\/+$/, "");
  if (configured) return configured;
  if (process.env.NODE_ENV !== "production") return "http://localhost:3000";
  throw new Error("NEXT_SITE_URL is not configured.");
}

/**
 * The bare address in RESEND_FROM_EMAIL ("Name <a@b.c>" or "a@b.c"). The emails print it in their
 * "Check the sender" notice, so they can only ever name the address they were really sent from.
 */
function senderAddress() {
  const from = process.env.RESEND_FROM_EMAIL?.trim() ?? "";
  const inBrackets = from.match(/<([^<>\s]+@[^<>\s]+)>/);
  if (inBrackets) return inBrackets[1];
  return /^[^<>\s]+@[^<>\s]+$/.test(from) ? from : "";
}

async function sendAuthEmail(kind: AuthEmailKind, to: string, name: string | null, path: string, token: string) {
  const base = siteUrl();
  const email = renderAuthEmail({
    kind,
    name,
    url: `${base}${path}?token=${encodeURIComponent(token)}`,
    logoUrl: `${base}/images/logo-mark.png`,
    sender: senderAddress(),
    // Where people should send a suspicious message, for example an address or an office.
    reportContact: process.env.AUTH_REPORT_CONTACT,
  });
  await sendEmail({ to, subject: email.subject, text: email.text, html: email.html });
}

export async function sendVerificationEmail(to: string, name: string | null, token: string) {
  await sendAuthEmail("verify", to, name, "/verify-email", token);
}

export async function sendPasswordResetEmail(to: string, name: string | null, token: string) {
  await sendAuthEmail("reset", to, name, "/reset-password", token);
}
