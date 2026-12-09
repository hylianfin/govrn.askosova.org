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
  { key: 'president', label: 'President', number: '01' },
  { key: 'vice_president', label: 'Vice President', number: '02' },
  { key: 'secretary', label: 'Secretary', number: '03' },
  { key: 'treasurer', label: 'Treasurer', number: '04' },
] as const;

function SchoolTeam({ code, members, unavailable }: { code: 'hs' | 'ms'; members: PublicMember[]; unavailable: boolean }) {
  const school = code === 'hs' ? 'High School' : 'Middle School';
  const senators = [...(code === 'hs' ? highSchoolSenators : middleSchoolSenators)].sort((a, b) => a.localeCompare(b));
  return <section aria-labelledby="school-heading" className="pb-16 pt-10">
    <div className="border-b-2 border-navy pb-6"><p className="text-sm font-semibold text-primary">Student Government / {school}</p><h2 id="school-heading" className="mt-2 font-sans not-italic text-3xl font-bold text-navy sm:text-4xl">{school} representatives</h2><p className="mt-3 max-w-2xl text-sm leading-6 text-navy/70">The executive officers and senators representing {school.toLowerCase()} students.</p></div>
    <section aria-labelledby="executive-heading" className="mt-10"><div className="border-b border-navy/25 pb-4"><h3 id="executive-heading" className="font-sans not-italic text-2xl font-bold">Executive leadership</h3><p className="mt-2 text-sm text-navy/65">The elected officers of the student government.</p></div><div className="overflow-x-auto"><table className="w-full min-w-[420px] border-collapse text-left text-sm"><thead className="bg-[#eef0f4] text-navy"><tr><th scope="col" className="w-1/3 px-4 py-3 font-bold">Office</th><th scope="col" className="px-4 py-3 font-bold">Representative</th></tr></thead><tbody>{executivePositions.map(position => {const office = `${code}_${position.key}` as Office; const name = executiveMembers[office] ?? members.find(member => member.office === office)?.name; return <tr key={office} className="border-b border-navy/15"><th scope="row" className="px-4 py-4 font-medium text-navy/70">{position.label}</th><td className="px-4 py-4 font-semibold">{name || (unavailable ? 'Temporarily unavailable' : 'Not listed yet')}</td></tr>;})}</tbody></table></div></section>
    <section aria-labelledby="senators-heading" className="mt-12"><div className="flex flex-wrap items-end justify-between gap-3 border-b-2 border-navy pb-4"><div><h3 id="senators-heading" className="font-sans not-italic text-2xl font-bold">Members of the Senate</h3><p className="mt-2 text-sm text-navy/65">Senators representing {school.toLowerCase()} students.</p></div><p className="text-sm text-navy/60">{senators.length} members</p></div><ul className="grid sm:grid-cols-2">{senators.map(name => <li key={name} className="border-b border-navy/15 px-4 py-4 text-sm font-semibold even:bg-[#f5f6f8]">{name}</li>)}</ul></section>
  </section>;
}

export default async function TeamsPage({ searchParams }: { searchParams: Promise<{ school?: string }> }) {
  const { school } = await searchParams;
  const selected = school === 'hs' || school === 'ms' ? school : null;
  const { members, unavailable } = selected ? await getPublicMembers() : { members: [], unavailable: false };
  return <div className="flex min-h-screen flex-col bg-white text-navy"><SiteHeader /><main className="mx-auto w-full max-w-7xl flex-1 px-5 pb-16 sm:px-8">
    <nav aria-label="Breadcrumb" className="flex items-center gap-2 py-6 text-sm"><Link href="/" className="text-primary underline hover:no-underline">Home</Link><span aria-hidden="true" className="text-navy/50">/</span><span aria-current="page" className="text-navy/70">Student government</span><span aria-hidden="true" className="text-navy/50">/</span><span aria-current="page">Representatives</span></nav>
    <div className="border-b-4 border-navy pb-8 pt-5"><p className="text-xs font-bold uppercase tracking-[0.14em] text-primary">American School of Kosova</p><h1 className="mt-3 font-sans not-italic text-4xl font-bold leading-tight sm:text-5xl">Student government representatives</h1><p className="mt-4 max-w-3xl text-base leading-7 text-navy/70">Find the students who serve on the executive team and Senate for your school.</p></div>
    <div className="grid gap-10 pt-9 lg:grid-cols-[240px_minmax(0,1fr)] lg:gap-14"><aside aria-label="Student government navigation"><h2 className="border-b-2 border-navy pb-3 text-sm font-bold uppercase tracking-wider">In this section</h2><nav className="flex flex-col text-sm"><Link href="/teams" className="border-b border-navy/15 py-3 font-semibold text-primary underline underline-offset-4">Representatives</Link><Link href="/handbook" className="border-b border-navy/15 py-3 text-primary underline underline-offset-4 hover:no-underline">Student government handbook</Link><Link href="/#announcements" className="border-b border-navy/15 py-3 text-primary underline underline-offset-4 hover:no-underline">Announcements</Link></nav></aside>
    <div className="min-w-0"><section aria-labelledby="choose-school"><h2 id="choose-school" className="font-sans not-italic text-2xl font-bold">Choose a school</h2><p className="mt-2 text-sm leading-6 text-navy/65">Select High School or Middle School to view its representatives.</p><div className="mt-5 grid gap-3 sm:grid-cols-2">{[{code:'hs',title:'High School',description:'Executive team and senators'}, {code:'ms',title:'Middle School',description:'Executive team and senators'}].map(option => <Link key={option.code} href={`/teams?school=${option.code}#school-heading`} aria-current={selected === option.code ? 'page' : undefined} className={`group flex min-h-24 items-center justify-between border-l-4 px-5 py-4 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-primary ${selected === option.code ? 'border-primary bg-[#e9edf8]' : 'border-navy/30 bg-[#f1f3f6] hover:border-primary hover:bg-[#e9edf8]'}`}><span><span className="block text-base font-bold text-primary underline underline-offset-2">{option.title}</span><span className="mt-1 block text-sm text-navy/65">{option.description}</span></span><ArrowRight className="h-5 w-5 shrink-0 text-primary transition-transform group-hover:translate-x-1" aria-hidden="true" /></Link>)}</div></section>
    {selected ? <SchoolTeam code={selected} members={members} unavailable={unavailable} /> : <div className="mt-8 border border-navy/15 bg-[#f8f9fb] px-5 py-5 text-sm leading-6 text-navy/70">Select a school above to open its directory.</div>}</div></div>
  </main><SiteFooter /></div>;
}
