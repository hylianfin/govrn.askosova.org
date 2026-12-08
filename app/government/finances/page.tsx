import { PageHeader, EmptyState } from '@/components/dashboard/primitives';
import { FinanceDesk } from '@/components/government/finance-desk';
import { createClient } from '@/lib/supabase/server';
import { getGovAccess } from '@/lib/queries/government';
import type { FinanceSchool, Category, InventoryItem, Entry, Totals } from '@/lib/finance';
export const dynamic = 'force-dynamic';
export default async function FinancesPage() {
  const [access, db] = await Promise.all([getGovAccess(), createClient()]);
  if (!access?.canSee) return <EmptyState>Sign in with a government account to view finances.</EmptyState>;
  const all: FinanceSchool[] = ['hs','ms','joint'];
  const permissions = await Promise.all(all.map(async school => {
    const [view, edit] = await Promise.all([db.rpc('can_view_finance', { uid: access.user.id, school_key: school }), db.rpc('can_manage_finance_for_school', { uid: access.user.id, school_key: school })]);
    return { school, view: !!view.data, edit: !!edit.data };
  }));
  const schools = permissions.filter(p => p.view).map(p => p.school);
  const manage = permissions.filter(p => p.edit).map(p => p.school);
  const [categories, items, entries, totals] = await Promise.all([
    db.from('finance_categories').select('*').order('name'), db.from('finance_items').select('*').order('name'),
    db.from('finance_ledger').select('*').order('created_at', { ascending: false }).limit(200), db.rpc('finance_totals'),
  ]);
  const failed = [categories, items, entries, totals].some(r => r.error);
  return <div className="space-y-6"><PageHeader eyebrow="Operations" title="Finances" description="Track money in and out, record sales, and manage your school’s inventory." />{failed ? <EmptyState>Finances could not be loaded. Confirm the finance migration is installed and try again.</EmptyState> : schools.length ? <FinanceDesk schools={schools} manage={manage} categories={categories.data as Category[]} items={items.data as InventoryItem[]} entries={entries.data as Entry[]} totals={totals.data as Totals[]} /> : <EmptyState>Your account does not have access to school finances.</EmptyState>}</div>;
}
