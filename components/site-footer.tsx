import Link from 'next/link';
import { getConfig } from '@/lib/config-server';

const columns = [
  {
    title: 'Student government',
    links: [
      { href: '/teams', label: 'Our representatives' },
      { href: '/vote', label: 'Student votes' },
      { href: '/feedback', label: 'Student feedback' },
    ],
  },
  {
    title: 'News',
    links: [
      { href: '/#announcements', label: 'News & updates' },
      { href: 'https://askosova.org/academic-calendar/', label: 'Academic calendar' },
    ],
  },
  {
    title: 'Other connections',
    links: [
      { href: 'https://askosova.org/', label: 'American School of Kosova' },
      { href: '/sign-in', label: 'Sign in' },
    ],
  },
];

// Footer in the president-ksgov.net pattern: a centered seal on a hairline, light link columns, a centered copyright line.
export async function SiteFooter() {
  const c = await getConfig();
  return <footer className="bg-[#0a1737] text-white"><div aria-hidden="true" className="flex h-1"><span className="w-1/3 bg-[#EB3438]" /><span className="w-1/3 bg-[#98B3EA]" /><span className="w-1/3 bg-[#0003DC]" /></div><div className="mx-auto max-w-7xl px-5 py-14 sm:px-8 md:py-20"><div className="grid gap-12 lg:grid-cols-[1.4fr_2fr]"><div><Link href="/" className="flex items-center gap-4">{/* eslint-disable-next-line @next/next/no-img-element */}
        <img src={c.logoUrl} alt="" width={64} height={64} className="h-14 w-14 object-contain" /><span className="border-l border-white/25 pl-4 text-lg font-bold leading-tight">ASK<br /><span className="text-xs font-medium uppercase tracking-[0.14em] text-[#98B3EA]">Student Government</span></span></Link><p className="mt-6 max-w-xs text-sm leading-7 text-white/65">Representing students and building a stronger school community, together.</p></div><div className="grid gap-8 sm:grid-cols-3">{columns.map(column => <div key={column.title}><h2 className="text-[11px] font-bold uppercase tracking-[0.16em] text-[#98B3EA]">{column.title}</h2><ul className="mt-5 space-y-3">{column.links.map(link => <li key={link.href}><Link href={link.href} className="text-sm text-white/75 transition-colors hover:text-white hover:underline">{link.label}</Link></li>)}</ul></div>)}</div></div><div className="mt-14 flex flex-wrap items-start justify-between gap-4 border-t border-white/20 pt-6 text-xs leading-6 text-white/55"><p>© {new Date().getFullYear()} {c.organizationName}</p><p>Inspired by the ideas of ASK Student Government.<br />Website design and development © {new Date().getFullYear()} <span className="font-semibold text-white">Ruhan Pacolli</span>.</p></div></div></footer>;
}
