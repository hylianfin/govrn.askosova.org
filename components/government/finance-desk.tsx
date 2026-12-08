'use client';
import { useState, useTransition, type ReactNode } from 'react';
import { useRouter } from 'next/navigation';
import { Button } from '@/components/ui/button';
import { Tabs, TabsContent, TabsList, TabsTrigger } from '@/components/ui/tabs';
import { financeAction } from '@/lib/actions/finance';
import { money, schoolLabel, type Category, type Entry, type FinanceSchool, type InventoryItem, type Totals } from '@/lib/finance';
import { box, ErrorNote } from './ui';

function Field({ title, children }: { title: string; children: ReactNode }) {
  return <label className="grid gap-1.5 text-sm font-medium">{title}{children}</label>;
}
function Payment() {
  return <Field title="Payment method"><select name="method" className={box}><option value="cash">Cash</option><option value="card">Card (record only)</option><option value="other">Other</option></select></Field>;
}
function FinanceForm({ action, children, onSaved }: { action: Parameters<typeof financeAction>[0]; children: ReactNode; onSaved?: () => void }) {
  const [pending, start] = useTransition();
  const [error, setError] = useState<string | null>(null);
  const [success, setSuccess] = useState(false);
  const [request, setRequest] = useState<string | null>(null);
  const router = useRouter();
  return <form onSubmit={event => {
    event.preventDefault();
    if (pending) return;
    const form = event.currentTarget;
    const data = new FormData(form);
    const id = request ?? crypto.randomUUID(); setRequest(id);
    data.set('request_id', id); setError(null); setSuccess(false);
    start(async () => {
      try {
        const result = await financeAction(action, data);
        if (!result.ok) { setError(result.error); return; }
        setRequest(null); setSuccess(true); form.reset(); onSaved?.(); router.refresh();
      } catch { setError('Connection interrupted. Retry to confirm this transaction.'); }
    });
  }} className="space-y-4">
    <fieldset disabled={pending} className="space-y-4">{children}<Button type="submit" disabled={pending}>{pending ? 'Saving…' : action === 'sale' ? 'Complete sale' : 'Save'}</Button></fieldset>
    <ErrorNote message={error} />{success && <p role="status" className="text-sm text-success">Saved successfully.</p>}
  </form>;
}

export function FinanceDesk({ schools, manage, categories, items, entries, totals }: {
  schools: FinanceSchool[]; manage: FinanceSchool[]; categories: Category[]; items: InventoryItem[]; entries: Entry[]; totals: Totals[];
}) {
  const [school, setSchool] = useState(schools[0]);
  const [filter, setFilter] = useState('');
  const [selected, setSelected] = useState('');
  const [quantity, setQuantity] = useState(1);
  const allowed = manage.includes(school);
  const cats = categories.filter(c => c.school === school);
  const stock = items.filter(i => i.school === school);
  const item = stock.find(i => i.id === selected && i.active);
  const total = totals.find(t => t.school === school);
  const categoryOptions = cats.map(c => <option key={c.id} value={c.id}>{c.name}</option>);
  const schoolInput = <input type="hidden" name="school" value={school} />;
  const panel = 'rounded-xl border border-border bg-card p-5';
  return <div className="space-y-6">
    <div className="flex flex-wrap items-end justify-between gap-4"><Field title="School account"><select value={school} onChange={e => { setSchool(e.target.value as FinanceSchool); setSelected(''); setFilter(''); }} className={box}>{schools.map(s => <option key={s} value={s}>{schoolLabel[s]}</option>)}</select></Field><p className="text-sm text-muted-foreground">{allowed ? 'Treasurer access · USD' : 'View only · USD'}</p></div>
    <div className="grid gap-4 sm:grid-cols-3">{[['Current balance', total?.balance ?? 0], ['Money in', total?.money_in ?? 0], ['Money out', total?.money_out ?? 0]].map(([label, value]) => <div key={label} className={panel}><p className="text-sm text-muted-foreground">{label}</p><p className="mt-2 font-display text-3xl font-bold text-navy tabular-nums">{money(Number(value))}</p><p className="mt-2 text-xs text-muted-foreground">All recorded transactions</p></div>)}</div>
    {!allowed && <p className="rounded-md bg-muted p-3 text-sm">Your school’s executives and senators can review finances. Treasurers and administrators manage inventory and transactions.</p>}
    <Tabs defaultValue="ledger"><TabsList aria-label="Finances sections"><TabsTrigger value="ledger">Ledger</TabsTrigger><TabsTrigger value="pos">Point of sale</TabsTrigger><TabsTrigger value="inventory">Inventory</TabsTrigger></TabsList>
      <TabsContent value="ledger" className="space-y-5">
        {allowed && <section className={panel}><h2 className="mb-4 font-semibold">Record money in or out</h2><FinanceForm key={school} action="entry">{schoolInput}<div className="grid gap-4 sm:grid-cols-2 lg:grid-cols-4"><Field title="Direction"><select name="kind" className={box}><option value="income">Money in</option><option value="expense">Money out</option></select></Field><Field title="Amount (USD)"><input name="amount" type="number" min="0.01" max="1000000" step="0.01" required className={box} /></Field><Field title="Category"><select name="category_id" className={box}><option value="">General</option>{categoryOptions}</select></Field><Payment /></div><Field title="Description"><input name="note" required maxLength={500} placeholder="Donation, supplies, reimbursement…" className={box} /></Field></FinanceForm></section>}
        <section className={panel}><h2 className="font-semibold">Transaction history</h2><p className="mt-1 text-xs text-muted-foreground">Latest 200 records across your accessible accounts. Totals include the full history and existing event transactions.</p><div className="mt-4 overflow-x-auto"><table className="w-full text-left text-sm"><thead><tr className="border-b border-border text-muted-foreground"><th className="py-3 pr-4">Date</th><th className="pr-4">Description</th><th className="pr-4">Type</th><th className="pr-4">Payment</th><th className="text-right">Amount</th></tr></thead><tbody>{entries.filter(e => e.school === school).map(e => <tr key={e.id} className="border-b border-border"><td className="whitespace-nowrap py-3 pr-4">{new Date(e.created_at).toLocaleDateString('en-GB', { timeZone: 'Europe/Belgrade' })}</td><td className="min-w-48 pr-4">{e.note}{e.quantity > 1 && <span className="text-muted-foreground"> × {e.quantity}</span>}</td><td className="pr-4 capitalize">{e.kind.replaceAll('_', ' ')}</td><td className="pr-4 capitalize">{e.method}</td><td className="whitespace-nowrap text-right font-medium tabular-nums">{e.amount_cents >= 0 ? '+' : '−'}{money(Math.abs(e.amount_cents))}</td></tr>)}</tbody></table>{!entries.some(e => e.school === school) && <p className="py-8 text-sm text-muted-foreground">No transactions yet.</p>}</div></section>
      </TabsContent>
      <TabsContent value="pos"><div className="grid gap-5 lg:grid-cols-2"><section className={panel}><h2 className="font-semibold">Choose an item</h2><div className="my-4"><Field title="Category"><select value={filter} onChange={e => setFilter(e.target.value)} className={box}><option value="">All categories</option>{categoryOptions}</select></Field></div><div className="grid gap-3 sm:grid-cols-2">{stock.filter(i => i.active && (!filter || i.category_id === filter)).map(i => <button key={i.id} type="button" disabled={!allowed || i.stock === 0} aria-pressed={selected === i.id} onClick={() => { setSelected(i.id); setQuantity(1); }} className={`rounded-lg border p-4 text-left disabled:opacity-50 ${selected === i.id ? 'border-primary bg-primary/5' : 'border-border hover:bg-muted'}`}><span className="block font-medium">{i.name}</span><span className="mt-2 block text-primary">{money(i.price_cents)}</span><span className="mt-1 block text-xs text-muted-foreground">{i.kind} · {i.stock === null ? 'Unlimited' : `${i.stock} available`}</span></button>)}</div>{stock.filter(i => i.active).length === 0 && <p className="py-6 text-sm text-muted-foreground">Add items in Inventory to start selling.</p>}</section><section className={panel}><h2 className="mb-4 font-semibold">Checkout</h2>{item && allowed ? <FinanceForm key={`${school}:${item.id}`} action="sale" onSaved={() => setSelected('')}><input type="hidden" name="item" value={item.id} /><p className="font-medium">{item.name}</p><Field title="Quantity"><input name="quantity" type="number" min={1} max={Math.min(item.stock ?? 10000, 10000)} value={quantity} onChange={e => setQuantity(Number(e.target.value))} required className={box} /></Field><Payment /><p className="font-display text-3xl font-bold">{money(item.price_cents * quantity)}</p><p className="text-xs text-muted-foreground">Record payment after collecting it. This counter does not charge cards or issue admission tickets.</p></FinanceForm> : <p className="text-sm text-muted-foreground">{allowed ? 'Select an item to record a sale.' : 'Checkout is available to your school’s treasurer.'}</p>}</section></div></TabsContent>
      <TabsContent value="inventory" className="space-y-5">
        {allowed && <div className="grid gap-5 lg:grid-cols-3"><section className={panel}><h2 className="mb-4 font-semibold">Add category</h2><FinanceForm key={`category:${school}`} action="category">{schoolInput}<Field title="Category name"><input name="name" required maxLength={80} placeholder="Tickets, snacks, merchandise…" className={box} /></Field></FinanceForm></section><section className={`${panel} lg:col-span-2`}><h2 className="mb-4 font-semibold">Add inventory</h2>{cats.length ? <FinanceForm key={`item:${school}`} action="item">{schoolInput}<div className="grid gap-4 sm:grid-cols-2"><Field title="Item name"><input name="name" required maxLength={160} className={box} /></Field><Field title="Category"><select name="category_id" required className={box}>{categoryOptions}</select></Field><Field title="Type"><select name="kind" className={box}><option value="item">Physical item</option><option value="ticket">Event ticket</option><option value="service">Service</option></select></Field><Field title="Unit price (USD)"><input name="price" type="number" min="0" max="1000000" step="0.01" required className={box} /></Field><Field title="Opening stock (blank = unlimited)"><input name="stock" type="number" min="0" max="1000000" step="1" className={box} /></Field></div></FinanceForm> : <p className="text-sm text-muted-foreground">Create a category first.</p>}</section></div>}
        {cats.map(c => <section key={c.id} className={panel}><h2 className="mb-3 font-semibold">{c.name}</h2><div className="divide-y divide-border">{stock.filter(i => i.category_id === c.id).map(i => <div key={i.id} className="py-4"><div className="flex flex-wrap justify-between gap-3"><div><h3 className="font-medium">{i.name}{!i.active && ' · Archived'}</h3><p className="mt-1 text-sm text-muted-foreground">{i.kind} · {money(i.price_cents)} · {i.stock === null ? 'Unlimited stock' : `${i.stock} in stock`}</p></div></div>{allowed && <details className="mt-3 text-sm"><summary className="cursor-pointer text-primary">Manage stock & availability</summary><div className="mt-3"><FinanceForm action="stock"><input type="hidden" name="item" value={i.id} /><div className="grid gap-3 sm:grid-cols-2"><Field title="Add stock"><input type="number" name="add" min="0" max="1000000" defaultValue="0" readOnly={i.stock === null} className={box} /></Field><Field title="Availability"><select name="active" defaultValue={String(i.active)} className={box}><option value="true">On sale</option><option value="false">Archived</option></select></Field></div></FinanceForm></div></details>}</div>)}</div>{!stock.some(i => i.category_id === c.id) && <p className="text-sm text-muted-foreground">No items in this category yet.</p>}</section>)}{cats.length === 0 && !allowed && <p className="p-5 text-sm text-muted-foreground">No inventory categories yet.</p>}
      </TabsContent>
    </Tabs>
  </div>;
}
