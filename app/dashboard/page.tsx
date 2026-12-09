import Link from "next/link";
import { getGovAccess } from "@/lib/queries/government";
import { getCurrentUser } from "@/lib/auth/session";

export default async function DashboardPage() {
  const user = await getCurrentUser();
  const access = await getGovAccess();
  const admin = user?.roles.includes("admin");
  return (
    <section className="space-y-4 p-6">
      <h1 className="text-3xl font-bold">Dashboard</h1>
      <p><Link className="font-semibold text-primary underline" href="/feedback">Share student feedback</Link></p>
      {admin || access?.seat ? (
        <div className="space-y-3">
          <p>Choose a console to get started.</p>
          {admin && <p><Link className="font-semibold text-primary underline" href="/admin">Admin console</Link></p>}
          {access?.seat && <p><Link className="font-semibold text-primary underline" href="/government">Government console</Link></p>}
        </div>
      ) : (
        <p>Your account is active. Your dashboard will show available tools once an administrator assigns you a role.</p>
      )}
    </section>
  );
}
