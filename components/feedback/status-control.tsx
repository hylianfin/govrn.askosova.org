'use client';
import { useState, useTransition } from 'react';
import { useRouter } from 'next/navigation';
import { updateFeedbackStatus } from '@/lib/actions/feedback';
export function StatusControl({ id, status }: { id: string; status: string }) {
  const [pending, start] = useTransition(); const [error, setError] = useState(''); const router = useRouter();
  return <div><label className="sr-only" htmlFor={`status-${id}`}>Update feedback status</label><select id={`status-${id}`} value={status} disabled={pending} onChange={e => { const value=e.target.value; setError(''); start(async () => { const result=await updateFeedbackStatus(id,value); if(result.error) setError(result.error); else router.refresh(); }); }} className="rounded border border-border bg-white px-3 py-2 text-sm"><option value="new">New</option><option value="reviewing">Reviewing</option><option value="closed">Closed</option></select>{error && <p role="alert" className="mt-2 text-xs text-danger">{error}</p>}</div>;
}
