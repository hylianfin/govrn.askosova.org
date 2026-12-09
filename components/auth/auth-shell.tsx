"use client";

import Link from "next/link";
import { useConfig } from "@/components/config-provider";
import { ArrowLeft, ArrowUpRight, type LucideIcon } from "lucide-react";

type Point = { icon: LucideIcon; title: string; desc: string };

export function AuthShell({ eyebrow, heading, children }: {
  eyebrow: string;
  heading: string;
  points: Point[];
  children: React.ReactNode;
}) {
  const c = useConfig();
  return (
    <div className="min-h-screen bg-[#f7f8fb] text-[#101c38]">
      <div className="h-1.5 bg-[#0003dc]" />
      <header className="border-b border-[#dce2ee] bg-white">
        <div className="mx-auto flex max-w-[1600px] items-center justify-between gap-4 px-5 py-4 sm:px-10 lg:px-14">
          <Link href="/" className="flex min-w-0 items-center gap-3 sm:gap-4">
            {/* eslint-disable-next-line @next/next/no-img-element */}
            <img src={c.logoUrl} alt="" width={48} height={48} className="h-11 w-11 shrink-0 object-contain sm:h-12 sm:w-12" />
            <span className="min-w-0 border-l border-[#dce2ee] pl-3 sm:pl-4">
              <span className="block text-[10px] font-bold uppercase tracking-[0.17em] text-[#4c5b74]">American School of Kosova</span>
              <span className="mt-1 block text-base font-bold leading-tight tracking-tight text-[#101c38] sm:text-lg">Student Government</span>
            </span>
          </Link>
          <Link href="/" className="inline-flex shrink-0 items-center gap-2 text-sm font-semibold text-[#263d67] transition-colors hover:text-[#0003dc]">
            <span className="hidden sm:inline">Back to website</span><span className="sm:hidden">Home</span><ArrowUpRight className="h-4 w-4" aria-hidden />
          </Link>
        </div>
      </header>

      <main className="mx-auto grid min-h-[calc(100vh-89px)] max-w-[1600px] lg:grid-cols-[minmax(0,0.9fr)_minmax(0,1.1fr)]">
        <aside className="relative overflow-hidden bg-[#101c38] px-6 py-10 text-white sm:px-10 lg:flex lg:flex-col lg:justify-between lg:px-14 lg:py-16 xl:px-20">
          <div aria-hidden className="absolute -bottom-40 -right-36 hidden h-[500px] w-[500px] rounded-full border-[70px] border-[#98b3ea]/10 lg:block" />
          <div aria-hidden className="absolute bottom-0 left-0 h-1.5 w-24 bg-[#eb3438]" />
          <div className="relative max-w-lg">
            <p className="flex items-center gap-3 text-[11px] font-bold uppercase tracking-[0.2em] text-[#b9cdf5]"><span className="h-px w-8 bg-[#eb3438]" />{eyebrow}</p>
            <h2 className="mt-6 max-w-md text-4xl font-semibold leading-[1.08] tracking-[-0.035em] sm:text-5xl lg:text-6xl">{heading}</h2>
            <p className="mt-5 max-w-sm text-base leading-7 text-[#c6d1e5]">A place for our school community to participate, stay informed, and work together.</p>
          </div>
          <div className="relative mt-12 hidden border-t border-white/20 pt-6 lg:block">
            <p className="text-xs font-semibold uppercase tracking-[0.16em] text-[#b9cdf5]">Student Government</p>
            <p className="mt-2 text-sm text-white/70">American School of Kosova</p>
          </div>
        </aside>

        <section className="flex flex-col px-6 py-8 sm:px-10 lg:px-16 lg:py-12 xl:px-24">
          <Link href="/" className="inline-flex w-fit items-center gap-2 text-sm font-medium text-[#52627c] transition-colors hover:text-[#0003dc]"><ArrowLeft className="h-4 w-4" aria-hidden /> Back to home</Link>
          <div className="mx-auto flex w-full max-w-[460px] flex-1 flex-col justify-center py-12 lg:py-14">{children}</div>
          <p className="text-xs text-[#66748b]">© {new Date().getFullYear()} American School of Kosova · Student Government</p>
        </section>
      </main>
    </div>
  );
}

export function AuthHeading({ eyebrow, title, children }: { eyebrow: string; title: string; children?: React.ReactNode }) {
  return (
    <div className="mb-9">
      <p className="text-[11px] font-bold uppercase tracking-[0.2em] text-[#d72531]">{eyebrow}</p>
      <h1 className="mt-3 text-4xl font-semibold leading-[1.1] tracking-[-0.035em] text-[#101c38] sm:text-5xl">{title}</h1>
      {children ? <p className="mt-4 text-[15px] leading-7 text-[#52627c]">{children}</p> : null}
      <div className="mt-7 h-px w-full bg-[#dce2ee]" />
    </div>
  );
}
