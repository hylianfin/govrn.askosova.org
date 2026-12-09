import Link from 'next/link';
import { getConfig } from '@/lib/config-server';

const links = [
  { href: '/', label: 'Home' },
  { href: '/teams', label: 'Our representatives' },
  { href: '/handbook', label: 'Student government' },
  { href: '/feedback', label: 'Student feedback' },
  { href: '/#announcements', label: 'News & updates' },
];

export async function SiteHeader({ signedIn = false }: { signedIn?: boolean }) {
  const config = await getConfig();
  return <header className="relative z-50 border-b border-[#dce1e8] bg-white text-[#122c4d]">
    <div className="mx-auto flex max-w-7xl items-center justify-between gap-5 px-5 py-4 sm:px-8">
      <Link href="/" className="flex min-w-0 items-center gap-3" aria-label="ASK Student Government home">
        {/* eslint-disable-next-line @next/next/no-img-element */}
        <img src={config.logoUrl} alt="" width={48} height={48} className="h-10 w-10 shrink-0 object-contain sm:h-12 sm:w-12" />
        <span className="border-l border-[#d8dce4] pl-3 text-[15px] font-bold leading-tight tracking-tight sm:text-base">ASK <span className="hidden sm:inline">Student Government</span><span className="mt-0.5 block text-[9px] font-semibold uppercase tracking-[0.16em] text-[#6c7b8d] sm:text-[10px]">American School of Kosova</span></span>
      </Link>
      <div className="hidden items-center gap-7 lg:flex">{links.map(link => <Link key={link.href} href={link.href} className="text-[11px] font-bold text-[#31455e] transition-colors hover:text-[#e44045]">{link.label}</Link>)}<Link href="/vote" className="text-[11px] font-bold text-[#e44045]">Student votes</Link></div>
      <Link href={signedIn ? '/dashboard' : '/sign-in'} className="shrink-0 bg-[#122c4d] px-3.5 py-2 text-[10px] font-bold uppercase tracking-[0.12em] text-white transition-colors hover:bg-[#e44045]">{signedIn ? 'Dashboard' : 'Sign in'}</Link>
    </div>
    <nav aria-label="Public navigation" className="border-t border-[#edf0f3] bg-[#f7f8fa] lg:hidden"><div className="flex gap-6 overflow-x-auto px-5 py-3 sm:px-8">{links.map(link => <Link key={link.href} href={link.href} className="shrink-0 text-[10px] font-bold uppercase tracking-[0.13em] text-[#31455e]">{link.label}</Link>)}<Link href="/vote" className="shrink-0 text-[10px] font-bold uppercase tracking-[0.13em] text-[#e44045]">Votes</Link></div></nav>
  </header>;
}
