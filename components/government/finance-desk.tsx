'use client';
import { useState, useTransition, type ReactNode } from 'react';
import { useRouter } from 'next/navigation';
import { ArrowDownLeft, ArrowUpRight, Landmark, Search, ShieldCheck, ShoppingBag, Ticket, Package, Sparkles, Minus, Plus, CreditCard } from 'lucide-react';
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
  const [productSearch, setProductSearch] = useState('');
  const [search, setSearch] = useState('');
  const [direction, setDirection] = useState('all');
  const allowed = manage.includes(school);
  const cats = categories.filter(c => c.school === school);
  const stock = items.filter(i => i.school === school);
  const item = stock.find(i => i.id === selected && i.active);
  const products = stock.filter(i => i.active && (!filter || i.category_id === filter) && i.name.toLowerCase().includes(productSearch.trim().toLowerCase()));
  const total = totals.find(t => t.school === school);
  const schoolEntries = entries.filter(e => e.school === school);
  const visibleEntries = schoolEntries.filter(e => {
    const query = search.trim().toLowerCase();
    return (!query || `${e.note} ${e.method} ${e.kind}`.toLowerCase().includes(query)) &&
      (direction === 'all' || (direction === 'in' ? e.amount_cents >= 0 : e.amount_cents < 0));
  });
  const categoryOptions = cats.map(c => <option key={c.id} value={c.id}>{c.name}</option>);
  const schoolInput = <input type="hidden" name="school" value={school} />;
  const panel = 'rounded-xl border border-border bg-card p-5';
  return <div className="space-y-6">
    <div className="flex flex-wrap items-end justify-between gap-4 rounded-xl border border-border bg-card px-5 py-4"><div className="min-w-48"><Field title="School account"><select value={school} onChange={e => { setSchool(e.target.value as FinanceSchool); setSelected(''); setFilter(''); setSearch(''); setDirection('all'); }} className={`${box} w-full`}>{schools.map(s => <option key={s} value={s}>{schoolLabel[s]}</option>)}</select></Field></div><div className="flex items-center gap-2 text-sm text-muted-foreground"><ShieldCheck className="h-4 w-4" aria-hidden="true" />{allowed ? 'Can manage this account' : 'View-only access'} <span aria-hidden="true">·</span> USD</div></div>
    <div className="grid gap-4 md:grid-cols-3">{[
      { label: 'Current balance', value: total?.balance ?? 0, icon: Landmark, description: 'Money in minus money out', primary: true },
      { label: 'Money in', value: total?.money_in ?? 0, icon: ArrowDownLeft, description: 'Total recorded income', primary: false },
      { label: 'Money out', value: total?.money_out ?? 0, icon: ArrowUpRight, description: 'Total recorded expenses', primary: false },
    ].map(({ label, value, icon: Icon, description, primary }) => <div key={label} className={primary ? 'rounded-xl bg-navy p-5 text-white' : panel}><div className="flex items-center justify-between gap-3"><p className={`text-sm font-medium ${primary ? 'text-white/75' : 'text-muted-foreground'}`}>{label}</p><Icon className={`h-5 w-5 ${primary ? 'text-white/75' : 'text-primary'}`} aria-hidden="true" /></div><p className={`mt-4 font-display text-3xl font-bold tabular-nums ${primary ? 'text-white' : 'text-navy'}`}>{money(Number(value))}</p><p className={`mt-2 text-xs ${primary ? 'text-white/70' : 'text-muted-foreground'}`}>{description}</p></div>)}</div>
    <p className="rounded-lg border border-border bg-muted/50 px-4 py-3 text-sm text-muted-foreground">{allowed ? 'Record income and expenses after they are authorized. This page keeps the financial record; it does not approve or transfer money.' : 'You can review this account. Your school’s executive team can manage transactions and inventory.'}</p>
    <Tabs defaultValue="ledger"><TabsList aria-label="Finances sections"><TabsTrigger value="ledger">Ledger</TabsTrigger><TabsTrigger value="pos">Point of sale</TabsTrigger><TabsTrigger value="inventory">Inventory</TabsTrigger></TabsList>
      <TabsContent value="ledger" className="space-y-5">
        {allowed && <section className={panel}><h2 className="mb-4 font-semibold">Record money in or out</h2><FinanceForm key={school} action="entry">{schoolInput}<div className="grid gap-4 sm:grid-cols-2 lg:grid-cols-4"><Field title="Direction"><select name="kind" className={box}><option value="income">Money in</option><option value="expense">Money out</option></select></Field><Field title="Amount (USD)"><input name="amount" type="number" min="0.01" max="1000000" step="0.01" required className={box} /></Field><Field title="Category"><select name="category_id" className={box}><option value="">General</option>{categoryOptions}</select></Field><Payment /></div><Field title="Description"><input name="note" required maxLength={500} placeholder="Donation, supplies, reimbursement…" className={box} /></Field></FinanceForm></section>}
        <section className={panel}><div className="flex flex-wrap items-start justify-between gap-3"><div><h2 className="font-semibold">Transaction history</h2><p className="mt-1 text-xs text-muted-foreground">Latest 200 records across accessible accounts. Totals include the full history.</p></div><span className="rounded-full bg-muted px-3 py-1 text-xs font-medium text-muted-foreground">{schoolEntries.length} shown for {schoolLabel[school]}</span></div><div className="mt-5 grid gap-3 sm:grid-cols-[1fr_auto]"><label className="relative block"><span className="sr-only">Search transactions</span><Search aria-hidden="true" className="pointer-events-none absolute left-3 top-3 h-4 w-4 text-muted-foreground" /><input type="search" value={search} onChange={e => setSearch(e.target.value)} placeholder="Search transactions" className={`${box} w-full pl-9`} /></label><label><span className="sr-only">Filter by direction</span><select value={direction} onChange={e => setDirection(e.target.value)} className={`${box} w-full`}><option value="all">All transactions</option><option value="in">Money in</option><option value="out">Money out</option></select></label></div><div className="mt-4 overflow-x-auto"><table className="w-full text-left text-sm"><thead><tr className="border-b border-border text-muted-foreground"><th className="py-3 pr-4">Date</th><th className="pr-4">Description</th><th className="pr-4">Type</th><th className="pr-4">Payment</th><th className="text-right">Amount</th></tr></thead><tbody>{visibleEntries.map(e => <tr key={e.id} className="border-b border-border"><td className="whitespace-nowrap py-3 pr-4">{new Date(e.created_at).toLocaleDateString('en-GB', { timeZone: 'Europe/Belgrade' })}</td><td className="min-w-48 pr-4">{e.note}{e.quantity > 1 && <span className="text-muted-foreground"> × {e.quantity}</span>}</td><td className="pr-4 capitalize">{e.kind.replaceAll('_', ' ')}</td><td className="pr-4 capitalize">{e.method}</td><td className="whitespace-nowrap text-right font-medium tabular-nums">{e.amount_cents >= 0 ? '+' : '−'}{money(Math.abs(e.amount_cents))}</td></tr>)}</tbody></table>{visibleEntries.length === 0 && <p className="py-8 text-sm text-muted-foreground">{schoolEntries.length ? 'No transactions match your filters.' : 'No transactions recorded for this account yet.'}</p>}</div></section>
      </TabsContent>
      <TabsContent value="pos" className="space-y-5">
        <div className="overflow-hidden rounded-2xl bg-navy px-6 py-7 text-white sm:px-8"><div className="flex flex-wrap items-center justify-between gap-4"><div><p className="text-xs font-bold uppercase tracking-[0.2em] text-white/60">{schoolLabel[school]} · sales desk</p><h2 className="mt-2 font-display text-3xl font-bold uppercase tracking-wide">Ready to sell.</h2><p className="mt-2 text-sm text-white/70">Pick an item, collect payment, and record the sale.</p></div><div className="flex h-14 w-14 items-center justify-center rounded-2xl bg-white/10"><ShoppingBag className="h-7 w-7" aria-hidden="true" /></div></div></div>
        <div className="grid items-start gap-5 lg:grid-cols-[minmax(0,1fr)_360px]">
          <section className="rounded-2xl border border-border bg-card p-5 sm:p-6"><div className="flex flex-wrap items-end justify-between gap-3"><div><h3 className="text-lg font-bold text-navy">Products & tickets</h3><p className="mt-1 text-sm text-muted-foreground">Choose an item to add to the sale.</p></div><span className="rounded-full bg-muted px-3 py-1 text-xs font-semibold text-muted-foreground">{products.length} available</span></div>
            <label className="relative mt-5 block"><span className="sr-only">Search products</span><Search className="pointer-events-none absolute left-3 top-3 h-4 w-4 text-muted-foreground" aria-hidden="true" /><input type="search" value={productSearch} onChange={e => setProductSearch(e.target.value)} placeholder="Search products or tickets" className={`${box} w-full pl-9`} /></label>
            <div className="mt-4 flex flex-wrap gap-2" role="group" aria-label="Filter products by category">{[{id:'',name:'All items'}, ...cats].map(c => <button key={c.id || 'all'} type="button" aria-pressed={filter === c.id} onClick={() => setFilter(c.id)} className={`rounded-full px-4 py-2 text-xs font-semibold transition-colors focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-primary ${filter === c.id ? 'bg-navy text-white' : 'bg-muted text-muted-foreground hover:bg-muted/70'}`}>{c.name}</button>)}</div>
            <div className="mt-5 grid gap-3 sm:grid-cols-2 xl:grid-cols-3">{products.map(i => { const Icon = i.kind === 'ticket' ? Ticket : i.kind === 'service' ? Sparkles : Package; const soldOut = i.stock === 0; return <button key={i.id} type="button" disabled={!allowed || soldOut} aria-pressed={selected === i.id} onClick={() => { setSelected(i.id); setQuantity(1); }} className={`group flex min-h-40 flex-col items-start rounded-xl border p-4 text-left transition-colors focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-primary disabled:cursor-not-allowed disabled:opacity-50 ${selected === i.id ? 'border-primary bg-primary/5 ring-1 ring-primary' : 'border-border hover:border-primary/50 hover:bg-muted/30'}`}><span className="flex h-10 w-10 items-center justify-center rounded-lg bg-primary/10 text-primary"><Icon className="h-5 w-5" aria-hidden="true" /></span><span className="mt-3 w-full font-semibold text-navy">{i.name}</span><span className="mt-1 text-xs capitalize text-muted-foreground">{soldOut ? 'Sold out' : i.stock === null ? `${i.kind} · unlimited` : `${i.kind} · ${i.stock} available`}</span><span className="mt-auto pt-3 font-display text-xl font-bold text-primary">{money(i.price_cents)}</span></button>})}</div>
            {products.length === 0 && <div className="rounded-xl border border-dashed border-border px-5 py-12 text-center"><Package className="mx-auto h-7 w-7 text-muted-foreground" aria-hidden="true" /><p className="mt-3 font-semibold text-navy">No items to show</p><p className="mt-1 text-sm text-muted-foreground">{stock.some(i => i.active) ? 'Try another search or category.' : 'Add products or tickets in Inventory to start selling.'}</p></div>}
          </section>
          <section className="overflow-hidden rounded-2xl border border-border bg-card lg:sticky lg:top-5"><div className="border-b border-border px-6 py-5"><p className="text-xs font-bold uppercase tracking-[0.16em] text-primary">Current sale</p><h3 className="mt-1 text-xl font-bold text-navy">Checkout</h3></div><div className="p-6">{item && allowed ? <FinanceForm key={`${school}:${item.id}`} action="sale" onSaved={() => setSelected('')}><input type="hidden" name="item" value={item.id} /><div className="flex items-start justify-between gap-4"><div><p className="font-semibold text-navy">{item.name}</p><p className="mt-1 text-sm text-muted-foreground">{money(item.price_cents)} each</p></div><button type="button" onClick={() => setSelected('')} className="text-sm font-medium text-primary underline-offset-4 hover:underline">Remove</button></div><div><span className="text-sm font-medium">Quantity</span><div className="mt-2 flex items-center gap-3"><button type="button" aria-label="Decrease quantity" disabled={quantity <= 1} onClick={() => setQuantity(q => Math.max(1, q - 1))} className="rounded-lg border border-border p-2 disabled:opacity-40"><Minus className="h-4 w-4" /></button><input name="quantity" aria-label="Quantity" type="number" min={1} max={Math.min(item.stock ?? 10000, 10000)} value={quantity} onChange={e => setQuantity(Number(e.target.value))} required className={`${box} w-20 text-center`} /><button type="button" aria-label="Increase quantity" disabled={quantity >= Math.min(item.stock ?? 10000,10000)} onClick={() => setQuantity(q => Math.min(item.stock ?? 10000,10000,q + 1))} className="rounded-lg border border-border p-2 disabled:opacity-40"><Plus className="h-4 w-4" /></button></div></div><Payment /><div className="border-t border-border pt-4"><div className="flex items-end justify-between"><span className="font-semibold">Total due</span><span className="font-display text-3xl font-bold text-navy">{money(item.price_cents * quantity)}</span></div><p className="mt-3 flex gap-2 text-xs leading-relaxed text-muted-foreground"><CreditCard className="h-4 w-4 shrink-0" aria-hidden="true" />Collect payment first. Card payments and admission tickets are recorded, not processed or issued here.</p></div></FinanceForm> : <div className="py-8 text-center"><ShoppingBag className="mx-auto h-9 w-9 text-muted-foreground/60" aria-hidden="true" /><p className="mt-4 font-semibold text-navy">{allowed ? 'Your sale starts here' : 'View-only access'}</p><p className="mt-1 text-sm text-muted-foreground">{allowed ? 'Select a product or ticket to begin.' : 'An executive team member can record sales.'}</p></div>}</div></section>
        </div>
      </TabsContent>
      <TabsContent value="inventory" className="space-y-5">
        {allowed && <div className="grid gap-5 lg:grid-cols-3"><section className={panel}><h2 className="mb-4 font-semibold">Add category</h2><FinanceForm key={`category:${school}`} action="category">{schoolInput}<Field title="Category name"><input name="name" required maxLength={80} placeholder="Tickets, snacks, merchandise…" className={box} /></Field></FinanceForm></section><section className={`${panel} lg:col-span-2`}><h2 className="mb-4 font-semibold">Add inventory</h2>{cats.length ? <FinanceForm key={`item:${school}`} action="item">{schoolInput}<div className="grid gap-4 sm:grid-cols-2"><Field title="Item name"><input name="name" required maxLength={160} className={box} /></Field><Field title="Category"><select name="category_id" required className={box}>{categoryOptions}</select></Field><Field title="Type"><select name="kind" className={box}><option value="item">Physical item</option><option value="ticket">Event ticket</option><option value="service">Service</option></select></Field><Field title="Unit price (USD)"><input name="price" type="number" min="0" max="1000000" step="0.01" required className={box} /></Field><Field title="Opening stock (blank = unlimited)"><input name="stock" type="number" min="0" max="1000000" step="1" className={box} /></Field></div></FinanceForm> : <p className="text-sm text-muted-foreground">Create a category first.</p>}</section></div>}
        {cats.map(c => <section key={c.id} className={panel}><h2 className="mb-3 font-semibold">{c.name}</h2><div className="divide-y divide-border">{stock.filter(i => i.category_id === c.id).map(i => <div key={i.id} className="py-4"><div className="flex flex-wrap justify-between gap-3"><div><h3 className="font-medium">{i.name}{!i.active && ' · Archived'}</h3><p className="mt-1 text-sm text-muted-foreground">{i.kind} · {money(i.price_cents)} · {i.stock === null ? 'Unlimited stock' : `${i.stock} in stock`}</p></div></div>{allowed && <details className="mt-3 text-sm"><summary className="cursor-pointer text-primary">Manage stock & availability</summary><div className="mt-3"><FinanceForm action="stock"><input type="hidden" name="item" value={i.id} /><div className="grid gap-3 sm:grid-cols-2"><Field title="Add stock"><input type="number" name="add" min="0" max="1000000" defaultValue="0" readOnly={i.stock === null} className={box} /></Field><Field title="Availability"><select name="active" defaultValue={String(i.active)} className={box}><option value="true">On sale</option><option value="false">Archived</option></select></Field></div></FinanceForm></div></details>}</div>)}</div>{!stock.some(i => i.category_id === c.id) && <p className="text-sm text-muted-foreground">No items in this category yet.</p>}</section>)}{cats.length === 0 && !allowed && <p className="p-5 text-sm text-muted-foreground">No inventory categories yet.</p>}
      </TabsContent>
    </Tabs>
  </div>;
}
