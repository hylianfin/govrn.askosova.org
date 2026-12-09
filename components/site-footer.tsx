import Link from 'next/link';
import { getConfig } from '@/lib/config-server';

const columns = [
  {
    title: 'Student government',
    links: [
      { href: '/teams', label: 'Our representatives' },
      { href: '/handbook', label: 'Handbook' },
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
  return (
    <footer className="bg-white text-[#122c4d]">
      <div className="mx-auto max-w-5xl px-5 sm:px-8">
        <div className="flex items-center gap-6 pt-14" aria-hidden="true">
          <span className="h-px flex-1 bg-[#dfe3e8]" />
          {/* eslint-disable-next-line @next/next/no-img-element */}
          <img src={c.logoUrl} alt="" width={56} height={56} className="h-14 w-14 object-contain" />
          <span className="h-px flex-1 bg-[#dfe3e8]" />
        </div>
      </div>
      <div className="mt-10 border-y border-[#dfe3e8] bg-[#f1f3f5]">
        <div className="mx-auto grid max-w-5xl gap-10 px-5 py-12 sm:grid-cols-3 sm:px-8">
          {columns.map(column => (
            <div key={column.title}>
              <h2 className="text-[11px] font-semibold uppercase tracking-[0.18em]">{column.title}</h2>
              <ul className="mt-4 list-disc space-y-2 pl-5 font-serif text-[15px] marker:text-[#e44045]">
                {column.links.map(link => (
                  <li key={link.label}>
                    <Link href={link.href} className="hover:text-[#b3282e] hover:underline">{link.label}</Link>
                  </li>
                ))}
              </ul>
            </div>
          ))}
        </div>
      </div>
      <div className="px-5 py-7 text-center font-serif text-sm text-[#4a5b72]">
        <p>© {new Date().getFullYear()} {c.organizationName}</p>
        <p className="mt-1">{c.siteName}: student voices, school community, and the people who represent them.</p>
      </div>
    </footer>
  );
}
