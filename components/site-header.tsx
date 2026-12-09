import Link from 'next/link';
import { Menu, X } from 'lucide-react';
import { getConfig } from '@/lib/config-server';
import { SiteNav, type NavItem } from '@/components/site-nav';

const links: NavItem[] = [
  { href: '/', label: 'Home' },
  { href: '/teams', label: 'Our representatives' },
  { href: '/handbook', label: 'Student government' },
  { href: '/feedback', label: 'Student feedback' },
  { href: '/#announcements', label: 'News & updates' },
  { href: '/vote', label: 'Student votes' },
];

// Masthead: a thin banner, a centered seal between MENU and SIGN IN (whitehouse.gov), then a light navigation bar (president-ksgov.net).
export async function SiteHeader({ signedIn = false }: { signedIn?: boolean }) {
  const config = await getConfig();
  return (
    <header className="relative z-50 bg-white text-[#122c4d]">
      <div className="bg-[#122c4d] text-white">
        <div className="mx-auto flex max-w-7xl items-center justify-between gap-4 px-5 py-1.5 text-[10px] font-semibold uppercase tracking-[0.18em] sm:px-8">
          <span><span className="hidden sm:inline">Official website of the </span>ASK Student Government</span>
          <span className="hidden text-white/60 sm:inline">American School of Kosova</span>
        </div>
      </div>
      <div className="relative border-b border-[#dfe3e8]">
        <div className="mx-auto grid max-w-7xl grid-cols-[1fr_auto_1fr] items-center px-5 py-4 sm:px-8">
          <details className="group justify-self-start">
            <summary className="flex cursor-pointer list-none items-center gap-2 text-[11px] font-semibold uppercase tracking-[0.18em] [&::-webkit-details-marker]:hidden">
              <Menu className="h-4 w-4 group-open:hidden" aria-hidden="true" />
              <X className="hidden h-4 w-4 group-open:block" aria-hidden="true" />
              Menu
            </summary>
            <div className="absolute inset-x-0 top-full border-y border-[#dfe3e8] bg-white">
              <nav aria-label="Site menu" className="mx-auto max-w-7xl px-5 py-6 sm:px-8">
                <ul className="grid gap-x-12 sm:grid-cols-2 lg:grid-cols-3">
                  {links.map(link => (
                    <li key={link.href}>
                      <Link href={link.href} className="block border-b border-[#e6e9ee] py-3.5 font-serif text-lg hover:text-[#b3282e]">
                        {link.label}
                      </Link>
                    </li>
                  ))}
                </ul>
              </nav>
            </div>
          </details>
          <Link href="/" className="flex items-center gap-3 justify-self-center" aria-label="ASK Student Government home">
            {/* eslint-disable-next-line @next/next/no-img-element */}
            <img src={config.logoUrl} alt="" width={48} height={48} className="h-11 w-11 shrink-0 object-contain sm:h-12 sm:w-12" />
            <span className="hidden font-serif text-xl font-semibold leading-none tracking-tight sm:block">ASK Student Government</span>
          </Link>
          <Link href={signedIn ? '/dashboard' : '/sign-in'} className="justify-self-end text-[11px] font-semibold uppercase tracking-[0.18em] hover:text-[#b3282e]">
            {signedIn ? 'Dashboard' : 'Sign in'}
          </Link>
        </div>
      </div>
      <SiteNav links={links} />
    </header>
  );
}
