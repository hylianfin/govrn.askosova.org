import Link from "next/link";
import { getConfig } from "@/lib/config-server";

const columns = [
  { title: "Explore", links: [{ href: "/teams", label: "Teams" }, { href: "/handbook", label: "Handbook" }, { href: "/#resources", label: "Resources" }] },
  { title: "Account", links: [{ href: "/sign-in", label: "Sign In" }] },
];

export async function SiteFooter() {
  const c = await getConfig();
  return (
    <footer className="bg-[#122c4d] text-white">
      <div className="mx-auto max-w-7xl px-5 py-14 sm:px-8">
        <div className="grid gap-10 md:grid-cols-5">
          <div className="md:col-span-2">
            <Link href="/" className="flex items-center gap-3">
              {/* eslint-disable-next-line @next/next/no-img-element */}
              <img src={c.logoUrl} alt={c.siteName} width={44} height={44} className="h-11 w-11 object-contain" />
              <div className="leading-none">
                <span className="block text-xl font-bold tracking-tight">{c.siteName}</span>
                <span className="mt-1 block text-[10px] font-semibold uppercase tracking-[0.2em] text-white/60">{c.tagline}</span>
              </div>
            </Link>
            <p className="mt-4 max-w-sm text-sm text-white/70">
              Student voices, school community, and the people who represent them.
            </p>
          </div>
          {columns.map((c) => (
            <div key={c.title}>
              <h3 className="text-[10px] font-semibold uppercase tracking-[0.2em] text-white/50">{c.title}</h3>
              <ul className="mt-4 space-y-2">
                {c.links.map((l) => (
                  <li key={l.label}><Link href={l.href} className="text-sm text-white/80 hover:text-white">{l.label}</Link></li>
                ))}
              </ul>
            </div>
          ))}
        </div>
        <div className="mt-12 flex flex-col justify-between gap-3 border-t border-white/15 pt-6 text-xs text-white/50 sm:flex-row">
          <p>© {new Date().getFullYear()} {c.organizationName}. All rights reserved.</p>
          <p>For the ASK community.</p>
        </div>
      </div>
    </footer>
  );
}
