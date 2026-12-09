-- Feedback is identified, scoped to a school, and never publicly readable.
create table public.student_feedback (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete restrict,
  school text not null check (school in ('hs', 'ms')),
  category text not null check (category in ('idea', 'concern', 'question', 'other')),
  subject text not null check (char_length(btrim(subject)) between 3 and 120),
  message text not null check (char_length(btrim(message)) between 10 and 4000),
  status text not null default 'new' check (status in ('new', 'reviewing', 'closed')),
  created_at timestamptz not null default now()
);
create index student_feedback_school_created_idx on public.student_feedback (school, created_at desc);
alter table public.student_feedback enable row level security;
revoke all on public.student_feedback from public, anon, authenticated;
grant select on public.student_feedback to authenticated;
grant insert (user_id, school, category, subject, message) on public.student_feedback to authenticated;
grant update (status) on public.student_feedback to authenticated;

create function public.can_review_feedback(uid uuid, school_key text) returns boolean
language sql stable security definer set search_path = public as $$
  select public.is_admin(uid) or exists (
    select 1 from public.government_members where user_id=uid and status='active'
      and office in (school_key || '_president', school_key || '_vice_president', school_key || '_secretary', school_key || '_treasurer', school_key || '_senator')
  );
$$;
revoke all on function public.can_review_feedback(uuid, text) from public, anon;
grant execute on function public.can_review_feedback(uuid, text) to authenticated, service_role;
create policy feedback_read on public.student_feedback for select to authenticated using (user_id = auth.uid() or public.can_review_feedback(auth.uid(), school));
create policy feedback_insert on public.student_feedback for insert to authenticated with check (user_id = auth.uid() and status = 'new');
create policy feedback_update on public.student_feedback for update to authenticated using (public.can_review_feedback(auth.uid(), school)) with check (public.can_review_feedback(auth.uid(), school));

-- The database enforces the limit even when callers bypass the application.
create function public.limit_student_feedback() returns trigger language plpgsql security definer set search_path = public as $$
begin
  perform pg_advisory_xact_lock(hashtextextended(new.user_id::text, 19471));
  if (select count(*) from public.student_feedback where user_id = new.user_id and created_at > now() - interval '1 hour') >= 5 then
    raise exception 'Too many submissions. Please try again later.' using errcode = 'check_violation';
  end if;
  return new;
end $$;
revoke all on function public.limit_student_feedback() from public, anon, authenticated;
create trigger limit_student_feedback before insert on public.student_feedback for each row execute function public.limit_student_feedback();
