-- Preserve existing submissions while allowing server-validated public submissions.
alter table public.student_feedback alter column user_id drop not null;
alter table public.student_feedback add column sender_name text;
alter table public.student_feedback add column sender_email text;
alter table public.student_feedback add column sender_grade integer check (sender_grade between 6 and 12);
alter table public.student_feedback add column submission_key text;
revoke insert on public.student_feedback from authenticated;
drop policy feedback_insert on public.student_feedback;
drop trigger limit_student_feedback on public.student_feedback;
drop function public.limit_student_feedback();

-- Only the trusted server can execute this function; anonymous clients have no table access.
create function public.submit_public_feedback(p_name text, p_email text, p_grade integer, p_category text, p_subject text, p_message text, p_submission_key text) returns uuid
language plpgsql security definer set search_path = public as $$
declare new_id uuid; cleaned_email text := lower(btrim(p_email));
begin
  if char_length(btrim(coalesce(p_name,''))) not between 2 and 120 or char_length(cleaned_email) > 254
     or cleaned_email !~ '^[^[:space:]@]+@([^[:space:]@.]+\.)*askosova\.org$'
     or p_grade not between 6 and 12 or p_category not in ('idea','concern','question','other')
     or char_length(btrim(coalesce(p_subject,''))) not between 3 and 120
     or char_length(btrim(coalesce(p_message,''))) not between 10 and 4000
     or p_submission_key !~ '^[a-f0-9]{64}$' then
    raise exception 'Invalid feedback details' using errcode = '22023';
  end if;
  perform pg_advisory_xact_lock(hashtextextended(p_submission_key,19471));
  if (select count(*) from public.student_feedback where submission_key=p_submission_key and created_at > now() - interval '1 hour') >= 5 then
    raise exception 'Too many submissions' using errcode = '23514';
  end if;
  insert into public.student_feedback(school,category,subject,message,sender_name,sender_email,sender_grade,submission_key)
  values (case when p_grade <= 8 then 'ms' else 'hs' end,p_category,btrim(p_subject),btrim(p_message),btrim(p_name),cleaned_email,p_grade,p_submission_key)
  returning id into new_id;
  return new_id;
end $$;
revoke all on function public.submit_public_feedback(text,text,integer,text,text,text,text) from public, anon, authenticated;
grant execute on function public.submit_public_feedback(text,text,integer,text,text,text,text) to service_role;
notify pgrst, 'reload schema';
