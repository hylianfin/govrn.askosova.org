'use server';

import { z } from 'zod';
import { revalidatePath } from 'next/cache';
import { getAuthUser } from '@/lib/auth/session';
import { createClient } from '@/lib/supabase/server';
import { createAdminClient } from '@/lib/supabase/admin';
import { headers } from 'next/headers';
import { createHmac } from 'node:crypto';

export type FeedbackState = { error?: string; success?: boolean };
const submission = z.object({
  name: z.string().trim().min(2).max(120),
  email: z.string().trim().email().max(254).refine(email => /@(?:[a-z0-9-]+\.)*askosova\.org$/i.test(email)),
  grade: z.coerce.number().int().min(6).max(12),
  category: z.enum(['idea', 'concern', 'question', 'other']),
  subject: z.string().trim().min(3).max(120),
  message: z.string().trim().min(10).max(4000),
});

export async function submitFeedback(_state: FeedbackState, form: FormData): Promise<FeedbackState> {
  const parsed = submission.safeParse(Object.fromEntries(form));
  if (!parsed.success) return { error: 'Enter your name, school email, grade (6–12), category, subject, and feedback.' };
  const key = process.env.SUPABASE_SERVICE_ROLE_KEY;
  if (!key || !process.env.NEXT_PUBLIC_SUPABASE_URL) return { error: 'Feedback is temporarily unavailable. Please try again later.' };
  const requestHeaders = await headers();
  // Vercel supplies this header. Without a trusted platform address, share one conservative limit.
  const address = process.env.VERCEL ? (requestHeaders.get('x-vercel-forwarded-for')?.split(',')[0]?.trim() || 'unknown') : 'unknown';
  const submissionKey = createHmac('sha256', key).update(address).digest('hex');
  const db = createAdminClient();
  const { error } = await db.rpc('submit_public_feedback', { p_name: parsed.data.name, p_email: parsed.data.email, p_grade: parsed.data.grade, p_category: parsed.data.category, p_subject: parsed.data.subject, p_message: parsed.data.message, p_submission_key: submissionKey });
  if (error) return { error: error.code === '23514' ? 'Too many submissions. Please try again later.' : 'We could not send your feedback. Please try again.' };
  revalidatePath('/government/feedback');
  return { success: true };
}

export async function updateFeedbackStatus(id: string, status: string): Promise<FeedbackState> {
  if (!z.string().uuid().safeParse(id).success || !z.enum(['new', 'reviewing', 'closed']).safeParse(status).success) return { error: 'Invalid feedback update.' };
  const user = await getAuthUser();
  if (!user) return { error: 'Please sign in.' };
  const db = await createClient();
  const { data, error } = await db.from('student_feedback').update({ status }).eq('id', id).select('id').maybeSingle();
  if (error || !data) return { error: 'You do not have permission to update this feedback.' };
  revalidatePath('/government/feedback');
  return { success: true };
}
