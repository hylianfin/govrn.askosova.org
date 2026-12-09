"use client";

import { useActionState } from "react";
import Link from "next/link";
import { ArrowRight, KeyRound, Lock, Mail, MailCheck, ShieldCheck } from "lucide-react";
import { Button } from "@/components/ui/button";
import { AuthShell, AuthHeading } from "@/components/auth/auth-shell";
import { AuthError, AuthField, AuthNotice, PasswordField } from "@/components/auth/fields";
import { useHardRedirect } from "@/components/auth/use-hard-redirect";
import { requestPasswordReset, resetPassword, verifyEmail } from "@/lib/auth/actions";
import { useConfig } from "@/components/config-provider";

const points = [
  { icon: MailCheck, title: "Email checked", desc: "Links go only to the address on the account, and each works once." },
  { icon: KeyRound, title: "Your password, your choice", desc: "Nobody at the school can see it. Staff can only send you a reset link." },
  { icon: ShieldCheck, title: "Signed out elsewhere", desc: "Setting a new password ends every other session on your account." },
];

const submitClass = "h-13 w-full rounded-sm bg-[#0003dc] text-sm font-semibold tracking-normal text-white hover:bg-[#0003b5]";

export function ForgotPasswordForm() {
  const [state, action, pending] = useActionState(requestPasswordReset, undefined);
  const cfg = useConfig();
  return (
    <AuthShell eyebrow="Account help" heading="Locked out? No problem." points={points}>
      <AuthHeading eyebrow="Forgot password" title="Reset it">
        Enter your school email and we will send you a link to set a new password.
      </AuthHeading>
      <form action={action} className="space-y-5">
        <AuthNotice message={state?.success} />
        <AuthField id="email" label="School email" type="email" icon={Mail} required autoComplete="email" placeholder={`name@${cfg.emailDomains[0] ?? "school.org"}`} />
        <AuthError message={state?.error} />
        <Button type="submit" size="lg" disabled={pending} className={submitClass}>
          {pending ? "Sending…" : (<>Email me a link <ArrowRight className="h-4 w-4" aria-hidden /></>)}
        </Button>
      </form>
      <p className="mt-8 text-center text-sm text-muted-foreground">
        <Link href="/sign-in" className="font-semibold text-primary underline-offset-4 hover:underline">Back to sign in</Link>
      </p>
    </AuthShell>
  );
}

export function ResetPasswordForm({ token }: { token: string }) {
  const [state, action, pending] = useActionState(resetPassword, undefined);
  useHardRedirect(state?.redirectTo);
  const busy = pending || Boolean(state?.redirectTo);
  return (
    <AuthShell eyebrow="Account help" heading="Choose a new password." points={points}>
      <AuthHeading eyebrow="New password" title="Set it">
        Pick a password you have not used elsewhere.
      </AuthHeading>
      <form action={action} className="space-y-5">
        <input type="hidden" name="token" value={token} />
        <PasswordField label="New password" icon={Lock} required minLength={8} autoComplete="new-password" hint="Use at least 8 characters, including a letter and a number." />
        <PasswordField id="confirmPassword" label="Confirm new password" icon={Lock} required minLength={8} autoComplete="new-password" />
        <AuthError message={state?.error} />
        <Button type="submit" size="lg" disabled={busy} className={submitClass}>
          {busy ? "Saving…" : (<>Save password <ArrowRight className="h-4 w-4" aria-hidden /></>)}
        </Button>
      </form>
      {state?.error ? (
        <p className="mt-8 text-center text-sm text-muted-foreground">
          <Link href="/forgot-password" className="font-semibold text-primary underline-offset-4 hover:underline">Request a new link</Link>
        </p>
      ) : null}
    </AuthShell>
  );
}

export function VerifyEmailForm({ token }: { token: string }) {
  const [state, action, pending] = useActionState(verifyEmail, undefined);
  useHardRedirect(state?.redirectTo);
  const busy = pending || Boolean(state?.redirectTo);
  return (
    <AuthShell eyebrow="Almost there" heading="Confirm it is you." points={points}>
      <AuthHeading eyebrow="Verify email" title="One last step">
        Enter the password you chose when you signed up to confirm your email address and sign in.
      </AuthHeading>
      <form action={action} className="space-y-5">
        <input type="hidden" name="token" value={token} />
        <PasswordField icon={Lock} required autoComplete="current-password" />
        <AuthError message={state?.error} />
        <Button type="submit" size="lg" disabled={busy} className={submitClass}>
          {busy ? "Verifying…" : (<>Verify and sign in <ArrowRight className="h-4 w-4" aria-hidden /></>)}
        </Button>
      </form>
      <p className="mt-8 text-center text-sm text-muted-foreground">
        <Link href="/sign-in" className="font-semibold text-primary underline-offset-4 hover:underline">Back to sign in</Link>
      </p>
    </AuthShell>
  );
}
