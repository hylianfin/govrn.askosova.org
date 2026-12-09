"use client";

import Link from "next/link";
import { usePathname } from "next/navigation";
import { cn } from "@/lib/cn";

export const publicNav = [
  { href: "/", label: "Home" },
  { href: "/teams", label: "Teams" },
  { href: "/handbook", label: "Handbook" },
  { href: "/#resources", label: "Resources" },
  { href: "/vote", label: "Vote" },
];

export function NavLinks({ mobile = false }: { mobile?: boolean }) {
  const pathname = usePathname();
  return (
    <nav className={cn(mobile ? "flex gap-1 overflow-x-auto px-4 py-2 md:hidden" : "hidden items-center gap-1 md:flex")}>
      {publicNav.map((n) => {
        const active = n.href === "/" ? pathname === "/" : pathname.startsWith(n.href);
        return (
          <Link
            key={n.href}
            href={n.href}
            aria-current={active ? "page" : undefined}
            className={cn(
              "shrink-0 px-3 py-2 text-xs font-semibold uppercase tracking-wider transition-colors",
              active ? "text-primary" : "text-navy/60 hover:text-navy",
            )}
          >
            {n.label}
          </Link>
        );
      })}
    </nav>
  );
}
