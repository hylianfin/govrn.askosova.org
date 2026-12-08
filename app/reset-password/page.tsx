import type { Metadata } from "next";
import { redirect } from "next/navigation";
import { ResetPasswordForm } from "@/components/auth/account-recovery-forms";

// The link carries a one-time token, so keep it out of the Referer header of anything this page loads.
export const metadata: Metadata = { referrer: "origin" };

export default async function ResetPasswordPage({ searchParams }: { searchParams: Promise<{ [key: string]: string | string[] | undefined }> }) {
  const { token } = await searchParams;
  const value = Array.isArray(token) ? token[0] : token;
  if (!value) redirect("/forgot-password");
  return <ResetPasswordForm token={value} />;
}
