import type { Role } from "@/lib/types";

export const ALL_ROLES: Role[] = ["student", "admin"];

export const ROLE_INFO: Record<Role, { label: string; description: string; variant: "secondary" | "success" | "warning" | "info" | "default" }> = {
  student: { label: "Student", description: "Signs in, takes part in student votes and, when seated, student government.", variant: "secondary" },
  admin: { label: "Administrator", description: "Runs the election: counts ballots, checks the totals, and manages candidates, announcements, settings and users.", variant: "default" },
};
