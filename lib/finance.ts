export type FinanceSchool = 'hs' | 'ms' | 'joint';
export type Category = { id: string; school: FinanceSchool; name: string };
export type InventoryItem = { id: string; school: FinanceSchool; category_id: string; name: string; kind: string; price_cents: number; stock: number | null; active: boolean };
export type Entry = { id: string; school: FinanceSchool; kind: string; amount_cents: number; quantity: number; method: string; note: string; created_at: string };
export type Totals = { school: FinanceSchool; money_in: number; money_out: number; balance: number };
export const schoolLabel = { hs: 'High School', ms: 'Middle School', joint: 'Joint' };
// Preserve the currency used by the existing treasury records.
export const money = (cents: number) => new Intl.NumberFormat('en-US', { style: 'currency', currency: 'USD' }).format(cents / 100);
