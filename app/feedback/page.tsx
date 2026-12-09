import Link from 'next/link';
import { MessageSquareHeart } from 'lucide-react';
import { SiteHeader } from '@/components/site-header';
import { SiteFooter } from '@/components/site-footer';
import { FeedbackForm } from '@/components/feedback/feedback-form';
import { getAuthUser } from '@/lib/auth/session';

export const dynamic = 'force-dynamic';
export default async function FeedbackPage() {
  const user = await getAuthUser();
  return <div className="flex min-h-screen flex-col bg-[#f7f7f5] text-navy"><SiteHeader signedIn={!!user} /><main className="flex-1"><div className="border-b border-[#d8dde5] bg-white"><div className="mx-auto max-w-5xl px-5 py-5 text-sm sm:px-8"><Link href="/" className="text-primary underline">Home</Link><span className="mx-2 text-navy/40">/</span>Student feedback</div></div><section className="bg-navy text-white"><div className="mx-auto max-w-5xl px-5 py-12 sm:px-8 sm:py-16"><p className="text-xs font-semibold uppercase tracking-[0.18em] text-white/65">Student Government</p><h1 className="mt-3 text-4xl font-bold tracking-tight sm:text-5xl">Your voice matters.</h1><p className="mt-4 max-w-2xl text-base leading-7 text-white/75">Share an idea, question, or concern with your school’s student government.</p></div></section><div className="mx-auto grid max-w-5xl gap-10 px-5 py-12 sm:px-8 lg:grid-cols-[1fr_250px]"><section className="border border-[#d8dde5] bg-white p-6 sm:p-9"><h2 className="text-2xl font-bold tracking-tight">Send feedback</h2><p className="mb-8 mt-2 text-sm leading-6 text-navy/65">Tell us who you are and what is on your mind.</p><FeedbackForm /></section><aside className="text-sm leading-6 text-navy/70"><MessageSquareHeart className="h-7 w-7 text-primary" aria-hidden="true" /><h2 className="mt-4 text-lg font-bold text-navy">Help make ASK better</h2><p className="mt-3">Share constructive suggestions and questions about student life, activities, and the school community.</p><p className="mt-4">For urgent or personal issues, speak directly to a trusted staff member or school administrator.</p></aside></div></main><SiteFooter /></div>;
}
