'use server';
import { z } from 'zod';
import { revalidatePath } from 'next/cache';
import { createClient } from '@/lib/supabase/server';
import { getAuthUser } from "@/lib/auth/session";
import type { GResult } from '@/lib/actions/government';

const school = z.enum(['hs','ms','joint']);
const amount = z.coerce.number().finite().min(0).max(1000000).transform(n => Math.round(n * 100));
const categorySchema = z.object({ school, name: z.string().trim().min(1).max(80) });
const itemSchema = z.object({ school, name: z.string().trim().min(1).max(160), category_id: z.string().uuid(), kind: z.enum(['item','ticket','service']), price: amount, stock: z.union([z.literal('').transform(() => null), z.coerce.number().int().min(0).max(1000000)]) });
const entrySchema = z.object({ school, kind: z.enum(['income','expense']), amount: amount.refine(n => n > 0), category_id: z.union([z.literal(''),z.string().uuid()]), method: z.enum(['cash','card','other']), note: z.string().trim().min(1).max(500), request_id: z.string().uuid() });

export async function financeAction(action: 'category' | 'item' | 'entry' | 'sale' | 'stock', form: FormData): Promise<GResult> {
  const db = await createClient();
  const user = await getAuthUser();
  if (!user) return { ok: false, error: 'Sign in to manage finances.' };
  try {
    const raw = Object.fromEntries(form);
    let result;
    if (action === 'category') {
      result = await db.from('finance_categories').insert(categorySchema.parse(raw));
    } else if (action === 'item') {
      const { price, ...item } = itemSchema.parse(raw);
      result = await db.from('finance_items').insert({ ...item, price_cents: price });
    } else if (action === 'entry') {
      const v = entrySchema.parse(raw);
      result = await db.rpc('finance_record', { p_school: v.school, p_kind: v.kind, p_amount: v.amount, p_category: v.category_id || null, p_method: v.method, p_note: v.note, p_request: v.request_id });
    } else if (action === 'sale') {
      const v = z.object({ item: z.string().uuid(), quantity: z.coerce.number().int().min(1).max(10000), method: z.enum(['cash','card','other']), request_id: z.string().uuid() }).parse(raw);
      result = await db.rpc('finance_sell', { p_item: v.item, p_quantity: v.quantity, p_method: v.method, p_request: v.request_id });
    } else if (action === 'stock') {
      const v = z.object({ item: z.string().uuid(), add: z.coerce.number().int().min(0).max(1000000), active: z.enum(['true','false']) }).parse(raw);
      result = await db.rpc('finance_adjust_item', { p_item: v.item, p_add: v.add, p_active: v.active === 'true' });
    } else return { ok: false, error: 'Unknown finance action.' };
    if (result.error) return { ok: false, error: result.error.message };
    revalidatePath('/government', 'layout');
    return { ok: true };
  } catch (error) {
    return { ok: false, error: error instanceof z.ZodError ? error.issues[0].message : 'Could not save. Please try again.' };
  }
}
