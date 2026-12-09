'use client';

import Link from 'next/link';
import { usePathname } from 'next/navigation';

export type NavItem = { href: string; label: string };

// Desktop navigation bar under the masthead (the Kosovo presidency pattern: a light band with small uppercase links).
export function SiteNav({ links }: { links: NavItem[] }) {
  const pathname = usePathname();
  return (
    <nav aria-label="Public navigation" className="hidden border-b border-[#dfe3e8] bg-[#f1f3f5] lg:block">
      <ul className="mx-auto flex max-w-7xl items-center justify-center gap-10 px-8">
        {links.map(link => {
          const active = !link.href.includes('#') && (link.href === '/' ? pathname === '/' : pathname.startsWith(link.href));
          return (
            <li key={link.href}>
              <Link
                href={link.href}
                aria-current={active ? 'page' : undefined}
                className={`inline-block border-b-2 py-3.5 text-[11px] font-semibold uppercase tracking-[0.16em] transition-colors ${active ? 'border-[#e44045] text-[#122c4d]' : 'border-transparent text-[#4a5b72] hover:text-[#122c4d]'}`}
              >
                {link.label}
              </Link>
            </li>
          );
        })}
      </ul>
    </nav>
  );
}
