import { cache } from "react";
import { createClient } from "@/lib/supabase/server";
import { getSession } from "@/lib/auth/sessions";
import type { Role, Profile } from "@/lib/types";

/** Who is signed in (id and email only), without loading their profile. Cached per request. */
export const getAuthUser = cache(async () => {
  const session = await getSession();
  return session ? { id: session.userId, email: session.email } : null;
});

// Cached per request so layouts and pages share one lookup instead of repeating it.
export const getCurrentUser = cache(async () => {
  const session = await getSession();
  if (!session) return null;
  const id = session.userId;
  const supabase = await createClient();

  const [{ data: profile }, { data: roles }] = await Promise.all([
    supabase.from("profiles").select("*").eq("id", id).maybeSingle(),
    supabase.from("user_roles").select("role").eq("user_id", id),
  ]);

  return {
    id,
    email: session.email,
    profile: (profile as Profile | null) ?? null,
    roles: (roles ?? []).map((r: { role: Role }) => r.role as Role),
  };
});

export function hasRole(roles: Role[], ...allowed: Role[]) {
  return allowed.some((r) => roles.includes(r));
}

export function isAdmin(roles: Role[]) { return roles.includes("admin"); }
// There is one running role: administrators do everything that used to be split between staff and admins.
export function isStaff(roles: Role[]) { return roles.includes("admin"); }
