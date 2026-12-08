"use server";

import { revalidatePath } from "next/cache";
import { createClient } from "@/lib/supabase/server";
import { getAuthUser } from "@/lib/auth/session";
import { createAdminClient } from "@/lib/supabase/admin";
import { ALL_ROLES } from "@/lib/roles";
import type { Role } from "@/lib/types";

export type RoleResult = { ok: true } | { ok: false; error: string };

async function adminActor() {
  const supabase = await createClient();
  const user = await getAuthUser();
  if (!user) return null;
  const { data: mine } = await supabase.from("user_roles").select("role").eq("user_id", user.id).eq("role", "admin").maybeSingle();
  return mine ? { id: user.id, supabase } : null;
}

export async function setUserRole(targetId: string, role: Role, enabled: boolean): Promise<RoleResult> {
  const actor = await adminActor();
  if (!actor) return { ok: false, error: "Only administrators can change roles." };
  const { supabase } = actor;
  if (!ALL_ROLES.includes(role)) return { ok: false, error: "Unknown role." };

  if (!enabled && role === "admin") {
    if (targetId === actor.id) return { ok: false, error: "You can't remove your own admin role. Ask another administrator." };
    const { count } = await supabase.from("user_roles").select("*", { count: "exact", head: true }).eq("role", "admin");
    if ((count ?? 0) <= 1) return { ok: false, error: "There must always be at least one administrator." };
  }

  const { error } = enabled
    ? await supabase.from("user_roles").upsert({ user_id: targetId, role }, { onConflict: "user_id,role" })
    : await supabase.from("user_roles").delete().eq("user_id", targetId).eq("role", role);
  if (error) return { ok: false, error: error.message };

  await supabase.from("audit_logs").insert({ actor_id: actor.id, action: enabled ? "role.granted" : "role.revoked", entity_type: "user", entity_id: targetId, metadata: { role } });
  revalidatePath("/admin/users");
  revalidatePath("/admin");
  return { ok: true };
}

export async function setAccountStatus(targetId: string, status: "active" | "suspended"): Promise<RoleResult> {
  const actor = await adminActor();
  if (!actor) return { ok: false, error: "Only administrators can manage accounts." };
  if (targetId === actor.id && status === "suspended") return { ok: false, error: "You cannot suspend your own account." };
  const { error } = await createAdminClient().from("profiles").update({ account_status: status }).eq("id", targetId);
  if (error) return { ok: false, error: error.message };
  await actor.supabase.from("audit_logs").insert({ actor_id: actor.id, action: `account.${status}`, entity_type: "user", entity_id: targetId, metadata: {} });
  revalidatePath("/admin/users");
  return { ok: true };
}

export async function setEmailVerified(targetId: string, verified: boolean): Promise<RoleResult> {
  const actor = await adminActor();
  if (!actor) return { ok: false, error: "Only administrators can manage accounts." };
  const { error } = await createAdminClient().from("profiles").update({ email_verified: verified }).eq("id", targetId);
  if (error) return { ok: false, error: error.message };
  await actor.supabase.from("audit_logs").insert({ actor_id: actor.id, action: verified ? "account.email_verified" : "account.email_unverified", entity_type: "user", entity_id: targetId, metadata: {} });
  revalidatePath("/admin/users");
  return { ok: true };
}
