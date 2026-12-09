import Link from 'next/link';
import { ArrowRight } from 'lucide-react';
import { SiteHeader } from '@/components/site-header';
import { SiteFooter } from '@/components/site-footer';
import { getPublicMembers, type PublicMember } from '@/lib/queries/public-government';
import type { Office } from '@/lib/government';

export const dynamic = 'force-dynamic';

// These public listings are independent of sign-in and application permissions.
const executiveMembers: Partial<Record<Office, string>> = {
  hs_president: 'Amra Ilazi',
  hs_vice_president: 'Lorena Berisha',
  hs_secretary: 'Lisa Pruthi',
  hs_treasurer: 'Ajan Qorri',
  ms_president: 'Rion Zhegrova',
  ms_vice_president: 'Lis Idrizi',
  ms_secretary: 'Renea V. Berisha',
  ms_treasurer: 'Renea Berisha',
};

const highSchoolSenators = [
  'Alsara Ramadani', 'Oniksa Morina', 'Bora Çavolli', 'Orgesa Gashi',
  'Andra Sadiku', 'Dhurata Ibrahimi', 'Leana Gjinovci', 'Ruhan Pacolli',
  'Shua Jo', 'Eric Jaka', 'Erti Salihu', 'Drit Rexha',
  'Rinon Sadiku', 'Leonita Gashi', 'Herona Haziri', 'Era Veliu',
  'Zana Beshiri', 'Bora Hoxha',
];

const middleSchoolSenators = [
  'Auron Ismaili', 'Elsa Gerbeshi', 'Adora Jakupi',
  'Hana Zeka', 'Mal Hisenaj', 'Adea Kqiku', 'Etor Berisha', 'Sara Isaku',
  'Ernest Gerbeshi', 'Amla Krasniqi', 'Loesa Gashi', 'Durim Ibrahimi',
  'Rene Buqinca', 'Hera Krasniqi',
];

const executivePositions = [
  { key: 'president', label: 'President' },
  { key: 'vice_president', label: 'Vice President' },
  { key: 'secretary', label: 'Secretary' },
  { key: 'treasurer', label: 'Treasurer' },
] as const;

const schools = [
  { code: 'hs', title: 'High School', band: 'bg-[#122c4d] hover:bg-[#0d2240]' },
  { code: 'ms', title: 'Middle School', band: 'bg-[#31588e] hover:bg-[#284a79]' },
] as const;

// A centered, wide-tracked section title with a hairline, as on president-ksgov.net.
function SectionTitle({ id, children, note }: { id?: string; children: React.ReactNode; note?: string }) {
  return (
    <div className="text-center">
      <h3 id={id} className="text-sm font-semibold uppercase tracking-[0.24em] text-[#122c4d]">{children}</h3>
      <span className="mx-auto mt-4 block h-0.5 w-10 bg-[#e44045]" aria-hidden="true" />
      {note ? <p className="mt-4 font-serif text-sm text-[#4a5b72]">{note}</p> : null}
    </div>
  );
}

function SchoolTeam({ code, members, unavailable }: { code: 'hs' | 'ms'; members: PublicMember[]; unavailable: boolean }) {
  const school = code === 'hs' ? 'High School' : 'Middle School';
  const senators = [...(code === 'hs' ? highSchoolSenators : middleSchoolSenators)].sort((a, b) => a.localeCompare(b));
  return (
    <section aria-labelledby="school-heading" className="mx-auto max-w-6xl px-5 pb-20 pt-16 sm:px-8">
      <div className="text-center">
        <p className="text-[11px] font-semibold uppercase tracking-[0.2em] text-[#b3282e]">Student Government / {school}</p>
        <h2 id="school-heading" className="mt-3 font-serif text-4xl font-semibold tracking-tight text-[#122c4d] sm:text-5xl">{school} representatives</h2>
        <p className="mx-auto mt-4 max-w-xl font-serif text-base leading-7 text-[#4a5b72]">
          The executive officers and senators representing {school.toLowerCase()} students.
        </p>
      </div>

      <section aria-labelledby="executive-heading" className="mt-16">
        <SectionTitle id="executive-heading" note="The elected officers of the student government.">Executive leadership</SectionTitle>
        <dl className="mt-10 grid border-l border-t border-[#dfe3e8] sm:grid-cols-2 lg:grid-cols-4">
          {executivePositions.map(position => {
            const office = `${code}_${position.key}` as Office;
            const name = executiveMembers[office] ?? members.find(member => member.office === office)?.name;
            return (
              <div key={office} className="border-b border-r border-[#dfe3e8] px-6 py-8">
                <dt className="text-[11px] font-semibold uppercase tracking-[0.18em] text-[#b3282e]">{position.label}</dt>
                <dd className="mt-3 font-serif text-2xl font-semibold leading-snug text-[#122c4d]">
                  {name || <span className="text-base font-normal text-[#4a5b72]">{unavailable ? 'Temporarily unavailable' : 'Not listed yet'}</span>}
                </dd>
              </div>
            );
          })}
        </dl>
      </section>

      <section aria-labelledby="senators-heading" className="mt-20">
        <SectionTitle id="senators-heading" note={`${senators.length} senators representing ${school.toLowerCase()} students.`}>Members of the Senate</SectionTitle>
        <ul className="mt-10 grid gap-x-12 border-t border-[#dfe3e8] sm:grid-cols-2 lg:grid-cols-3">
          {senators.map(name => (
            <li key={name} className="border-b border-[#dfe3e8] py-4 font-serif text-lg text-[#122c4d]">{name}</li>
          ))}
        </ul>
      </section>
    </section>
  );
}

export default async function TeamsPage({ searchParams }: { searchParams: Promise<{ school?: string }> }) {
  const { school } = await searchParams;
  const selected = school === 'hs' || school === 'ms' ? school : null;
  const { members, unavailable } = selected ? await getPublicMembers() : { members: [], unavailable: false };
  return (
    <div className="flex min-h-screen flex-col bg-white text-[#122c4d]">
      <SiteHeader />
      <main className="flex-1">
        {/* Wordmark panel: flat navy with a centered seal and a serif title (president-ksgov.net) */}
        <section aria-label="American School of Kosova Student Government" className="bg-[#122c4d] text-white">
          <div className="mx-auto flex max-w-7xl flex-col items-center px-5 py-14 text-center sm:px-8 sm:py-20">
            {/* eslint-disable-next-line @next/next/no-img-element */}
            <img src="/images/logo-mark.png" width={96} height={96} alt="" className="h-20 w-20 object-contain sm:h-24 sm:w-24" />
            <p className="mt-8 font-serif text-sm uppercase tracking-[0.34em] text-white/75 sm:text-base">American School of Kosova</p>
            <p className="mt-3 font-serif text-3xl font-semibold uppercase tracking-[0.14em] sm:text-5xl">Student Government</p>
          </div>
        </section>

        <div className="mx-auto max-w-3xl px-5 pb-14 pt-14 text-center sm:px-8">
          <h1 className="text-xl font-semibold uppercase tracking-[0.28em]">Our representatives</h1>
          <span className="mx-auto mt-4 block h-0.5 w-10 bg-[#e44045]" aria-hidden="true" />
          <p className="mt-6 font-serif text-lg leading-8 text-[#4a5b72]">
            Find the students who serve on the executive team and the Senate for your school. Choose a school to open its directory.
          </p>
        </div>

        {/* Full-width bands separated by thin white gaps, labels set at the edge (whitehouse.gov) */}
        <nav aria-label="Choose a school" className="flex flex-col gap-1">
          {schools.map(option => {
            const active = selected === option.code;
            return (
              <Link
                key={option.code}
                href={`/teams?school=${option.code}#school-heading`}
                aria-current={active ? 'page' : undefined}
                className={`group block text-white transition-colors focus-visible:outline-none focus-visible:ring-4 focus-visible:ring-inset focus-visible:ring-white ${option.band} ${active ? 'border-b-4 border-[#e44045]' : 'border-b-4 border-transparent'}`}
              >
                <span className="mx-auto flex min-h-44 max-w-7xl items-end justify-between gap-6 px-5 py-8 sm:px-8">
                  <span className="font-serif text-4xl font-semibold tracking-tight sm:text-6xl">{option.title}</span>
                  <span className="flex items-center gap-3 pb-1 text-[11px] font-semibold uppercase tracking-[0.2em] sm:text-xs">
                    <span className="hidden sm:inline">{active ? 'Viewing' : 'Executive team and senators'}</span>
                    <ArrowRight className="h-5 w-5 transition-transform group-hover:translate-x-1" aria-hidden="true" />
                  </span>
                </span>
              </Link>
            );
          })}
        </nav>

        {selected ? (
          <SchoolTeam code={selected} members={members} unavailable={unavailable} />
        ) : (
          <p className="mx-auto max-w-xl px-5 py-20 text-center font-serif text-lg text-[#4a5b72]">Select a school above to open its directory.</p>
        )}
      </main>
      <SiteFooter />
    </div>
  );
}
