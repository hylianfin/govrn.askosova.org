'use server';

import { z } from 'zod';
import { revalidatePath } from 'next/cache';
import { getAuthUser } from '@/lib/auth/session';
import { createClient } from '@/lib/supabase/server';

export type FeedbackState = { error?: string; success?: boolean };
const submission = z.object({
  school: z.enum(['hs', 'ms']),
  category: z.enum(['idea', 'concern', 'question', 'other']),
  subject: z.string().trim().min(3).max(120),
  message: z.string().trim().min(10).max(4000),
});

export async function submitFeedback(_state: FeedbackState, form: FormData): Promise<FeedbackState> {
  const user = await getAuthUser();
  if (!user) return { error: 'Please sign in to send feedback.' };
  const parsed = submission.safeParse(Object.fromEntries(form));
  if (!parsed.success) return { error: 'Choose a school and category, enter a subject of 3–120 characters and a message of 10–4,000 characters.' };
  const db = await createClient();
  const { error } = await db.from('student_feedback').insert({ ...parsed.data, user_id: user.id });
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
