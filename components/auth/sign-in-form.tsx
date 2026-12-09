"use client";

import { useActionState } from "react";
import Link from "next/link";
import { ArrowRight, ClipboardList, Lock, Mail, ShieldCheck, Vote } from "lucide-react";
import { Button } from "@/components/ui/button";
import { AuthShell, AuthHeading } from "@/components/auth/auth-shell";
import { AuthError, AuthField, AuthNotice, PasswordField } from "@/components/auth/fields";
import { useHardRedirect } from "@/components/auth/use-hard-redirect";
import { signIn } from "@/lib/auth/actions";
import { useConfig } from "@/components/config-provider";

const points = [
  { icon: ClipboardList, title: "Student polls", desc: "Take part in the votes your student government opens to the school." },
  { icon: ShieldCheck, title: "Counts that are checked", desc: "Every ballot is counted twice over and checked against the signatures." },
  { icon: Vote, title: "One school, one vote", desc: "Results are published once the count is confirmed." },
];

export function SignInForm({ next, notice }: { next: string; notice?: string }) {
  const [state, action, pending] = useActionState(signIn, undefined);
  useHardRedirect(state?.redirectTo);
  const busy = pending || Boolean(state?.redirectTo);
  const cfg = useConfig();
  const sample = `name@${cfg.emailDomains[0] ?? "school.org"}`;
  return (
    <AuthShell eyebrow="Welcome back" heading="Your voice. Your school." points={points}>
      <AuthHeading eyebrow="Sign in" title="Welcome back">
        Use your school account to access the platform.
      </AuthHeading>

      <form action={action} className="space-y-5">
        <input type="hidden" name="next" value={next} />
        <AuthNotice message={notice} />
        <AuthField id="email" label="School email" type="email" icon={Mail} required autoComplete="email" placeholder={sample} />
        <div className="space-y-2">
          <PasswordField icon={Lock} required autoComplete="current-password" />
          <div className="text-right">
            <Link href="/forgot-password" className="text-sm font-semibold text-primary underline-offset-4 hover:underline">Forgot password?</Link>
          </div>
        </div>
        <AuthError message={state?.error} />
        <Button
          type="submit"
          size="lg"
          disabled={busy}
          className="h-13 w-full rounded-sm bg-[#0003dc] text-sm font-semibold tracking-normal text-white hover:bg-[#0003b5]"
        >
          {busy ? "Signing in…" : (<>Sign in <ArrowRight className="h-4 w-4" aria-hidden /></>)}
        </Button>
      </form>

      <p className="mt-8 text-center text-sm text-muted-foreground">
        Don&apos;t have an account?{" "}
        <Link href="/sign-up" className="font-semibold text-primary underline-offset-4 hover:underline">Sign up</Link>
      </p>
    </AuthShell>
  );
}
