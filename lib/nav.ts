import type { Role } from "@/lib/types";

export type NavIcon =
  | "home" | "user" | "file" | "users" | "megaphone" | "bell"
  | "check" | "vote" | "settings" | "shield" | "log" | "calendar" | "list" | "trophy" | "form" | "scale" | "building";

export interface NavItem { href: string; label: string; icon: NavIcon; group?: string }

export function studentNav(): NavItem[] {
  return [
    { href: "/", label: "Home", icon: "home", group: "Home" },
    { href: "/vote", label: "Student Votes", icon: "vote", group: "Election" },
  ];
}

export function adminNav(): NavItem[] {
  return [
    { href: "/admin", label: "Overview", icon: "home", group: "Home" },
    { href: "/admin/candidates", label: "Candidates", icon: "users", group: "Election" },
    { href: "/admin/announcements", label: "Announcements", icon: "megaphone", group: "Election" },
    { href: "/admin/election-results", label: "Counting", icon: "trophy", group: "Election" },
    { href: "/admin/integrity", label: "Totals & signatures", icon: "scale", group: "Election" },
    { href: "/admin/ballot-history", label: "Ballot History", icon: "log", group: "Election" },
    { href: "/admin/attendance", label: "Attendance", icon: "calendar", group: "Election" },
    { href: "/admin/users", label: "Users", icon: "users", group: "System" },
    { href: "/admin/audit-logs", label: "Audit Logs", icon: "log", group: "System" },
    { href: "/admin/settings", label: "Settings", icon: "settings", group: "System" },
  ];
}

// Student government: meetings, the roster and the secretary's records.
export function governmentNav(): NavItem[] {
  return [
    { href: "/government", label: "Overview", icon: "home", group: "Home" },
    { href: "/government/meetings", label: "Meetings", icon: "calendar", group: "Operations" },
    { href: "/government/members", label: "Members", icon: "users", group: "Operations" },
    { href: "/government/actions", label: "Action items", icon: "list", group: "Operations" },
    { href: "/government/feedback", label: "Student feedback", icon: "file", group: "Operations" },
    { href: "/government/finances", label: "Finances", icon: "list", group: "Operations" },
  ];
}

export function homeForRoles(roles: Role[]) {
  if (roles.includes("admin")) return "/admin";
  return "/dashboard";
}

// Administrators use both consoles: Admin (setup) and Government (meetings, members, minutes).
export function consoleLinks(roles: Role[]) {
  const links: { href: string; label: string }[] = [];
  if (roles.includes("admin")) {
    links.push({ href: "/admin", label: "Admin console" });
    links.push({ href: "/government", label: "Government console" });
  }
  return links;
}

export function navForRoles(roles: Role[]) {
  if (roles.includes("admin")) return { title: "Admin", nav: adminNav(), label: "Administrator" };
  return { title: "Student", nav: studentNav(), label: "Student" };
}
