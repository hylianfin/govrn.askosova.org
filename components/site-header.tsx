import { getConfig } from '@/lib/config-server';
import { SiteNav, type NavItem } from '@/components/site-nav';

const links: NavItem[] = [
  { href: '/', label: 'Home', description: 'The latest from student government' },
  { href: '/teams', label: 'Representatives', description: 'Meet the High School and Middle School teams' },
  { href: '/handbook', label: 'Handbook', description: 'Learn about student government' },
  { href: '/feedback', label: 'Feedback', description: 'Share an idea, concern, or question' },
  { href: '/#announcements', label: 'News', description: 'Updates for our school community' },
];

export async function SiteHeader({ signedIn = false }: { signedIn?: boolean }) {
  const config = await getConfig();
  return <SiteNav links={links} logoUrl={config.logoUrl} signedIn={signedIn} />;
}
