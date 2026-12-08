"use server";

import { after } from "next/server";
import { z } from "zod";
import { homeForRoles } from "@/lib/nav";
import { getConfig } from "@/lib/config-server";
import { MAX_PASSWORD_LENGTH, burnPasswordTime } from "@/lib/auth/password";
import { createSession, destroyAllSessions } from "@/lib/auth/sessions";
import { sendPasswordResetEmail, sendVerificationEmail } from "@/lib/auth/mail";
import {
  checkPassword,
  consumeToken,
  createAccount,
  findProfileByEmail,
  getRoles,
  invalidateTokens,
  issueToken,
  markEmailVerified,
  peekToken,
  setPassword,
  type AuthProfile,
} from "@/lib/auth/service";

/**
 * Sign-in and sign-up use our own tables (profiles, user_credentials, auth_sessions, auth_tokens),
 * not Supabase Auth. On success the form gets `redirectTo` and does a full page load, so the
 * browser starts with a clean session instead of a stale one from the previous visitor.
 */
export type AuthState = { error?: string; success?: string; redirectTo?: string };

const text = (formData: FormData, name: string) => {
  const value = formData.get(name);
  return typeof value === "string" ? value : "";
};
const emailOf = (formData: FormData) => text(formData, "email").trim().toLowerCase();
const isEmail = (value: string) => value.length <= 254 && z.string().email().safeParse(value).success;

const passwordSchema = z
  .string()
  .min(8, "Your password must be at least 8 characters.")
  .max(MAX_PASSWORD_LENGTH, `Your password must be at most ${MAX_PASSWORD_LENGTH} characters.`)
  .regex(/[a-zA-Z]/, "Your password must include a letter.")
  .regex(/[0-9]/, "Your password must include a number.");

function safeNext(requested: string) {
  return requested.startsWith("/") && !requested.startsWith("//") && !requested.startsWith("/\\") ? requested : "";
}

async function landingPath(userId: string, requested: string) {
  const home = homeForRoles(await getRoles(userId));
  const safe = safeNext(requested);
  return !safe || (safe.startsWith("/dashboard") && home !== "/dashboard") ? home : safe;
}

/** Email delivery runs after the response, so how long a request takes never reveals whether an address is registered. */
function sendLater(task: () => Promise<void>) {
  after(async () => {
    try {
      await task();
    } catch (error) {
      console.error("[auth] email not sent:", error instanceof Error ? error.message : error);
    }
  });
}

function sendVerification(profile: Pick<AuthProfile, "id" | "email" | "full_name">) {
  sendLater(async () => {
    const token = await issueToken(profile.id, "verify_email");
    if (token) await sendVerificationEmail(profile.email, profile.full_name, token);
  });
}

function sendReset(profile: Pick<AuthProfile, "id" | "email" | "full_name">) {
  sendLater(async () => {
    const token = await issueToken(profile.id, "reset_password");
    if (token) await sendPasswordResetEmail(profile.email, profile.full_name, token);
  });
}

export async function signIn(_prev: AuthState | undefined, formData: FormData): Promise<AuthState> {
  const email = emailOf(formData);
  const password = text(formData, "password");
  if (!isEmail(email) || !password || password.length > MAX_PASSWORD_LENGTH) {
    return { error: "Please enter a valid email and password." };
  }

  const profile = await findProfileByEmail(email);
  const check = profile ? await checkPassword(profile.id, password) : (await burnPasswordTime(password), "none" as const);

  if (check === "locked") return { error: "Too many failed attempts. Wait 15 minutes, or use “Forgot password” to set a new one." };
  if (check !== "ok" || !profile) {
    // The same message whether the email is unknown or the password is wrong. The hint covers accounts
    // made before this sign-in system, which have no password yet and must set one by email.
    return { error: "Incorrect email or password. If your account is from before the sign-in update, use “Forgot password” to set a new password." };
  }
  // Only after the password is right do we say anything specific about the account.
  if (profile.account_status !== "active") return { error: "This account has been suspended. Contact an administrator." };
  if (!profile.email_verified) {
    sendVerification(profile);
    return { error: "Please verify your email first. We just sent you a new verification link." };
  }

  await createSession(profile.id);
  return { redirectTo: await landingPath(profile.id, text(formData, "next")) };
}

const signUpSchema = z
  .object({
    email: z.string().refine(isEmail, "Enter a valid email address."),
    password: passwordSchema,
    confirmPassword: z.string(),
    fullName: z.string().trim().min(2, "Enter your full name.").max(120),
  })
  .refine((data) => data.password === data.confirmPassword, { message: "Passwords do not match.", path: ["confirmPassword"] });

const CHECK_EMAIL = "Check your inbox. We sent a link to confirm your email address. It works for 24 hours.";

export async function signUp(_prev: AuthState | undefined, formData: FormData): Promise<AuthState> {
  const parsed = signUpSchema.safeParse({
    email: emailOf(formData),
    password: text(formData, "password"),
    confirmPassword: text(formData, "confirmPassword"),
    fullName: text(formData, "fullName"),
  });
  if (!parsed.success) return { error: parsed.error.issues[0]?.message ?? "Please check your details and try again." };

  const { email, password, fullName } = parsed.data;
  const domain = email.split("@").pop() ?? "";
  const { emailDomains } = await getConfig();
  if (emailDomains.length > 0 && !emailDomains.some((d) => domain === d.toLowerCase() || domain.endsWith("." + d.toLowerCase()))) {
    return { error: `Only ${emailDomains.join(", ")} email addresses can sign up.` };
  }

  // Every outcome below gives the same answer, so this form cannot be used to find out who is registered.
  const existing = await findProfileByEmail(email);
  if (!existing) {
    const id = await createAccount(email, fullName, password);
    if (!id) return { error: "We could not create your account. Please try again." };
    sendVerification({ id, email, full_name: fullName });
  } else if (!existing.email_verified && existing.account_status === "active") {
    // Nobody has proven they own this address yet, so the pending sign-up is replaced by this one.
    await setPassword(existing.id, password);
    await invalidateTokens(existing.id, "verify_email");
    sendVerification({ ...existing, full_name: fullName });
  } else {
    // A real account already uses this address. Never touch it; email the owner a way to set a password instead.
    await burnPasswordTime(password);
    sendReset(existing);
  }
  return { success: CHECK_EMAIL };
}

export async function verifyEmail(_prev: AuthState | undefined, formData: FormData): Promise<AuthState> {
  const token = text(formData, "token");
  const password = text(formData, "password");
  if (!password) return { error: "Enter the password you chose when you signed up." };

  const pending = await peekToken(token, "verify_email");
  if (!pending) return { error: "This link has expired or was already used. Sign in to get a new one." };

  // The link alone does not finish sign-up: whoever clicks it must also know the password. This stops
  // someone from registering another person's address with their own password and having it verified.
  const check = await checkPassword(pending.userId, password);
  if (check === "locked") return { error: "Too many attempts. Wait 15 minutes and try again." };
  if (check !== "ok") return { error: "That is not the password you chose when you signed up." };

  if (!(await consumeToken(token, "verify_email"))) return { error: "This link has expired or was already used. Sign in to get a new one." };
  await markEmailVerified(pending.userId);
  await createSession(pending.userId);
  return { redirectTo: await landingPath(pending.userId, "") };
}

export async function requestPasswordReset(_prev: AuthState | undefined, formData: FormData): Promise<AuthState> {
  const email = emailOf(formData);
  if (!isEmail(email)) return { error: "Enter a valid email address." };

  const profile = await findProfileByEmail(email);
  if (profile && profile.account_status === "active") sendReset(profile);
  return { success: "If an account exists for that address, we emailed a link to set a new password. It works for one hour." };
}

export async function resetPassword(_prev: AuthState | undefined, formData: FormData): Promise<AuthState> {
  const password = passwordSchema.safeParse(text(formData, "password"));
  if (!password.success) return { error: password.error.issues[0]?.message ?? "Choose a stronger password." };
  if (password.data !== text(formData, "confirmPassword")) return { error: "Passwords do not match." };

  const used = await consumeToken(text(formData, "token"), "reset_password");
  if (!used) return { error: "This link has expired or was already used. Request a new one." };

  if (!(await setPassword(used.userId, password.data))) return { error: "We could not save your password. Request a new link and try again." };
  // Opening the link proves the person controls this inbox, so the address counts as verified.
  await markEmailVerified(used.userId);
  await invalidateTokens(used.userId, "reset_password");
  await destroyAllSessions(used.userId);
  return { redirectTo: "/sign-in?reset=1" };
}
