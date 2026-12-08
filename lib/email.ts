import "server-only";

import { Resend } from "resend";

let client: Resend | undefined;

export function getResend() {
  const apiKey = process.env.RESEND_API_KEY;
  if (!apiKey) throw new Error("RESEND_API_KEY is not configured.");
  return (client ??= new Resend(apiKey));
}

/** Call only from trusted server code after authorizing the recipient and content. */
export async function sendEmail(message: {
  to: string | string[];
  subject: string;
  text: string;
  html?: string;
}, idempotencyKey?: string) {
  const from = process.env.RESEND_FROM_EMAIL;
  if (!from) throw new Error("RESEND_FROM_EMAIL is not configured.");
  const { data, error } = await getResend().emails.send(
    { ...message, from },
    idempotencyKey ? { idempotencyKey } : undefined,
  );
  if (error) throw new Error(`Email delivery failed: ${error.message}`);
  if (!data) throw new Error("Email provider returned no delivery ID.");
  return data;
}
