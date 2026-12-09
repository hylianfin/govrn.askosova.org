import { PageHeader, EmptyState } from '@/components/dashboard/primitives';
import { StatusControl } from '@/components/feedback/status-control';
import { getGovAccess } from '@/lib/queries/government';
import { createClient } from '@/lib/supabase/server';
import { createAdminClient } from '@/lib/supabase/admin';

export const dynamic = 'force-dynamic';
type Feedback = { id: string; user_id: string | null; sender_name: string | null; sender_email: string | null; sender_grade: number | null; school: 'hs' | 'ms'; category: string; subject: string; message: string; status: string; created_at: string };
export default async function FeedbackInbox() {
  const access = await getGovAccess();
  if (!access?.canSee) return <EmptyState>You do not have access to feedback.</EmptyState>;
  const db = await createClient();
  const schools = await Promise.all((['hs','ms'] as const).map(async school => ({ school, ...await db.rpc('can_review_feedback', { uid: access.user.id, school_key: school }) })));
  if (schools.some(result => result.error)) return <EmptyState>Feedback could not be loaded. Please contact an administrator.</EmptyState>;
  const allowed = schools.filter(result => result.data === true).map(result => result.school);
  if (!allowed.length) return <EmptyState>You do not have access to a school feedback inbox.</EmptyState>;
  const { data, error } = await db.from('student_feedback').select('id,user_id,sender_name,sender_email,sender_grade,school,category,subject,message,status,created_at').in('school', allowed).order('created_at', { ascending: false }).limit(200);
  if (error) return <EmptyState>Feedback could not be loaded. Please contact an administrator.</EmptyState>;
  const items = (data ?? []) as Feedback[];
  const ids = [...new Set(items.map(item => item.user_id).filter((id): id is string => !!id))];
  const profiles = ids.length ? await createAdminClient().from('profiles').select('id,full_name').in('id',ids) : { data: [] };
  const names = new Map<string,string>((profiles.data ?? []).map((p: {id:string;full_name:string | null}) => [p.id,p.full_name || 'Student']));
  return <div className="space-y-6"><PageHeader eyebrow="Student voice" title="Feedback inbox" description="Review ideas, questions, and concerns from your school." /><div className="flex flex-wrap gap-3 text-sm"><span className="rounded-md border border-border bg-card px-4 py-2"><strong>{items.filter(i=>i.status==='new').length}</strong> new</span><span className="rounded-md border border-border bg-card px-4 py-2"><strong>{items.filter(i=>i.status==='reviewing').length}</strong> reviewing</span><span className="rounded-md border border-border bg-card px-4 py-2"><strong>{items.filter(i=>i.status==='closed').length}</strong> closed</span></div><p className="text-xs text-muted-foreground">Showing up to the latest 200 submissions. Feedback is private to the relevant school team and administrators.</p>{items.length ? <div className="space-y-4">{items.map(item => <article key={item.id} className="rounded-xl border border-border bg-card p-5 sm:p-6"><div className="flex flex-wrap items-start justify-between gap-4"><div><p className="text-xs font-semibold uppercase tracking-wider text-primary">{item.school === 'hs' ? 'High School' : 'Middle School'} · {item.category}</p><h2 className="mt-2 text-lg font-bold">{item.subject}</h2><p className="mt-1 text-xs text-muted-foreground">{item.sender_name || (item.user_id ? names.get(item.user_id) : null) || 'Student'}{item.sender_grade ? ` · Grade ${item.sender_grade}` : ''}{item.sender_email ? ` · ${item.sender_email}` : ''} · {new Date(item.created_at).toLocaleString('en-GB',{dateStyle:'medium',timeStyle:'short',timeZone:'Europe/Belgrade'})}</p></div><StatusControl id={item.id} status={item.status} /></div><p className="mt-5 whitespace-pre-wrap text-sm leading-7">{item.message}</p></article>)}</div> : <EmptyState>No feedback has been submitted for your school yet.</EmptyState>}</div>;
}
