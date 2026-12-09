'use client';

import Link from 'next/link';
import { usePathname } from 'next/navigation';
import { useEffect, useRef, useState } from 'react';
import { ArrowUpRight, Menu, X } from 'lucide-react';

export type NavItem = { href: string; label: string; description: string };

export function SiteNav({ links, logoUrl, signedIn }: { links: NavItem[]; logoUrl: string; signedIn: boolean }) {
  const pathname = usePathname();
  const [open, setOpen] = useState(false);
  const trigger = useRef<HTMLButtonElement>(null);

  useEffect(() => {
    if (!open) return;
    function onKeyDown(event: KeyboardEvent) {
      if (event.key === 'Escape') { setOpen(false); trigger.current?.focus(); }
    }
    window.addEventListener('keydown', onKeyDown);
    return () => window.removeEventListener('keydown', onKeyDown);
  }, [open]);

  return <header className="relative z-50 bg-[#0a1737] text-white">
    <div aria-hidden="true" className="flex h-1"><span className="w-1/3 bg-[#EB3438]" /><span className="w-1/3 bg-[#98B3EA]" /><span className="w-1/3 bg-[#0003DC]" /></div>
    <div className="mx-auto max-w-7xl px-5 sm:px-8"><div className="grid min-h-20 grid-cols-[1fr_auto_1fr] items-center gap-2 border-b border-white/20 sm:min-h-24">
      <button ref={trigger} type="button" aria-expanded={open} aria-controls="site-menu" onClick={() => setOpen(value => !value)} className="group flex w-fit items-center gap-2 py-3 text-[11px] font-bold uppercase tracking-[0.16em] hover:text-[#98B3EA] focus-visible:outline-2 focus-visible:outline-offset-4 focus-visible:outline-primary">{open ? <X className="h-5 w-5" aria-hidden="true" /> : <Menu className="h-5 w-5" aria-hidden="true" />}<span>{open ? 'Close' : 'Menu'}</span></button>
      <Link href="/" onClick={() => setOpen(false)} className="flex items-center gap-3 justify-self-center" aria-label="ASK Student Government home">
        {/* eslint-disable-next-line @next/next/no-img-element */}
        <img src={logoUrl} alt="" width={52} height={52} className="h-10 w-10 object-contain sm:h-12 sm:w-12" /><span className="border-l border-white/25 pl-3 text-center text-sm font-bold leading-tight sm:text-base">ASK<br /><span className="text-[9px] font-semibold uppercase tracking-[0.12em] text-white/65 sm:text-[10px]">Student Government</span></span>
      </Link>
      <Link href={signedIn ? '/dashboard' : '/sign-in'} onClick={() => setOpen(false)} className="justify-self-end py-3 text-[11px] font-bold uppercase tracking-[0.14em] hover:text-[#98B3EA] focus-visible:outline-2 focus-visible:outline-offset-4 focus-visible:outline-primary">{signedIn ? 'Dashboard' : 'Sign in'}</Link>
    </div><nav aria-label="Public navigation" className="hidden lg:block"><ul className="flex items-center justify-center gap-12">{links.map(link => { const active = !link.href.includes('#') && (link.href === '/' ? pathname === '/' : pathname.startsWith(link.href)); return <li key={link.href}><Link href={link.href} aria-current={active ? 'page' : undefined} className={`group relative inline-block py-4 text-[11px] font-bold uppercase tracking-[0.16em] transition-colors motion-reduce:transition-none hover:text-[#98B3EA] ${active ? 'text-white' : 'text-white/65'}`}><span>{link.label}</span><span aria-hidden="true" className={`absolute bottom-0 left-0 h-0.5 w-full origin-left bg-[#EB3438] transition-transform duration-300 motion-reduce:transition-none ${active ? 'scale-x-100' : 'scale-x-0 group-hover:scale-x-100 group-focus-visible:scale-x-100'}`} /></Link></li>; })}</ul></nav></div>
    <div id="site-menu" inert={!open} aria-hidden={!open} className={`absolute inset-x-0 top-full grid bg-[#0e2045] text-white shadow-lg transition-[grid-template-rows,opacity,visibility] duration-300 ease-out motion-reduce:transition-none ${open ? 'visible grid-rows-[1fr] opacity-100' : 'invisible grid-rows-[0fr] opacity-0'}`}><div className="overflow-hidden"><nav aria-label="Site menu" className="mx-auto max-h-[calc(100vh-6rem)] max-w-7xl overflow-y-auto px-5 py-7 sm:px-8 sm:py-10"><p className="text-[10px] font-bold uppercase tracking-[0.18em] text-[#98B3EA]">Explore student government</p><ul className="mt-4 grid gap-x-12 sm:grid-cols-2">{links.map(link => <li key={link.href}><Link href={link.href} onClick={() => setOpen(false)} className="group flex items-center justify-between gap-4 border-b border-white/20 py-4 focus-visible:outline-2 focus-visible:outline-primary"><span><span className="block text-sm font-bold uppercase tracking-[0.1em] group-hover:text-[#98B3EA]">{link.label}</span><span className="mt-1 block text-xs leading-5 text-white/60">{link.description}</span></span><ArrowUpRight className="h-4 w-4 shrink-0 text-[#98B3EA] transition-transform duration-300 group-hover:-translate-y-0.5 group-hover:translate-x-0.5 motion-reduce:transition-none" aria-hidden="true" /></Link></li>)}</ul></nav></div></div>
  </header>;
}
