import { redirect } from "next/navigation";
import { getCurrentUser } from "@/lib/auth/session";
import { DashboardShell } from "@/components/dashboard-shell";
import { studentNav } from "@/lib/nav";
import { getGovAccess } from "@/lib/queries/government";
import { ROLE_LABELS } from "@/lib/types";

export default async function DashboardLayout({ children }: { children: React.ReactNode }) {
  const user = await getCurrentUser();
  if (!user) redirect("/sign-in");
  const name = user.profile?.full_name || user.email;
  // People who hold a seat in student government get a way into the Government console.
  const access = await getGovAccess();
  return (
    <DashboardShell
      title="Student"
      nav={access?.seat || user.roles.includes("admin") ? studentNav() : []}
      userName={name}
      userEmail={user.email}
      roleLabel={ROLE_LABELS.student}
      switchLinks={[
        ...(user.roles.includes("admin") ? [{ href: "/admin", label: "Admin console" }] : []),
        ...(access?.seat ? [{ href: "/government", label: "Government console" }] : []),
      ]}
    >
      {children}
    </DashboardShell>
  );
}
