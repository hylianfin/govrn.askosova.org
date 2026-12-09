import { cn } from "@/lib/cn";

export function PageHero({ eyebrow, title, children, className }: { eyebrow: string; title: string; children?: React.ReactNode; className?: string }) {
  return (
    <section className={cn("relative overflow-hidden bg-[#122c4d] text-white", className)}>
      <div aria-hidden="true" className="absolute -right-20 -top-28 h-72 w-72 rounded-full border-[38px] border-white/5" />
      <div className="relative mx-auto max-w-7xl px-5 py-14 sm:px-8 sm:py-16">
        <p className="inline-flex items-center gap-2 text-[10px] font-semibold uppercase tracking-[0.2em] text-white/70">
          <span className="h-1.5 w-1.5 rounded-full bg-[#e44045]" />
          {eyebrow}
        </p>
        <h1 className="mt-3 text-5xl font-bold leading-none tracking-[-0.045em] sm:text-6xl">{title}</h1>
        {children ? <p className="mt-5 max-w-2xl text-base leading-7 text-white/75 sm:text-lg">{children}</p> : null}
      </div>
    </section>
  );
}

export function SectionHeading({ eyebrow, title, children, light = false, center = false }: { eyebrow: string; title: string; children?: React.ReactNode; light?: boolean; center?: boolean }) {
  return (
    <div className={cn(center && "mx-auto max-w-2xl text-center")}>
      <p className={cn("text-[10px] font-semibold uppercase tracking-[0.2em]", light ? "text-white/60" : "text-[#e44045]")}>{eyebrow}</p>
      <h2 className={cn("mt-2 text-4xl font-bold leading-none tracking-[-0.04em] sm:text-5xl", light ? "text-white" : "text-navy")}>{title}</h2>
      {children ? <p className={cn("mt-3", light ? "text-white/70" : "text-muted-foreground")}>{children}</p> : null}
    </div>
  );
}
