import { redirect } from "next/navigation";
import { getCurrentUser } from "@/lib/auth/session";
import { homeForRoles } from "@/lib/nav";
import { SignInForm } from "@/components/auth/sign-in-form";

type SearchParams = Promise<{ [key: string]: string | string[] | undefined }>;

const first = (value: string | string[] | undefined) => (Array.isArray(value) ? value[0] : value) ?? "";

export default async function SignInPage({ searchParams }: { searchParams: SearchParams }) {
  const params = await searchParams;
  // Someone who is already signed in has no use for this page.
  const user = await getCurrentUser();
  if (user) redirect(homeForRoles(user.roles));

  const requested = first(params.next);
  const next = requested.startsWith("/") && !requested.startsWith("//") && !requested.startsWith("/\\") ? requested : "/dashboard";
  const notice = first(params.reset) === "1" ? "Your password was updated. Sign in with the new one." : undefined;
  return <SignInForm next={next} notice={notice} />;
}
