-- Baseline schema for the ASK elections platform.
--
-- This replaces the earlier incremental migrations. It contains only what the app uses today:
-- student government (meetings, motions, attendance, finances), student votes (polls),
-- election counting with its integrity checks, candidates, announcements, audit logs,
-- and sign-in that lives in our own tables instead of Supabase Auth.
--
-- Removed: volunteers, applications and reviews, executive teams, the senate roster,
-- campaign materials, eligibility rules, the election timeline and Google Forms imports.

set check_function_bodies = false;

-- ============================================================================
-- Tables, functions, policies, triggers
-- ============================================================================

-- Name: assign_gov_meeting_code(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.assign_gov_meeting_code() RETURNS trigger
    LANGUAGE plpgsql
    SET search_path TO 'public'
    AS $$
begin
  if new.display_code is null then
    loop
      new.display_code := lpad(floor(random() * 10000)::int::text, 4, '0');
      exit when not exists (select 1 from public.gov_meetings where display_code = new.display_code);
    end loop;
  end if;
  return new;
end $$;


SET default_tablespace = '';

SET default_table_access_method = heap;

-- Name: ballots; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.ballots (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    election_id uuid NOT NULL,
    race text NOT NULL,
    kind text NOT NULL,
    choices uuid[] DEFAULT '{}'::uuid[] NOT NULL,
    entered_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    seq bigint NOT NULL,
    round integer DEFAULT 1 NOT NULL,
    voided_at timestamp with time zone,
    voided_by uuid,
    prev_hash text,
    hash text,
    device_id text,
    client_ref uuid,
    CONSTRAINT ballots_kind_check CHECK ((kind = ANY (ARRAY['valid'::text, 'invalid'::text, 'blank'::text]))),
    CONSTRAINT ballots_shape CHECK ((((kind = 'valid'::text) AND (cardinality(choices) >= 1)) OR ((kind <> 'valid'::text) AND (cardinality(choices) = 0))))
);

-- Name: ballot_hash(text, public.ballots); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.ballot_hash(prev text, b public.ballots) RETURNS text
    LANGUAGE sql IMMUTABLE
    AS $$
  select encode(sha256(convert_to(coalesce(prev, '') || '|' || b.id::text || '|' || b.election_id::text || '|' || b.race || '|' || b.round::text || '|' || b.kind
    || '|' || coalesce(array_to_string(b.choices, ','), '') || '|' || coalesce(b.entered_by::text, '') || '|' || to_char(b.created_at at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US'), 'utf8')), 'hex');
$$;

-- Name: ballot_history(text, integer, integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.ballot_history(p_race text DEFAULT NULL::text, p_limit integer DEFAULT 300, p_offset integer DEFAULT 0) RETURNS jsonb
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare e public.elections%rowtype; rows jsonb; total int; counters jsonb;
begin
  if not public.is_staff(auth.uid()) then return jsonb_build_object('total', 0, 'rows', '[]'::jsonb, 'counters', '[]'::jsonb); end if;
  select * into e from public.elections order by created_at desc limit 1;
  if not found then return jsonb_build_object('total', 0, 'rows', '[]'::jsonb, 'counters', '[]'::jsonb); end if;

  select count(*) into total from public.ballots where election_id = e.id and (p_race is null or race = p_race);

  with cands as (
    select r.race, c.id, c.num from public.config_races() r(race), lateral public.race_candidates(e.id, r.race) c
  ), page as (
    select * from public.ballots where election_id = e.id and (p_race is null or race = p_race) order by seq desc limit least(greatest(p_limit, 1), 5000) offset greatest(p_offset, 0)
  )
  select coalesce(jsonb_agg(jsonb_build_object(
      'seq', b.seq, 'at', b.created_at, 'race', b.race, 'round', b.round, 'kind', b.kind,
      'marks', coalesce((select jsonb_agg(cd.num order by cd.num) from cands cd where cd.race = b.race and cd.id = any(b.choices)), '[]'::jsonb),
      'by', coalesce(p.full_name, p.email, 'Unknown'), 'byId', b.entered_by,
      'voided', b.voided_at is not null, 'voidedAt', b.voided_at, 'voidedBy', coalesce(vp.full_name, vp.email),
      'hash', left(b.hash, 10)) order by b.seq desc), '[]'::jsonb)
    into rows
    from page b left join public.profiles p on p.id = b.entered_by left join public.profiles vp on vp.id = b.voided_by;

  select coalesce(jsonb_agg(jsonb_build_object('name', coalesce(p.full_name, p.email, 'Unknown'), 'id', t.entered_by, 'active', t.active, 'voided', t.voided, 'first', t.first_at, 'last', t.last_at) order by t.active desc), '[]'::jsonb)
    into counters
    from (select entered_by, count(*) filter (where voided_at is null) active, count(*) filter (where voided_at is not null) voided, min(created_at) first_at, max(created_at) last_at
          from public.ballots where election_id = e.id and (p_race is null or race = p_race) group by entered_by) t
    left join public.profiles p on p.id = t.entered_by;

  return jsonb_build_object('total', total, 'rows', rows, 'counters', counters);
end $$;

-- Name: ballots_chain(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.ballots_chain() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
begin
  insert into public.ballot_chain_tip (election_id, hash) values (new.election_id, null) on conflict do nothing;
  select hash into new.prev_hash from public.ballot_chain_tip where election_id = new.election_id for update;
  new.hash := public.ballot_hash(new.prev_hash, new);
  update public.ballot_chain_tip set hash = new.hash where election_id = new.election_id;
  return new;
end $$;

-- Name: ballots_guard(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.ballots_guard() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
begin
  if tg_op = 'DELETE' then raise exception 'Ballots are never deleted. They can only be voided.'; end if;
  if tg_op = 'TRUNCATE' then raise exception 'Ballots cannot be cleared.'; end if;
  if old.voided_at is not null then raise exception 'A voided ballot cannot change.'; end if;
  if new.id is distinct from old.id or new.election_id is distinct from old.election_id or new.race is distinct from old.race
     or new.kind is distinct from old.kind or new.choices is distinct from old.choices or new.entered_by is distinct from old.entered_by
     or new.created_at is distinct from old.created_at or new.round is distinct from old.round or new.seq is distinct from old.seq
     or new.prev_hash is distinct from old.prev_hash or new.hash is distinct from old.hash
     or new.device_id is distinct from old.device_id or new.client_ref is distinct from old.client_ref then
    raise exception 'Ballots cannot be edited.';
  end if;
  return new;
end $$;

-- Name: can_manage_finance(uuid); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.can_manage_finance(uid uuid) RETURNS boolean
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
  select public.is_admin(uid) or exists (select 1 from public.government_members where user_id = uid and status = 'active' and office in ('hs_treasurer','ms_treasurer'));
$$;

-- Name: can_manage_finance_for_school(uuid, text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.can_manage_finance_for_school(uid uuid, school_key text) RETURNS boolean
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
  select public.is_admin(uid) or exists (
    select 1 from public.government_members
    where user_id = uid and status = 'active' and office = school_key || '_treasurer'
  );
$$;

-- Name: can_run_government(uuid); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.can_run_government(uid uuid) RETURNS boolean
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
  select public.is_admin(uid) or exists (select 1 from public.government_members where user_id=uid and status='active' and office not in ('hs_senator','ms_senator'));
$$;

-- Name: can_run_polls(uuid); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.can_run_polls(uid uuid) RETURNS boolean
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
  select exists (select 1 from public.user_roles where user_id = uid and role = 'admin');
$$;

-- Name: can_see_government(uuid); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.can_see_government(uid uuid) RETURNS boolean
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
  select public.is_admin(uid) or public.is_gov_member(uid);
$$;

-- Name: can_view_finance(uuid, text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.can_view_finance(uid uuid, school_key text) RETURNS boolean
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
  select public.is_admin(uid) or exists (
    select 1 from public.government_members
    where user_id = uid and status = 'active'
      and office in (
        school_key || '_president', school_key || '_vice_president',
        school_key || '_secretary', school_key || '_treasurer', school_key || '_senator'
      )
  );
$$;

-- Name: cancel_counting(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.cancel_counting() RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare e public.elections%rowtype;
begin
  if not public.is_admin(auth.uid()) then raise exception 'Only an admin can cancel the start of counting.'; end if;
  select * into e from public.elections order by created_at desc limit 1;
  if not found or e.counting_status <> 'counting' then raise exception 'Counting is not open.'; end if;
  if exists (select 1 from public.ballots where election_id = e.id) or exists (select 1 from public.race_confirmations where election_id = e.id) then
    raise exception 'Ballots have already been entered, so counting cannot be cancelled.';
  end if;
  update public.elections set counting_status = 'not_started', counting_started_at = null where id = e.id;
  insert into public.audit_logs (actor_id, action, entity_type, entity_id, metadata) values (auth.uid(), 'election.counting_cancelled', 'elections', e.id, '{}'::jsonb);
end $$;

-- Name: candidate_lists(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.candidate_lists() RETURNS jsonb
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare e public.elections%rowtype; r text; out jsonb := '[]'::jsonb;
begin
  if not public.is_admin(auth.uid()) then return out; end if;
  select * into e from public.elections order by created_at desc limit 1;
  if not found then return out; end if;
  for r in select race from public.config_races() loop
    out := out || jsonb_build_object(
      'race', r, 'school', split_part(r, '-', 2), 'kind', split_part(r, '-', 1),
      'manual', exists (select 1 from public.manual_candidates where election_id = e.id and race = r),
      'locked', exists (select 1 from public.ballots where election_id = e.id and race = r) or exists (select 1 from public.race_confirmations where election_id = e.id and race = r),
      'candidates', (select coalesce(jsonb_agg(jsonb_build_object('num', c.num, 'label', c.label, 'sub', c.sub, 'members', c.members) order by c.num), '[]'::jsonb) from public.race_candidates(e.id, r) c));
  end loop;
  return out;
end $$;

-- Name: cast_poll_vote(uuid, uuid[]); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.cast_poll_vote(p_poll uuid, p_options uuid[]) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare uid uuid := auth.uid(); p public.polls%rowtype; chosen uuid[]; n int; valid int;
begin
  if uid is null then raise exception 'Sign in to vote.'; end if;
  if not exists (select 1 from public.profiles where id = uid) then raise exception 'Only students with an account can vote.'; end if;
  select * into p from public.polls where id = p_poll;
  if not found or p.status = 'draft' then raise exception 'That vote does not exist.'; end if;
  if p.status <> 'open' or (p.closes_at is not null and p.closes_at <= now()) then raise exception 'Voting on this has closed.'; end if;

  chosen := array(select distinct x from unnest(coalesce(p_options, array[]::uuid[])) x);
  n := coalesce(array_length(chosen, 1), 0);
  if n < 1 then raise exception 'Choose an option.'; end if;
  if n > p.max_choices then raise exception 'You can choose at most % option(s) here.', p.max_choices; end if;
  select count(*) into valid from public.poll_options where poll_id = p.id and id = any(chosen);
  if valid <> n then raise exception 'One of those options is not part of this vote.'; end if;

  begin
    insert into public.poll_voters (poll_id, voter_id) values (p.id, uid);
  exception when unique_violation then
    raise exception 'You have already voted on this.';
  end;
  -- Shuffled so the order of rows says nothing about who chose what.
  insert into public.poll_votes (poll_id, option_id) select p.id, o from unnest(chosen) o order by random();
end $$;

-- Name: config_races(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.config_races() RETURNS TABLE(race text)
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
  select k.r from (
    select 'exec-' || key r, ord * 2 o from public.config_schools()
    union all
    select 'senate-' || key, ord * 2 + 1 from public.config_schools()
  ) k order by k.o;
$$;

-- Name: config_schools(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.config_schools() RETURNS TABLE(key text, label text, min_grade integer, max_grade integer, ord integer)
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
  select s ->> 'key', s ->> 'label', (s ->> 'min_grade')::int, (s ->> 'max_grade')::int, o::int
  from public.election_config c, jsonb_array_elements(c.schools) with ordinality t(s, o) where c.id;
$$;

-- Name: confirm_race(text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.confirm_race(p_race text) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare e public.elections%rowtype;
begin
  if not public.is_staff(auth.uid()) then raise exception 'Only staff can confirm a count.'; end if;
  select * into e from public.elections order by created_at desc limit 1;
  if not found or e.counting_status <> 'counting' then raise exception 'Counting is not open.'; end if;
  if not exists (select 1 from public.ballots where election_id = e.id and race = p_race and voided_at is null) then
    raise exception 'No ballots have been counted in this race yet.';
  end if;
  insert into public.race_confirmations (election_id, race, confirmed_by) values (e.id, p_race, auth.uid()) on conflict do nothing;
  insert into public.audit_logs (actor_id, action, entity_type, metadata) values (auth.uid(), 'results.confirmed', 'election_results', jsonb_build_object('race', p_race, 'election_id', e.id));
end $$;

-- Name: current_round(uuid, text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.current_round(p_election uuid, p_race text) RETURNS integer
    LANGUAGE sql STABLE
    AS $$
  select coalesce((select round from public.race_rounds where election_id = p_election and race = p_race), 1);
$$;

-- Name: delete_poll(uuid); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.delete_poll(p_poll uuid) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare p public.polls%rowtype;
begin
  if not public.can_run_government(auth.uid()) then raise exception 'Only the secretary or an administrator can delete a vote.'; end if;
  select * into p from public.polls where id = p_poll for update;
  if not found then return; end if;
  if p.status <> 'draft' then raise exception 'Only a draft can be deleted. A vote that has opened is kept as a record.'; end if;
  delete from public.polls where id = p.id;
end $$;

-- Name: effective_issued(uuid, text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.effective_issued(p_election uuid, p_school text) RETURNS integer
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $_$
declare o int; n int;
begin
  select issued_override into o from public.election_integrity where election_id = p_election and school = p_school;
  if o is not null then return o; end if;
  if to_regclass('public.ballot_checkins') is null then return null; end if;
  execute 'select count(*)::int from public.ballot_checkins c join public.profiles p on p.id = c.student_id where c.election_id = $1 and public.school_of_grade(p.grade_level) = $2'
    using p_election, p_school into n;
  return n;
end $_$;

-- Name: effective_registered(uuid, text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.effective_registered(p_election uuid, p_school text) RETURNS integer
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
  select coalesce((select registered_override from public.election_integrity where election_id = p_election and school = p_school),
                  (select count(*)::int from public.profiles where public.school_of_grade(grade_level) = p_school));
$$;

-- Name: election_config_json(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.election_config_json() RETURNS jsonb
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
  select jsonb_build_object(
    'organizationName', c.organization_name, 'siteName', c.site_name, 'tagline', c.tagline, 'logoUrl', c.logo_url,
    'emailDomains', to_jsonb(c.email_domains),
    'schools', (select coalesce(jsonb_agg(jsonb_build_object('key', s ->> 'key', 'label', s ->> 'label', 'minGrade', (s ->> 'min_grade')::int, 'maxGrade', (s ->> 'max_grade')::int) order by o), '[]'::jsonb) from jsonb_array_elements(c.schools) with ordinality t(s, o)),
    'senateSeats', c.senate_seats, 'senateMaxChoices', c.senate_max_choices,
    'governmentLabel', c.government_label, 'senateLabel', c.senate_label)
  from public.election_config c where c.id;
$$;

-- Name: eligible_voter_count(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.eligible_voter_count() RETURNS integer
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
  select case when public.can_run_polls(auth.uid()) then (select count(*)::int from public.profiles where grade_level is not null) else 0 end;
$$;

-- Name: enforce_signup_domain(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.enforce_signup_domain() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare
  domain text := lower(split_part(coalesce(new.email, ''), '@', 2));
  allowed_domains text[];
begin
  select email_domains into allowed_domains
  from public.election_config
  where id;

  if allowed_domains is null or cardinality(allowed_domains) = 0 then
    return new;
  end if;

  if not exists (
    select 1
    from unnest(allowed_domains) as configured_domain
    where domain = lower(configured_domain)
      or domain like '%.' || lower(configured_domain)
  ) then
    raise exception 'Only % email addresses can sign up.', array_to_string(allowed_domains, ', ')
      using errcode = 'check_violation';
  end if;

  return new;
end;
$$;

-- Name: finance_adjust_item(uuid, integer, boolean); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.finance_adjust_item(p_item uuid, p_add integer, p_active boolean) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare item public.finance_items;
begin
  select * into item from public.finance_items where id = p_item for update;
  if item.id is null or not coalesce(public.can_manage_finance_for_school(auth.uid(), item.school), false) then raise exception 'You cannot manage this item.'; end if;
  if p_add is null or p_add < 0 or p_add > 1000000 then raise exception 'Enter a valid restock quantity.'; end if;
  update public.finance_items set stock = stock + p_add, active = coalesce(p_active, active) where id = p_item;
end $$;

-- Name: finance_record(text, text, integer, uuid, text, text, uuid); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.finance_record(p_school text, p_kind text, p_amount integer, p_category uuid, p_method text, p_note text, p_request uuid) RETURNS uuid
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare result uuid;
begin
  if not coalesce(public.can_manage_finance_for_school(auth.uid(), p_school), false) then raise exception 'You cannot manage this school.'; end if;
  if p_kind not in ('income','expense') or p_kind is null or p_amount is null or p_amount <= 0 then raise exception 'Enter a positive amount.'; end if;
  perform pg_advisory_xact_lock(hashtextextended(p_request::text, 0));
  select id into result from public.finance_entries where request_id = p_request and recorded_by = auth.uid() and school = p_school;
  if result is not null then return result; end if;
  insert into public.finance_entries(school, kind, amount_cents, category_id, method, note, recorded_by, request_id)
  values(p_school, p_kind, case when p_kind = 'expense' then -p_amount else p_amount end, p_category, p_method, trim(p_note), auth.uid(), p_request) returning id into result;
  return result;
end $$;

-- Name: finance_sell(uuid, integer, text, uuid); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.finance_sell(p_item uuid, p_quantity integer, p_method text, p_request uuid) RETURNS uuid
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare item public.finance_items; result uuid;
begin
  if p_quantity is null or p_quantity not between 1 and 10000 then raise exception 'Enter a quantity from 1 to 10,000.'; end if;
  perform pg_advisory_xact_lock(hashtextextended(p_request::text, 0));
  select * into item from public.finance_items where id = p_item for update;
  if item.id is null or not coalesce(public.can_manage_finance_for_school(auth.uid(), item.school), false) then raise exception 'You cannot sell this item.'; end if;
  select id into result from public.finance_entries where request_id = p_request and recorded_by = auth.uid() and item_id = p_item;
  if result is not null then return result; end if;
  if not item.active then raise exception 'This item is archived.'; end if;
  if item.stock is not null and item.stock < p_quantity then raise exception 'Not enough stock.'; end if;
  update public.finance_items set stock = stock - p_quantity where id = p_item;
  insert into public.finance_entries(school, category_id, item_id, kind, amount_cents, quantity, method, note, recorded_by, request_id)
  values(item.school, item.category_id, item.id, 'sale', item.price_cents::bigint * p_quantity, p_quantity, p_method, item.name, auth.uid(), p_request) returning id into result;
  return result;
end $$;

-- Name: finance_totals(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.finance_totals() RETURNS TABLE(school text, money_in bigint, money_out bigint, balance bigint)
    LANGUAGE sql STABLE
    SET search_path TO 'public'
    AS $$
  select school, coalesce(sum(greatest(amount_cents,0)),0)::bigint,
    coalesce(sum(greatest(-amount_cents,0)),0)::bigint, coalesce(sum(amount_cents),0)::bigint
  from public.finance_ledger group by school;
$$;

-- Name: gov_audit(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.gov_audit() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare row jsonb := to_jsonb(coalesce(new, old));
begin
  insert into public.audit_logs (actor_id, action, entity_type, entity_id, metadata)
  values (auth.uid(), 'government.' || tg_table_name || '.' || lower(tg_op), tg_table_name, (row->>'id')::uuid,
    jsonb_build_object('office', row->>'office', 'title', row->>'title', 'status', row->>'status', 'minutes_status', row->>'minutes_status'));
  return coalesce(new, old);
end $$;

-- Name: gov_cast_motion_vote(uuid, text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.gov_cast_motion_vote(p_motion uuid, p_choice text) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare m public.gov_motions%rowtype; present boolean; meeting_status text;
begin
  if p_choice not in ('yes','no','abstain') then raise exception 'Choose yes, no, or abstain.'; end if;
  select * into m from public.gov_motions where id = p_motion;
  if not found or not m.voting_open or m.status <> 'pending' then raise exception 'Voting is not open for this motion.'; end if;
  select status into meeting_status from public.gov_meetings where id = m.meeting_id;
  if meeting_status <> 'in_progress' then raise exception 'This meeting is not in session.'; end if;
  select exists(select 1 from public.gov_attendance where meeting_id = m.meeting_id and user_id = auth.uid() and status in ('present','late')) into present;
  if not present then raise exception 'Only members marked present may vote.'; end if;
  insert into public.gov_motion_ballots(motion_id,user_id,choice) values(p_motion,auth.uid(),p_choice)
    on conflict(motion_id,user_id) do update set choice = excluded.choice, cast_at = now();
  update public.gov_motions set votes_yes = (select count(*) from public.gov_motion_ballots where motion_id = p_motion and choice = 'yes'),
    votes_no = (select count(*) from public.gov_motion_ballots where motion_id = p_motion and choice = 'no'),
    votes_abstain = (select count(*) from public.gov_motion_ballots where motion_id = p_motion and choice = 'abstain') where id = p_motion;
end $$;

-- Name: gov_close_motion_vote(uuid); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.gov_close_motion_vote(p_motion uuid) RETURNS text
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare m public.gov_motions%rowtype; yes_count int; no_count int; abstain_count int; outcome text;
begin
  if not public.can_run_government(auth.uid()) then raise exception 'Only an executive officer or administrator can close voting.'; end if;
  select * into m from public.gov_motions where id = p_motion for update;
  if not found or not m.voting_open then raise exception 'Voting is not open for this motion.'; end if;
  select count(*) filter (where choice = 'yes'), count(*) filter (where choice = 'no'), count(*) filter (where choice = 'abstain')
    into yes_count, no_count, abstain_count from public.gov_motion_ballots where motion_id = m.id;
  if yes_count + no_count + abstain_count = 0 then raise exception 'At least one ballot is required before closing the vote.'; end if;
  outcome := case when yes_count > no_count then 'passed' else 'failed' end;
  update public.gov_motions set voting_open = false, status = outcome, votes_yes = yes_count, votes_no = no_count,
    votes_abstain = abstain_count, voted_at = now() where id = m.id;
  return outcome;
end $$;

-- Name: gov_notify(text, text, text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.gov_notify(p_title text, p_body text, p_link text) RETURNS integer
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare n int;
begin
  if not public.can_run_government(auth.uid()) then raise exception 'Only the secretary or an administrator can send notices.'; end if;
  if coalesce(trim(p_title), '') = '' then raise exception 'A notice needs a title.'; end if;
  insert into public.notifications (user_id, title, body, link)
    select m.user_id, left(trim(p_title), 200), nullif(left(trim(coalesce(p_body, '')), 1000), ''), nullif(p_link, '')
    from public.government_members m
    where m.status = 'active' and m.user_id <> auth.uid();
  get diagnostics n = row_count;
  return n;
end $$;

-- Name: gov_open_motion_vote(uuid); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.gov_open_motion_vote(p_motion uuid) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare m public.gov_motions%rowtype; meeting_status text; present_count int;
begin
  if not public.can_run_government(auth.uid()) then raise exception 'Only an executive officer or administrator can open voting.'; end if;
  select * into m from public.gov_motions where id = p_motion for update;
  if not found then raise exception 'That motion no longer exists.'; end if;
  if m.status <> 'pending' then raise exception 'Reopen the motion before starting a new vote.'; end if;
  if m.voting_open then return; end if;
  select status into meeting_status from public.gov_meetings where id = m.meeting_id;
  if meeting_status <> 'in_progress' then raise exception 'Start the meeting before opening a vote.'; end if;
  select count(*) into present_count from public.gov_attendance where meeting_id = m.meeting_id and status in ('present', 'late');
  if present_count = 0 then raise exception 'Record attendance before opening a vote.'; end if;
  update public.gov_motions set voting_open = true where id = m.id;
end $$;

-- Name: gov_people(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.gov_people() RETURNS TABLE(id uuid, full_name text, grade_level integer)
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
  select p.id, p.full_name, p.grade_level
  from public.profiles p
  where public.can_see_government(auth.uid())
    and exists (select 1 from public.government_members m where m.user_id = p.id);
$$;

-- Name: gov_reopen_motion_vote(uuid); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.gov_reopen_motion_vote(p_motion uuid) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare m public.gov_motions%rowtype;
begin
  if not public.can_run_government(auth.uid()) then raise exception 'Only an executive officer or administrator can reopen a motion.'; end if;
  select * into m from public.gov_motions where id = p_motion for update;
  if not found then raise exception 'That motion no longer exists.'; end if;
  delete from public.gov_motion_ballots where motion_id = m.id;
  update public.gov_motions set status = 'pending', voting_open = false, votes_yes = 0, votes_no = 0,
    votes_abstain = 0, voted_at = null where id = m.id;
end $$;

-- Name: gov_set_motion_status(uuid, text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.gov_set_motion_status(p_motion uuid, p_status text) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare m public.gov_motions%rowtype;
begin
  if not public.can_run_government(auth.uid()) then raise exception 'Only an executive officer or administrator can manage motions.'; end if;
  if p_status not in ('tabled', 'withdrawn') then raise exception 'That motion status is not allowed here.'; end if;
  select * into m from public.gov_motions where id = p_motion for update;
  if not found then raise exception 'That motion no longer exists.'; end if;
  if m.voting_open then raise exception 'Close the live vote before changing the motion status.'; end if;
  update public.gov_motions set status = p_status where id = m.id;
end $$;

-- Name: gov_tv(uuid); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.gov_tv(p_meeting uuid) RETURNS jsonb
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare meeting_row public.gov_meetings%rowtype; seats_data jsonb; motions_data jsonb;
begin
  select * into meeting_row from public.gov_meetings where id = p_meeting;
  if not found then return null; end if;

  select coalesce(jsonb_agg(jsonb_build_object(
    'id', member.user_id, 'name', profile.full_name, 'office', member.office,
    'status', coalesce(attendance.status, 'unmarked')
  ) order by profile.full_name), '[]'::jsonb) into seats_data
  from public.government_members member
  join public.profiles profile on profile.id = member.user_id
  left join public.gov_attendance attendance on attendance.meeting_id = meeting_row.id and attendance.user_id = member.user_id
  where member.status = 'active'
    and (meeting_row.body = 'joint'
      or (meeting_row.body = 'senate' and member.office in ('hs_senator', 'ms_senator'))
      or (meeting_row.body = 'executive' and member.office not in ('hs_senator', 'ms_senator')));

  select coalesce(jsonb_agg(jsonb_build_object(
    'id', motion.id, 'text', motion.text, 'open', motion.voting_open,
    'yes', motion.votes_yes, 'no', motion.votes_no, 'abstain', motion.votes_abstain,
    'status', motion.status, 'ballotVisibility', motion.ballot_visibility,
    'ballots', case when motion.ballot_visibility = 'open' then coalesce((select jsonb_agg(jsonb_build_object(
      'userId', ballot.user_id, 'name', profile.full_name, 'choice', ballot.choice
    ) order by profile.full_name) from public.gov_motion_ballots ballot
      join public.profiles profile on profile.id = ballot.user_id where ballot.motion_id = motion.id), '[]'::jsonb) else '[]'::jsonb end
  ) order by motion.created_at), '[]'::jsonb) into motions_data
  from public.gov_motions motion where motion.meeting_id = meeting_row.id;

  return jsonb_build_object(
    'meeting', jsonb_build_object('title', meeting_row.title, 'status', meeting_row.status, 'body', meeting_row.body, 'displayCode', meeting_row.display_code),
    'seats', seats_data, 'motions', motions_data
  );
end;
$$;

-- Name: gov_tv_meeting_id(text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.gov_tv_meeting_id(p_code text) RETURNS uuid
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$ select id from public.gov_meetings where display_code = p_code limit 1; $$;

-- Name: guard_motion_ballot_visibility(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.guard_motion_ballot_visibility() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
begin
  if new.ballot_visibility <> old.ballot_visibility
    and (old.voting_open or exists (select 1 from public.gov_motion_ballots where motion_id = old.id)) then
    raise exception 'Ballot visibility cannot change after voting has started.';
  end if;
  return new;
end;
$$;

-- Name: integrity_settings(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.integrity_settings() RETURNS jsonb
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare e public.elections%rowtype; sch text; out jsonb := '[]'::jsonb; i public.election_integrity%rowtype; found_row boolean;
begin
  if not public.is_staff(auth.uid()) then return '[]'::jsonb; end if;
  select * into e from public.elections order by created_at desc limit 1;
  if not found then return out; end if;
  for sch in select key from public.config_schools() order by ord loop
    select * into i from public.election_integrity where election_id = e.id and school = sch;
    found_row := found;
    out := out || jsonb_build_object(
      'school', sch, 'label', public.school_label(sch),
      'printedGovernment', case when found_row then i.printed_government end,
      'printedSenate', case when found_row then i.printed_senate end,
      'issuedOverride', case when found_row then i.issued_override end,
      'registeredOverride', case when found_row then i.registered_override end,
      'note', case when found_row then i.note end,
      'updatedAt', case when found_row then i.updated_at end,
      'issuedAuto', (select count(*)::int from public.ballot_checkins c join public.profiles p on p.id = c.student_id where c.election_id = e.id and public.school_of_grade(p.grade_level) = sch),
      'registeredAuto', (select count(*)::int from public.profiles where public.school_of_grade(grade_level) = sch),
      'locked', e.counting_status = 'ended');
  end loop;
  return out;
end $$;

-- Name: is_admin(uuid); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.is_admin(uid uuid) RETURNS boolean
    LANGUAGE sql SECURITY DEFINER
    AS $$
  select exists (select 1 from public.user_roles where user_id = uid and role = 'admin');
$$;

-- Name: is_gov_member(uuid); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.is_gov_member(uid uuid) RETURNS boolean
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
  select exists (select 1 from public.government_members where user_id = uid and status = 'active');
$$;

-- Name: is_staff(uuid); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.is_staff(uid uuid) RETURNS boolean
    LANGUAGE sql SECURITY DEFINER
    AS $$
  select exists (select 1 from public.user_roles where user_id = uid and role = 'admin');
$$;

-- Name: live_results(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.live_results() RETURNS jsonb
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare
  e public.elections%rowtype;
  r text; sch text; cands jsonb; races jsonb := '[]'::jsonb; rounds jsonb; cur int;
  n_valid int; n_invalid int; n_blank int; n_void int; issued int; registered int; printed int; mine uuid[];
  confirmed boolean; mine_last boolean; last_at timestamptz;
begin
  select * into e from public.elections order by created_at desc limit 1;
  if not found or not public.is_staff(auth.uid()) then
    return jsonb_build_object('status', coalesce(e.counting_status, 'not_started'), 'races', '[]'::jsonb, 'config', public.election_config_json());
  end if;
  for r in select race from public.config_races() loop
    sch := split_part(r, '-', 2);
    cur := public.current_round(e.id, r);
    select coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'num', c.num, 'label', c.label, 'sub', c.sub, 'members', c.members, 'votes', coalesce(v.n, 0)) order by c.num), '[]'::jsonb)
      into cands
      from public.race_candidates(e.id, r) c
      left join (
        select cid, count(*)::int n from public.ballots b, unnest(b.choices) cid
        where b.election_id = e.id and b.race = r and b.round = cur and b.voided_at is null and b.kind = 'valid' group by cid
      ) v on v.cid = c.id;
    continue when jsonb_array_length(cands) = 0;

    select count(*) filter (where kind = 'valid'), count(*) filter (where kind = 'invalid'), count(*) filter (where kind = 'blank'), max(created_at)
      into n_valid, n_invalid, n_blank, last_at from public.ballots where election_id = e.id and race = r and round = cur and voided_at is null;
    select count(*) into n_void from public.ballots where election_id = e.id and race = r and round = cur and voided_at is not null;
    select coalesce((select b.choices from public.ballots b where b.election_id = e.id and b.race = r and b.round = cur and b.voided_at is null and b.entered_by = auth.uid() order by b.seq desc limit 1), '{}') into mine;
    select exists (select 1 from public.race_confirmations x where x.election_id = e.id and x.race = r) into confirmed;
    select coalesce((select b.entered_by = auth.uid() from public.ballots b where b.election_id = e.id and b.race = r and b.round = cur and b.voided_at is null order by b.seq desc limit 1), false) into mine_last;
    registered := public.effective_registered(e.id, sch);
    issued := public.effective_issued(e.id, sch);
    select case when r like 'exec-%' then printed_government else printed_senate end into printed from public.election_integrity where election_id = e.id and school = sch;

    select coalesce(jsonb_agg(jsonb_build_object('round', k, 'valid', x.valid, 'invalid', x.invalid, 'blank', x.blank, 'votes', x.votes) order by k), '[]'::jsonb)
      into rounds
      from generate_series(1, cur - 1) k
      cross join lateral (
        select (select count(*) from public.ballots b where b.election_id = e.id and b.race = r and b.round = k and b.voided_at is null and b.kind = 'valid') valid,
               (select count(*) from public.ballots b where b.election_id = e.id and b.race = r and b.round = k and b.voided_at is null and b.kind = 'invalid') invalid,
               (select count(*) from public.ballots b where b.election_id = e.id and b.race = r and b.round = k and b.voided_at is null and b.kind = 'blank') blank,
               (select coalesce(jsonb_object_agg(cid::text, n), '{}'::jsonb) from (select cid, count(*) n from public.ballots b, unnest(b.choices) cid
                  where b.election_id = e.id and b.race = r and b.round = k and b.voided_at is null and b.kind = 'valid' group by cid) q) votes
      ) x;

    races := races || jsonb_build_object(
      'race', r, 'kind', split_part(r, '-', 1), 'school', sch,
      'maxChoices', case when r like 'senate-%' then (select senate_max_choices from public.election_config) else 1 end,
      'seats', case when r like 'senate-%' then (select senate_seats from public.election_config) else 1 end,
      'round', cur, 'rounds', rounds, 'voided', n_void,
      'valid', n_valid, 'invalid', n_invalid, 'blank', n_blank,
      'printed', printed, 'issued', issued, 'registered', registered,
      'confirmed', confirmed, 'countedByMe', mine_last, 'lastBallotAt', last_at,
      'lastChoices', to_jsonb(mine), 'candidates', cands);
  end loop;
  return jsonb_build_object('status', e.counting_status, 'startedAt', e.counting_started_at, 'endedAt', e.counting_ended_at, 'races', races, 'config', public.election_config_json());
end $$;

-- Name: notify_admins(text, text, text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.notify_admins(p_title text, p_body text, p_link text) RETURNS void
    LANGUAGE sql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
  insert into public.notifications (user_id, title, body, link) select distinct user_id, p_title, p_body, p_link from public.user_roles where role = 'admin';
$$;

-- Name: poll_summaries(uuid[]); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.poll_summaries(p_polls uuid[]) RETURNS jsonb
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
  select coalesce(jsonb_object_agg(x::text, public.poll_summary(x)), '{}'::jsonb) from unnest(p_polls) x;
$$;

-- Name: poll_summary(uuid); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.poll_summary(p_poll uuid) RETURNS jsonb
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare p public.polls%rowtype; managing boolean; ended boolean; shown boolean; voters int; opts jsonb;
begin
  if auth.uid() is null then return null; end if;
  select * into p from public.polls where id = p_poll;
  if not found then return null; end if;
  managing := public.can_run_government(auth.uid());
  if p.status = 'draft' and not managing then return null; end if;
  ended := p.status = 'closed' or (p.closes_at is not null and p.closes_at <= now());
  shown := managing or ended or p.show_results = 'live';
  select count(*) into voters from public.poll_voters where poll_id = p.id;
  if shown then
    select jsonb_agg(jsonb_build_object('id', o.id, 'label', o.label, 'votes', (select count(*) from public.poll_votes v where v.option_id = o.id)) order by o.position)
      into opts from public.poll_options o where o.poll_id = p.id;
  end if;
  return jsonb_build_object('voters', voters, 'ended', ended, 'options', opts);
end $$;

-- Name: public_candidates(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.public_candidates() RETURNS jsonb
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare e public.elections%rowtype; r text; out jsonb := '[]'::jsonb; cands jsonb;
begin
  select * into e from public.elections order by created_at desc limit 1;
  if not found then return out; end if;
  for r in select race from public.config_races() loop
    select coalesce(jsonb_agg(jsonb_build_object('num', c.num, 'label', c.label, 'sub', c.sub, 'members', c.members) order by c.num), '[]'::jsonb)
      into cands from public.race_candidates(e.id, r) c;
    continue when jsonb_array_length(cands) = 0;
    out := out || jsonb_build_object('race', r, 'school', split_part(r, '-', 2), 'schoolLabel', public.school_label(split_part(r, '-', 2)), 'kind', split_part(r, '-', 1), 'candidates', cands);
  end loop;
  return out;
end $$;

-- Name: public_results(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.public_results() RETURNS jsonb
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare
  e public.elections%rowtype; r text; sch text; cur int; out jsonb := '[]'::jsonb; cands jsonb;
  n_valid int; n_invalid int; n_blank int; confirmed boolean;
begin
  select * into e from public.elections order by created_at desc limit 1;
  if not found then return jsonb_build_object('status', 'not_started', 'races', out); end if;
  if e.counting_status = 'not_started' then return jsonb_build_object('status', 'not_started', 'races', out); end if;
  for r in select race from public.config_races() loop
    sch := split_part(r, '-', 2);
    cur := public.current_round(e.id, r);
    select coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'num', c.num, 'label', c.label, 'sub', c.sub, 'members', c.members, 'votes', coalesce(v.n, 0)) order by c.num), '[]'::jsonb)
      into cands
      from public.race_candidates(e.id, r) c
      left join (
        select cid, count(*)::int n from public.ballots b, unnest(b.choices) cid
        where b.election_id = e.id and b.race = r and b.round = cur and b.voided_at is null and b.kind = 'valid' group by cid
      ) v on v.cid = c.id;
    continue when jsonb_array_length(cands) = 0;
    select count(*) filter (where kind = 'valid'), count(*) filter (where kind = 'invalid'), count(*) filter (where kind = 'blank')
      into n_valid, n_invalid, n_blank from public.ballots where election_id = e.id and race = r and round = cur and voided_at is null;
    select exists (select 1 from public.race_confirmations x where x.election_id = e.id and x.race = r) into confirmed;
    out := out || jsonb_build_object(
      'race', r, 'kind', split_part(r, '-', 1), 'school', sch, 'schoolLabel', public.school_label(sch),
      'seats', case when r like 'senate-%' then (select senate_seats from public.election_config) else 1 end,
      'valid', n_valid, 'invalid', n_invalid, 'blank', n_blank, 'confirmed', confirmed, 'candidates', cands);
  end loop;
  return jsonb_build_object('status', e.counting_status, 'races', out);
end $$;

-- Name: race_candidates(uuid, text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.race_candidates(p_election uuid, p_race text) RETURNS TABLE(id uuid, num integer, label text, sub text, members jsonb)
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
  select mc.id, (row_number() over (order by mc.created_at + (mc.ord * interval '1 millisecond'), mc.id))::int,
         mc.label::text, mc.sub::text, mc.members
  from public.manual_candidates mc
  where mc.election_id = p_election and mc.race = p_race
  order by 2;
$$;

-- Name: reconciliation(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.reconciliation() RETURNS jsonb
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare base jsonb; checks jsonb;
begin
  base := public.reconciliation_base();
  checks := coalesce(base -> 'checks', '[]'::jsonb) || public.senate_vote_checks();
  return base || jsonb_build_object('checks', checks,
    'errors', (select count(*) from jsonb_array_elements(checks) c where c ->> 'level' = 'error'),
    'warnings', (select count(*) from jsonb_array_elements(checks) c where c ->> 'level' = 'warn'));
end $$;

-- Name: reconciliation_base(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.reconciliation_base() RETURNS jsonb
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare
  e public.elections%rowtype; sch text; r text; checks jsonb := '[]'::jsonb;
  reg int; iss int; pg int; ps int; cg int; cs int; vg int; vs int; cur int; margin int; top1 int; top2 int; dev int; recount_diff int;
  lbl text; errs int := 0; warns int := 0; done boolean; gl text; sl text;
begin
  if not public.is_staff(auth.uid()) then return jsonb_build_object('checks', '[]'::jsonb, 'errors', 0, 'warnings', 0); end if;
  select * into e from public.elections order by created_at desc limit 1;
  if not found then return jsonb_build_object('checks', '[]'::jsonb, 'errors', 0, 'warnings', 0); end if;
  select government_label, senate_label into gl, sl from public.election_config;

  for sch in select key from public.config_schools() order by ord loop
    continue when not exists (select 1 from public.race_candidates(e.id, 'exec-' || sch)) and not exists (select 1 from public.race_candidates(e.id, 'senate-' || sch));
    lbl := public.school_label(sch);
    reg := public.effective_registered(e.id, sch);
    iss := public.effective_issued(e.id, sch);
    select printed_government, printed_senate into pg, ps from public.election_integrity where election_id = e.id and school = sch;
    cg := (select count(*) from public.ballots b where b.election_id = e.id and b.race = 'exec-' || sch and b.round = public.current_round(e.id, 'exec-' || sch) and b.voided_at is null);
    cs := (select count(*) from public.ballots b where b.election_id = e.id and b.race = 'senate-' || sch and b.round = public.current_round(e.id, 'senate-' || sch) and b.voided_at is null);
    dev := 0;
    done := exists (select 1 from public.race_confirmations x where x.election_id = e.id and x.race = 'exec-' || sch)
            and (not exists (select 1 from public.race_candidates(e.id, 'senate-' || sch)) or exists (select 1 from public.race_confirmations x where x.election_id = e.id and x.race = 'senate-' || sch));

    if pg is null and ps is null then checks := checks || jsonb_build_object('id', 'printed-missing-' || sch, 'level', 'warn', 'school', sch, 'title', lbl || ': printed ballots not entered', 'detail', 'Enter how many ballots were printed so printing and issuing can be compared.'); end if;
    if iss is null then checks := checks || jsonb_build_object('id', 'issued-missing-' || sch, 'level', 'warn', 'school', sch, 'title', lbl || ': ballots issued unknown', 'detail', 'No polling-desk check-ins and no number entered by an admin.'); end if;

    if iss is not null and pg is not null and iss > pg then
      dev := greatest(dev, iss - pg);
      checks := checks || jsonb_build_object('id', 'issued-gt-printed-gov-' || sch, 'level', 'error', 'school', sch, 'title', lbl || ': more ' || gl || ' ballots issued than printed', 'detail', iss || ' issued, ' || pg || ' printed.');
    end if;
    if iss is not null and ps is not null and iss > ps then
      dev := greatest(dev, iss - ps);
      checks := checks || jsonb_build_object('id', 'issued-gt-printed-sen-' || sch, 'level', 'error', 'school', sch, 'title', lbl || ': more ' || sl || ' ballots issued than printed', 'detail', iss || ' issued, ' || ps || ' printed.');
    end if;
    if iss is not null and reg is not null and iss > reg then
      dev := greatest(dev, iss - reg);
      checks := checks || jsonb_build_object('id', 'issued-gt-registered-' || sch, 'level', 'error', 'school', sch, 'title', lbl || ': more ballots issued than registered voters', 'detail', iss || ' issued, ' || reg || ' registered.');
    end if;
    if iss is not null and cg > iss then
      dev := greatest(dev, cg - iss);
      checks := checks || jsonb_build_object('id', 'counted-gt-issued-gov-' || sch, 'level', 'error', 'school', sch, 'title', lbl || ': more ' || gl || ' ballots counted than issued', 'detail', cg || ' counted, ' || iss || ' issued. Ballots may have been added.');
    end if;
    if iss is not null and cs > iss then
      dev := greatest(dev, cs - iss);
      checks := checks || jsonb_build_object('id', 'counted-gt-issued-sen-' || sch, 'level', 'error', 'school', sch, 'title', lbl || ': more ' || sl || ' ballots counted than issued', 'detail', cs || ' counted, ' || iss || ' issued. Ballots may have been added.');
    end if;
    if reg is not null and greatest(cg, cs) > reg then
      dev := greatest(dev, greatest(cg, cs) - reg);
      checks := checks || jsonb_build_object('id', 'counted-gt-registered-' || sch, 'level', 'error', 'school', sch, 'title', lbl || ': more ballots counted than registered voters', 'detail', greatest(cg, cs) || ' counted, ' || reg || ' registered.');
    end if;
    if done and cg <> cs and (cg > 0 or cs > 0) then
      dev := greatest(dev, abs(cg - cs));
      checks := checks || jsonb_build_object('id', 'gov-sen-differ-' || sch, 'level', case when abs(cg - cs) > greatest(3, coalesce(iss, cg) * 0.02) then 'error' else 'warn' end, 'school', sch,
        'title', lbl || ': ' || gl || ' and ' || sl || ' counts differ', 'detail', 'Each voter gets both ballots, but ' || cg || ' ' || gl || ' and ' || cs || ' ' || sl || ' ballots were counted.');
    end if;
    if done and iss is not null and greatest(cg, cs) < iss and (cg > 0 or cs > 0) then
      checks := checks || jsonb_build_object('id', 'issued-not-counted-' || sch, 'level', 'warn', 'school', sch, 'title', lbl || ': issued ballots not counted', 'detail', (iss - greatest(cg, cs)) || ' ballots were issued but not found in the count (not cast, spoiled or lost). They should be accounted for.');
    end if;
    if pg is not null and iss is not null and pg >= iss then
      checks := checks || jsonb_build_object('id', 'unused-' || sch, 'level', 'ok', 'school', sch, 'title', lbl || ': unused ballots', 'detail', (pg - iss) || ' ' || gl || ' ballots were printed but not issued.');
    end if;
  end loop;

  for r in select race from public.config_races() loop
    continue when not exists (select 1 from public.race_candidates(e.id, r));
    sch := split_part(r, '-', 2);
    lbl := public.school_label(sch) || ' ' || (case when r like 'exec-%' then gl else sl end);
    cur := public.current_round(e.id, r);
    vg := (select count(*) from public.ballots b where b.election_id = e.id and b.race = r and b.round = cur and b.voided_at is not null);
    cg := (select count(*) from public.ballots b where b.election_id = e.id and b.race = r and b.round = cur);
    if cg >= 10 and vg * 100 > cg * 10 then
      checks := checks || jsonb_build_object('id', 'many-voided-' || r, 'level', 'warn', 'school', sch, 'race', r, 'title', lbl || ': many ballots were undone', 'detail', vg || ' of ' || cg || ' entered ballots were voided. Check the ballot history for who undid them.');
    end if;
    if cur > 1 then
      recount_diff := (
        select coalesce(sum(abs(coalesce(a.n, 0) - coalesce(b.n, 0))), 0) from (
          select c.id, (select count(*) from public.ballots x where x.election_id = e.id and x.race = r and x.round = cur and x.voided_at is null and x.kind = 'valid' and c.id = any(x.choices)) n from public.race_candidates(e.id, r) c) a
        join (select c.id, (select count(*) from public.ballots x where x.election_id = e.id and x.race = r and x.round = cur - 1 and x.voided_at is null and x.kind = 'valid' and c.id = any(x.choices)) n from public.race_candidates(e.id, r) c) b on a.id = b.id);
      checks := checks || jsonb_build_object('id', 'recount-' || r, 'level', case when recount_diff > 0 then 'error' else 'ok' end, 'school', sch, 'race', r,
        'title', lbl || ': round ' || cur || ' compared with round ' || (cur - 1), 'detail', case when recount_diff > 0 then 'The recount differs from the earlier count by ' || recount_diff || ' vote(s) in total.' else 'The recount matches the earlier count.' end);
    end if;
  end loop;

  -- Problems that are large enough to change a Government result
  for sch in select key from public.config_schools() order by ord loop
    continue when not exists (select 1 from public.race_candidates(e.id, 'exec-' || sch));
    reg := public.effective_registered(e.id, sch); iss := public.effective_issued(e.id, sch);
    cg := (select count(*) from public.ballots b where b.election_id = e.id and b.race = 'exec-' || sch and b.round = public.current_round(e.id, 'exec-' || sch) and b.voided_at is null);
    cs := (select count(*) from public.ballots b where b.election_id = e.id and b.race = 'senate-' || sch and b.round = public.current_round(e.id, 'senate-' || sch) and b.voided_at is null);
    cur := public.current_round(e.id, 'exec-' || sch);
    select max(v), (array_agg(v order by v desc))[2] into top1, top2 from (
      select (select count(*) from public.ballots x where x.election_id = e.id and x.race = 'exec-' || sch and x.round = cur and x.voided_at is null and x.kind = 'valid' and c.id = any(x.choices))::int v
      from public.race_candidates(e.id, 'exec-' || sch) c) q;
    margin := coalesce(top1, 0) - coalesce(top2, 0);
    done := exists (select 1 from public.race_confirmations x where x.election_id = e.id and x.race = 'exec-' || sch)
            and (not exists (select 1 from public.race_candidates(e.id, 'senate-' || sch)) or exists (select 1 from public.race_confirmations x where x.election_id = e.id and x.race = 'senate-' || sch));
    dev := greatest(case when iss is not null then greatest(cg - iss, 0) else 0 end,
                    case when done then abs(cg - cs) else 0 end,
                    case when done and iss is not null then greatest(iss - greatest(cg, cs), 0) else 0 end);
    if dev > 0 and coalesce(top1, 0) > 0 and dev >= margin then
      checks := checks || jsonb_build_object('id', 'margin-' || sch, 'level', 'error', 'school', sch, 'race', 'exec-' || sch,
        'title', public.school_label(sch) || ' ' || gl || ': the gap is as large as the winning margin',
        'detail', 'The winner leads by ' || margin || ' vote(s), but the numbers differ by up to ' || dev || ' ballot(s). The result cannot be trusted until it is recounted or the election is repeated.');
    end if;
  end loop;

  select count(*) filter (where c ->> 'level' = 'error'), count(*) filter (where c ->> 'level' = 'warn') into errs, warns from jsonb_array_elements(checks) c;
  return jsonb_build_object('checks', checks, 'errors', errs, 'warnings', warns);
end $$;

-- Name: record_ballot(text, text, uuid[], text, uuid); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.record_ballot(p_race text, p_kind text, p_choices uuid[] DEFAULT '{}'::uuid[], p_device text DEFAULT NULL::text, p_ref uuid DEFAULT NULL::uuid) RETURNS integer
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare e public.elections%rowtype; maxc int; n int; cur int;
begin
  if not public.is_staff(auth.uid()) then raise exception 'Only staff can count ballots.'; end if;
  select * into e from public.elections order by created_at desc limit 1;
  if not found or e.counting_status <> 'counting' then raise exception 'Counting is not open.'; end if;
  if exists (select 1 from public.race_confirmations where election_id = e.id and race = p_race) then raise exception 'This race is confirmed. An admin must reopen it.'; end if;
  if not exists (select 1 from public.race_candidates(e.id, p_race)) then raise exception 'Unknown race.'; end if;
  cur := public.current_round(e.id, p_race);
  -- Already saved (a retry or a double send): do not add it again.
  if p_ref is not null and exists (select 1 from public.ballots where client_ref = p_ref) then
    select count(*) into n from public.ballots where election_id = e.id and race = p_race and round = cur and voided_at is null;
    return n;
  end if;
  maxc := case when p_race like 'senate-%' then (select senate_max_choices from public.election_config) else 1 end;
  p_choices := coalesce(p_choices, '{}');
  if p_kind = 'valid' then
    if cardinality(p_choices) < 1 or cardinality(p_choices) > maxc then raise exception 'Choose between 1 and % candidate(s), or mark the ballot invalid.', maxc; end if;
    if (select count(distinct x) from unnest(p_choices) x) <> cardinality(p_choices) then raise exception 'A candidate can only be marked once per ballot.'; end if;
    if exists (select 1 from unnest(p_choices) x where x not in (select c.id from public.race_candidates(e.id, p_race) c)) then raise exception 'Unknown candidate for this race.'; end if;
  elsif p_kind in ('invalid', 'blank') then
    p_choices := '{}';
  else
    raise exception 'Unknown ballot type.';
  end if;
  insert into public.ballots (election_id, race, kind, choices, entered_by, round, device_id, client_ref)
    values (e.id, p_race, p_kind, p_choices, auth.uid(), cur, nullif(left(p_device, 64), ''), p_ref);
  select count(*) into n from public.ballots where election_id = e.id and race = p_race and round = cur and voided_at is null;
  return n;
end $$;

-- Name: reopen_race(text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.reopen_race(p_race text) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare e public.elections%rowtype;
begin
  if not public.is_admin(auth.uid()) then raise exception 'Only an admin can reopen a race.'; end if;
  select * into e from public.elections order by created_at desc limit 1;
  if not found or e.counting_status <> 'counting' then raise exception 'Reopen the election first.'; end if;
  delete from public.race_confirmations where election_id = e.id and race = p_race;
  insert into public.audit_logs (actor_id, action, entity_type, metadata) values (auth.uid(), 'results.reopened', 'election_results', jsonb_build_object('race', p_race, 'election_id', e.id));
end $$;

-- Name: save_candidates(text, jsonb); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.save_candidates(p_race text, p_entries jsonb) RETURNS integer
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare e public.elections%rowtype; x jsonb; i int := 0;
begin
  if not public.is_admin(auth.uid()) then raise exception 'Only an admin can edit the candidates.'; end if;
  if not exists (select 1 from public.config_races() where race = p_race) then raise exception 'Unknown race.'; end if;
  select * into e from public.elections order by created_at desc limit 1;
  if not found then raise exception 'No election is configured.'; end if;
  if exists (select 1 from public.ballots where election_id = e.id and race = p_race) then
    raise exception 'Ballots were already counted in this race, so the candidate list is locked.';
  end if;
  if exists (select 1 from public.race_confirmations where election_id = e.id and race = p_race) then
    raise exception 'This race is confirmed, so the candidate list is locked.';
  end if;
  if jsonb_typeof(p_entries) <> 'array' or jsonb_array_length(p_entries) > 60 then raise exception 'Enter between 0 and 60 candidates.'; end if;
  delete from public.manual_candidates where election_id = e.id and race = p_race;
  for x in select * from jsonb_array_elements(p_entries) loop
    continue when coalesce(trim(x ->> 'label'), '') = '';
    i := i + 1;
    insert into public.manual_candidates (election_id, race, label, sub, members, ord)
      values (e.id, p_race, trim(x ->> 'label'), nullif(trim(coalesce(x ->> 'sub', '')), ''),
              case when jsonb_typeof(x -> 'members') = 'array' then x -> 'members' else '[]'::jsonb end, i);
  end loop;
  insert into public.audit_logs (actor_id, action, entity_type, metadata)
    values (auth.uid(), 'candidates.saved', 'manual_candidates', jsonb_build_object('race', p_race, 'count', i));
  return i;
end $$;

-- Name: save_config(jsonb); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.save_config(p jsonb) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $_$
declare
  cur public.election_config%rowtype; s jsonb; keys text[] := '{}'; k text; lo int; hi int; used jsonb := '[]'::jsonb; seats int; maxc int; locked boolean;
  doms text[]; old_keys text[]; schools_new jsonb := '[]'::jsonb;
begin
  if not public.is_admin(auth.uid()) then raise exception 'Only an admin can change the settings.'; end if;
  select * into cur from public.election_config where id;
  locked := exists (select 1 from public.ballots);

  if coalesce(trim(p ->> 'organizationName'), '') = '' or coalesce(trim(p ->> 'siteName'), '') = '' then raise exception 'The organization and site names cannot be empty.'; end if;
  seats := (p ->> 'senateSeats')::int; maxc := (p ->> 'senateMaxChoices')::int;
  if seats is null or seats < 1 or seats > 50 then raise exception 'Senate seats must be between 1 and 50.'; end if;
  if maxc is null or maxc < 1 or maxc > 10 then raise exception 'Votes per Senate ballot must be between 1 and 10.'; end if;
  if jsonb_typeof(p -> 'schools') <> 'array' or jsonb_array_length(p -> 'schools') < 1 or jsonb_array_length(p -> 'schools') > 8 then raise exception 'Add between 1 and 8 schools.'; end if;

  for s in select * from jsonb_array_elements(p -> 'schools') loop
    k := lower(trim(s ->> 'key')); lo := (s ->> 'minGrade')::int; hi := (s ->> 'maxGrade')::int;
    if k !~ '^[a-z0-9_]{1,20}$' then raise exception 'A school key may only use letters, digits and underscores.'; end if;
    if k = any(keys) then raise exception 'Each school needs a different key.'; end if;
    if coalesce(trim(s ->> 'label'), '') = '' then raise exception 'Every school needs a name.'; end if;
    if lo is null or hi is null or lo > hi then raise exception 'Check the grade range of %.', k; end if;
    if exists (select 1 from jsonb_array_elements(used) u where lo <= (u ->> 1)::int and hi >= (u ->> 0)::int) then raise exception 'Grade ranges of schools cannot overlap.'; end if;
    used := used || jsonb_build_array(jsonb_build_array(lo, hi));
    keys := keys || k;
    schools_new := schools_new || jsonb_build_object('key', k, 'label', trim(s ->> 'label'), 'min_grade', lo, 'max_grade', hi);
  end loop;

  if locked then
    select array_agg(key) into old_keys from public.config_schools();
    if (select array_agg(x order by x) from unnest(keys) x) is distinct from (select array_agg(x order by x) from unnest(old_keys) x) then raise exception 'Ballots have been entered, so schools cannot be added or removed.'; end if;
    if exists (select 1 from jsonb_array_elements(schools_new) n join public.config_schools() o on o.key = n ->> 'key' where o.min_grade <> (n ->> 'min_grade')::int or o.max_grade <> (n ->> 'max_grade')::int) then raise exception 'Ballots have been entered, so grade ranges cannot change.'; end if;
    if maxc <> cur.senate_max_choices then raise exception 'Ballots have been entered, so votes per Senate ballot cannot change.'; end if;
  end if;

  select coalesce(array_agg(lower(trim(x))), '{}') into doms from jsonb_array_elements_text(coalesce(p -> 'emailDomains', '[]'::jsonb)) x where trim(x) <> '';

  update public.election_config set
    organization_name = trim(p ->> 'organizationName'), site_name = trim(p ->> 'siteName'), tagline = coalesce(trim(p ->> 'tagline'), ''),
    logo_url = coalesce(nullif(trim(p ->> 'logoUrl'), ''), logo_url), email_domains = doms, schools = schools_new,
    senate_seats = seats, senate_max_choices = maxc,
    government_label = coalesce(nullif(trim(p ->> 'governmentLabel'), ''), government_label), senate_label = coalesce(nullif(trim(p ->> 'senateLabel'), ''), senate_label),
    updated_by = auth.uid(), updated_at = now()
  where id;
  insert into public.audit_logs (actor_id, action, entity_type, metadata) values (auth.uid(), 'config.updated', 'election_config', jsonb_build_object('before', to_jsonb(cur), 'after', p));
end $_$;

-- Name: save_poll(uuid, text, text, text, integer, timestamp with time zone, text, text[]); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.save_poll(p_id uuid, p_title text, p_description text, p_kind text, p_max integer, p_closes_at timestamp with time zone, p_show_results text, p_options text[]) RETURNS uuid
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare
  pid uuid := p_id; v_title text := trim(coalesce(p_title, '')); v_descr text := nullif(trim(coalesce(p_description, '')), '');
  labels text[] := array[]::text[]; raw text; l text; n int; maxc int; existing public.polls%rowtype;
begin
  if not public.can_run_government(auth.uid()) then raise exception 'Only the secretary or an administrator can set up a vote.'; end if;
  if char_length(v_title) < 3 then raise exception 'Give the vote a title of at least 3 characters.'; end if;
  if char_length(v_title) > 200 then raise exception 'That title is too long.'; end if;
  if v_descr is not null and char_length(v_descr) > 2000 then raise exception 'That description is too long.'; end if;
  if p_kind not in ('single','multiple') then raise exception 'Choose single or multiple choice.'; end if;
  if p_show_results not in ('live','after_close') then raise exception 'Choose when results are shown.'; end if;

  foreach raw in array coalesce(p_options, array[]::text[]) loop
    l := trim(coalesce(raw, ''));
    if l <> '' then
      if char_length(l) > 120 then raise exception 'An option is longer than 120 characters.'; end if;
      if exists (select 1 from unnest(labels) x where lower(x) = lower(l)) then raise exception 'Two options are the same: %.', l; end if;
      labels := labels || l;
    end if;
  end loop;
  n := coalesce(array_length(labels, 1), 0);
  if n < 2 then raise exception 'A vote needs at least 2 options.'; end if;
  if n > 12 then raise exception 'A vote can have at most 12 options.'; end if;
  if p_kind = 'multiple' and n < 3 then raise exception 'Choose-several votes need at least 3 options.'; end if;
  maxc := case when p_kind = 'single' then 1 else least(greatest(coalesce(p_max, 2), 2), n - 1) end;
  if p_closes_at is not null and p_closes_at <= now() then raise exception 'The closing time must be in the future.'; end if;

  if pid is null then
    insert into public.polls (title, description, kind, max_choices, show_results, closes_at, created_by)
      values (v_title, v_descr, p_kind, maxc, p_show_results, p_closes_at, auth.uid()) returning id into pid;
  else
    select * into existing from public.polls where id = pid for update;
    if not found then raise exception 'That vote no longer exists.'; end if;
    if existing.status <> 'draft' then raise exception 'Only a draft can be edited. Once voting opens the question and options are fixed.'; end if;
    update public.polls set title = v_title, description = v_descr, kind = p_kind, max_choices = maxc, show_results = p_show_results, closes_at = p_closes_at
      where id = pid;
    delete from public.poll_options where poll_id = pid;
  end if;
  insert into public.poll_options (poll_id, label, position)
    select pid, x.label, x.ord from unnest(labels) with ordinality as x(label, ord);
  return pid;
end $$;

-- Name: school_label(text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.school_label(p_key text) RETURNS text
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
  select coalesce((select label from public.config_schools() where key = p_key), p_key);
$$;

-- Name: school_of_grade(integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.school_of_grade(g integer) RETURNS text
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
  select key from public.config_schools() where g is not null and g between min_grade and max_grade order by ord limit 1;
$$;

-- Name: search_students(text, integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.search_students(q text, lim integer DEFAULT 8) RETURNS TABLE(id uuid, full_name text, grade_level integer, issued boolean)
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
  select p.id, p.full_name, p.grade_level,
         exists (select 1 from public.ballot_checkins c
                 where c.student_id = p.id
                   and c.election_id = (select e.id from public.elections e order by e.created_at desc limit 1))
  from public.profiles p
  where public.can_run_polls(auth.uid())
    and p.grade_level is not null
    and length(trim(coalesce(q, ''))) >= 2
    and p.full_name ilike '%' || trim(q) || '%'
  order by p.full_name
  limit least(greatest(lim, 1), 20);
$$;

-- Name: senate_vote_checks(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.senate_vote_checks() RETURNS jsonb
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare
  e public.elections%rowtype; r text; sch text; lbl text; cur int; maxc int; iss int; marks int; over int; valid int; cnt int; checks jsonb := '[]'::jsonb;
begin
  if not public.is_staff(auth.uid()) then return checks; end if;
  select * into e from public.elections order by created_at desc limit 1;
  if not found then return checks; end if;
  select senate_max_choices into maxc from public.election_config;
  for r in select race from public.config_races() where race like 'senate-%' loop
    continue when not exists (select 1 from public.race_candidates(e.id, r));
    sch := split_part(r, '-', 2);
    lbl := public.school_label(sch) || ' Senate';
    cur := public.current_round(e.id, r);
    iss := public.effective_issued(e.id, sch);
    select count(*), coalesce(sum(cardinality(choices)), 0), count(*) filter (where cardinality(choices) > maxc)
      into valid, marks, over
      from public.ballots where election_id = e.id and race = r and round = cur and voided_at is null and kind = 'valid';
    select count(*) into cnt from public.ballots where election_id = e.id and race = r and round = cur and voided_at is null;
    continue when cnt = 0;
    if over > 0 then
      checks := checks || jsonb_build_object('id', 'senate-over-marked-' || r, 'level', 'error', 'school', sch, 'race', r, 'title', lbl || ': ballots with more than ' || maxc || ' marks',
        'detail', over || ' ballot(s) have more than ' || maxc || ' marks, which the paper ballot does not allow. The count may have been tampered with.');
    end if;
    if iss is null then
      checks := checks || jsonb_build_object('id', 'senate-votes-unknown-' || r, 'level', 'warn', 'school', sch, 'race', r, 'title', lbl || ': votes cannot be checked against signatures',
        'detail', 'Enter the number of signatures so the ' || marks || ' votes can be compared with the ' || maxc || ' per ballot limit.');
    elsif marks > maxc * iss then
      checks := checks || jsonb_build_object('id', 'senate-votes-gt-signatures-' || r, 'level', 'error', 'school', sch, 'race', r, 'title', lbl || ': more votes than the signatures allow',
        'detail', marks || ' votes were counted, but ' || iss || ' signatures allow at most ' || (maxc * iss) || ' (' || maxc || ' per ballot). The count may have been tampered with.');
    elsif over = 0 then
      checks := checks || jsonb_build_object('id', 'senate-votes-ok-' || r, 'level', 'ok', 'school', sch, 'race', r, 'title', lbl || ': votes are within the signature limit',
        'detail', marks || ' votes on ' || valid || ' valid ballots, at most ' || (maxc * iss) || ' allowed by ' || iss || ' signatures.');
    end if;
  end loop;
  return checks;
end $$;

-- Name: set_counting(text, text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.set_counting(p_status text, p_acknowledge text DEFAULT NULL::text) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare e public.elections%rowtype; r text; rec jsonb; chain jsonb; summary text;
begin
  if not public.is_admin(auth.uid()) then raise exception 'Only an admin can start or end counting.'; end if;
  select * into e from public.elections order by created_at desc limit 1;
  if not found then raise exception 'No election is configured.'; end if;
  if p_status = 'counting' then
    if e.counting_status = 'counting' then return jsonb_build_object('ok', true); end if;
    update public.elections set counting_status = 'counting', counting_started_at = coalesce(counting_started_at, now()), counting_ended_at = null where id = e.id;
    insert into public.audit_logs (actor_id, action, entity_type, entity_id, metadata) values (auth.uid(), 'election.counting', 'elections', e.id, '{}'::jsonb);
    return jsonb_build_object('ok', true);
  elsif p_status = 'ended' then
    if e.counting_status <> 'counting' then raise exception 'Counting has not started.'; end if;
    for r in select race from public.config_races() loop
      if exists (select 1 from public.race_candidates(e.id, r))
         and not exists (select 1 from public.race_confirmations where election_id = e.id and race = r) then
        raise exception 'Confirm every race before ending the election (%).', r;
      end if;
    end loop;
    rec := public.reconciliation();
    chain := public.verify_ballot_chain();
    if not (chain ->> 'ok')::boolean then
      rec := jsonb_set(rec, '{errors}', to_jsonb((rec ->> 'errors')::int + 1));
      rec := jsonb_set(rec, '{checks}', (rec -> 'checks') || jsonb_build_object('id', 'chain', 'level', 'error', 'title', 'Ballot history was changed', 'detail', 'The ballot chain is broken at ballot(s) ' || (chain ->> 'broken') || '. Ballots were removed or altered after being entered.'));
    end if;
    summary := (rec ->> 'errors') || ' problem(s), ' || (rec ->> 'warnings') || ' warning(s)';
    if (rec ->> 'errors')::int > 0 and (p_acknowledge is null or length(trim(p_acknowledge)) < 5) then
      perform public.notify_admins('Election integrity alert', 'The count could not be closed: ' || summary || '. Review the reconciliation, then recount, repeat the election, or end it with a written reason.', '/admin/election-results');
      insert into public.audit_logs (actor_id, action, entity_type, entity_id, metadata) values (auth.uid(), 'election.end_blocked', 'elections', e.id, jsonb_build_object('reconciliation', rec));
      return jsonb_build_object('ok', false, 'blocked', true, 'reconciliation', rec);
    end if;
    update public.elections set counting_status = 'ended', counting_ended_at = now() where id = e.id;
    if (rec ->> 'errors')::int > 0 or (rec ->> 'warnings')::int > 0 then
      perform public.notify_admins('Election ended with ' || summary, coalesce('Reason given: ' || nullif(trim(p_acknowledge), ''), 'Review the reconciliation report.'), '/admin/election-results');
    end if;
    insert into public.audit_logs (actor_id, action, entity_type, entity_id, metadata) values (auth.uid(), 'election.ended', 'elections', e.id, jsonb_build_object('reconciliation', rec, 'acknowledged', nullif(trim(coalesce(p_acknowledge, '')), '')));
    return jsonb_build_object('ok', true, 'reconciliation', rec);
  end if;
  raise exception 'Unknown status.';
end $$;

-- Name: set_election_enabled(boolean, text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.set_election_enabled(p_enabled boolean, p_reason text DEFAULT NULL::text) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare e public.elections%rowtype; reason text := nullif(trim(coalesce(p_reason, '')), '');
begin
  if not public.is_admin(auth.uid()) then raise exception 'Only an admin can change the election status.'; end if;
  select * into e from public.elections order by created_at desc limit 1;
  if not found then raise exception 'No election is configured.'; end if;
  if not p_enabled and reason is null then raise exception 'Add a reason before disabling the election.'; end if;

  update public.elections
  set is_enabled = p_enabled,
      disabled_at = case when p_enabled then null else now() end,
      disabled_by = case when p_enabled then null else auth.uid() end,
      disabled_reason = case when p_enabled then null else reason end,
      updated_at = now()
  where id = e.id;

  insert into public.audit_logs (actor_id, action, entity_type, entity_id, metadata)
  values (auth.uid(), case when p_enabled then 'election.enabled' else 'election.disabled' end, 'elections', e.id,
    jsonb_build_object('reason', reason, 'previouslyEnabled', e.is_enabled));
end $$;

-- Name: set_integrity(text, integer, integer, integer, integer, text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.set_integrity(p_school text, p_printed_government integer, p_printed_senate integer, p_issued integer, p_registered integer, p_note text DEFAULT NULL::text) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare e public.elections%rowtype; old jsonb;
begin
  if not public.is_admin(auth.uid()) then raise exception 'Only an admin can change the integrity numbers.'; end if;
  if not exists (select 1 from public.config_schools() where key = p_school) then raise exception 'Unknown school.'; end if;
  select * into e from public.elections order by created_at desc limit 1;
  if not found then raise exception 'No election is configured.'; end if;
  if e.counting_status = 'ended' then raise exception 'The election has ended. Reopen it to change these numbers.'; end if;
  select to_jsonb(i) into old from public.election_integrity i where election_id = e.id and school = p_school;
  insert into public.election_integrity (election_id, school, printed_government, printed_senate, issued_override, registered_override, note, updated_by, updated_at)
    values (e.id, p_school, p_printed_government, p_printed_senate, p_issued, p_registered, p_note, auth.uid(), now())
    on conflict (election_id, school) do update set printed_government = excluded.printed_government, printed_senate = excluded.printed_senate,
      issued_override = excluded.issued_override, registered_override = excluded.registered_override, note = excluded.note, updated_by = auth.uid(), updated_at = now();
  insert into public.audit_logs (actor_id, action, entity_type, metadata) values (auth.uid(), 'integrity.updated', 'election_integrity',
    jsonb_build_object('school', p_school, 'election_id', e.id, 'before', old, 'after', jsonb_build_object('printed_government', p_printed_government, 'printed_senate', p_printed_senate, 'issued', p_issued, 'registered', p_registered, 'note', p_note)));
end $$;

-- Name: set_poll_status(uuid, text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.set_poll_status(p_poll uuid, p_status text) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare p public.polls%rowtype; n int;
begin
  if not public.can_run_government(auth.uid()) then raise exception 'Only the secretary or an administrator can open or close a vote.'; end if;
  select * into p from public.polls where id = p_poll for update;
  if not found then raise exception 'That vote no longer exists.'; end if;
  if p_status = 'open' then
    if p.status <> 'draft' then raise exception 'Only a draft can be opened.'; end if;
    select count(*) into n from public.poll_options where poll_id = p.id;
    if n < 2 then raise exception 'Add at least 2 options before opening the vote.'; end if;
    if p.closes_at is not null and p.closes_at <= now() then raise exception 'The closing time has passed. Set a new one first.'; end if;
    update public.polls set status = 'open', opened_at = now() where id = p.id;
    insert into public.notifications (user_id, title, body, link)
      select pr.id, left('New vote: ' || p.title, 200), 'Cast your vote before it closes.', '/vote' from public.profiles pr;
  elsif p_status = 'closed' then
    if p.status <> 'open' then raise exception 'Only an open vote can be closed.'; end if;
    update public.polls set status = 'closed', closed_at = now() where id = p.id;
  else
    raise exception 'Unknown status.';
  end if;
end $$;

-- Name: set_updated_at(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.set_updated_at() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
begin new.updated_at = now(); return new; end;
$$;

-- Name: start_recount(text, text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.start_recount(p_race text, p_reason text) RETURNS integer
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare e public.elections%rowtype; cur int;
begin
  if not public.is_admin(auth.uid()) then raise exception 'Only an admin can start a recount.'; end if;
  if p_reason is null or length(trim(p_reason)) < 5 then raise exception 'Write the reason for the recount.'; end if;
  select * into e from public.elections order by created_at desc limit 1;
  if not found or e.counting_status <> 'counting' then raise exception 'Reopen the election to recount.'; end if;
  if not exists (select 1 from public.race_candidates(e.id, p_race)) then raise exception 'Unknown race.'; end if;
  cur := public.current_round(e.id, p_race) + 1;
  insert into public.race_rounds (election_id, race, round, started_by, reason) values (e.id, p_race, cur, auth.uid(), trim(p_reason))
    on conflict (election_id, race) do update set round = cur, started_by = auth.uid(), started_at = now(), reason = trim(p_reason);
  delete from public.race_confirmations where election_id = e.id and race = p_race;
  insert into public.audit_logs (actor_id, action, entity_type, metadata) values (auth.uid(), 'results.recount_started', 'election_results', jsonb_build_object('race', p_race, 'election_id', e.id, 'round', cur, 'reason', trim(p_reason)));
  perform public.notify_admins('Recount started: ' || p_race, 'Round ' || cur || '. Reason: ' || trim(p_reason), '/admin/election-results');
  return cur;
end $$;

-- Name: undo_ballot(text, text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.undo_ballot(p_race text, p_device text DEFAULT NULL::text) RETURNS integer
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare e public.elections%rowtype; bid uuid; n int; cur int;
begin
  if not public.is_staff(auth.uid()) then raise exception 'Only staff can count ballots.'; end if;
  select * into e from public.elections order by created_at desc limit 1;
  if not found or e.counting_status <> 'counting' then raise exception 'Counting is not open.'; end if;
  if exists (select 1 from public.race_confirmations where election_id = e.id and race = p_race) then raise exception 'This race is confirmed. An admin must reopen it.'; end if;
  cur := public.current_round(e.id, p_race);
  -- Only this laptop's own latest ballot, so two laptops on one account never undo each other.
  select id into bid from public.ballots
    where election_id = e.id and race = p_race and round = cur and voided_at is null and entered_by = auth.uid()
      and device_id is not distinct from nullif(left(p_device, 64), '')
    order by seq desc limit 1;
  if bid is null then raise exception 'You have no ballot to undo in this race on this laptop.'; end if;
  update public.ballots set voided_at = now(), voided_by = auth.uid() where id = bid;
  insert into public.audit_logs (actor_id, action, entity_type, entity_id, metadata) values (auth.uid(), 'ballot.voided', 'ballots', bid, jsonb_build_object('race', p_race, 'election_id', e.id, 'round', cur, 'device', nullif(left(p_device, 64), '')));
  select count(*) into n from public.ballots where election_id = e.id and race = p_race and round = cur and voided_at is null;
  return n;
end $$;

-- Name: verify_ballot_chain(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.verify_ballot_chain() RETURNS jsonb
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare e public.elections%rowtype; bad bigint[] := '{}'; n int := 0; b public.ballots;
begin
  if not public.is_staff(auth.uid()) then return jsonb_build_object('ok', true, 'checked', 0, 'broken', '[]'::jsonb); end if;
  select * into e from public.elections order by created_at desc limit 1;
  for b in select * from public.ballots where election_id = e.id order by seq loop
    n := n + 1;
    if b.hash is distinct from public.ballot_hash(b.prev_hash, b)
       or (b.prev_hash is not null and not exists (select 1 from public.ballots p where p.election_id = e.id and p.hash = b.prev_hash)) then
      bad := bad || b.seq;
    end if;
  end loop;
  -- The newest ballot is the one the chain tip points at; if it is gone, the last ballot was removed.
  if exists (select 1 from public.ballot_chain_tip t where t.election_id = e.id and t.hash is not null)
     and not exists (select 1 from public.ballots x join public.ballot_chain_tip t on t.election_id = x.election_id and t.hash = x.hash where x.election_id = e.id) then
    bad := bad || 0::bigint;
  end if;
  return jsonb_build_object('ok', cardinality(bad) = 0, 'checked', n, 'broken', to_jsonb(bad));
end $$;

-- Name: academic_years; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.academic_years (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    label text NOT NULL,
    start_date date NOT NULL,
    end_date date NOT NULL,
    is_current boolean DEFAULT false NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);

-- Name: announcements; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.announcements (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    title text NOT NULL,
    body text NOT NULL,
    published boolean DEFAULT false NOT NULL,
    published_at timestamp with time zone,
    author_id uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL
);

-- Name: audit_logs; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.audit_logs (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    actor_id uuid,
    action text NOT NULL,
    entity_type text,
    entity_id uuid,
    metadata jsonb,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);

-- Name: ballot_chain_tip; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.ballot_chain_tip (
    election_id uuid NOT NULL,
    hash text
);

-- Name: ballot_checkins; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.ballot_checkins (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    election_id uuid NOT NULL,
    student_id uuid NOT NULL,
    issued_by uuid,
    issued_at timestamp with time zone DEFAULT now() NOT NULL
);

-- Name: ballots_seq_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.ballots ALTER COLUMN seq ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME public.ballots_seq_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);

-- Name: election_config; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.election_config (
    id boolean DEFAULT true NOT NULL,
    organization_name text DEFAULT 'American School of Kosovo'::text NOT NULL,
    site_name text DEFAULT 'ASK Votes'::text NOT NULL,
    tagline text DEFAULT 'Student Government'::text NOT NULL,
    logo_url text DEFAULT '/images/logo-mark.png'::text NOT NULL,
    email_domains text[] DEFAULT ARRAY['askosova.org'::text] NOT NULL,
    schools jsonb DEFAULT '[{"key": "middle", "label": "Middle School", "max_grade": 8, "min_grade": 0}, {"key": "high", "label": "High School", "max_grade": 99, "min_grade": 9}]'::jsonb NOT NULL,
    senate_seats integer DEFAULT 5 NOT NULL,
    senate_max_choices integer DEFAULT 3 NOT NULL,
    government_label text DEFAULT 'Government'::text NOT NULL,
    senate_label text DEFAULT 'Senator'::text NOT NULL,
    updated_by uuid,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT election_config_id_check CHECK (id),
    CONSTRAINT election_config_senate_max_choices_check CHECK (((senate_max_choices >= 1) AND (senate_max_choices <= 10))),
    CONSTRAINT election_config_senate_seats_check CHECK (((senate_seats >= 1) AND (senate_seats <= 50)))
);

-- Name: election_integrity; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.election_integrity (
    election_id uuid NOT NULL,
    school text NOT NULL,
    printed_government integer,
    printed_senate integer,
    issued_override integer,
    registered_override integer,
    note text,
    updated_by uuid,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT election_integrity_issued_override_check CHECK ((issued_override >= 0)),
    CONSTRAINT election_integrity_printed_government_check CHECK ((printed_government >= 0)),
    CONSTRAINT election_integrity_printed_senate_check CHECK ((printed_senate >= 0)),
    CONSTRAINT election_integrity_registered_override_check CHECK ((registered_override >= 0))
);

-- Name: elections; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.elections (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    academic_year_id uuid,
    title text NOT NULL,
    timezone text DEFAULT 'Europe/Berlin'::text NOT NULL,
    current_stage text DEFAULT 'applications_not_open'::text NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    counting_status text DEFAULT 'not_started'::text NOT NULL,
    counting_started_at timestamp with time zone,
    counting_ended_at timestamp with time zone,
    is_enabled boolean DEFAULT true NOT NULL,
    disabled_at timestamp with time zone,
    disabled_by uuid,
    disabled_reason text,
    CONSTRAINT elections_counting_status_check CHECK ((counting_status = ANY (ARRAY['not_started'::text, 'counting'::text, 'ended'::text])))
);

-- Name: finance_categories; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.finance_categories (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    school text NOT NULL,
    name text NOT NULL,
    CONSTRAINT finance_categories_name_check CHECK (((length(TRIM(BOTH FROM name)) >= 1) AND (length(TRIM(BOTH FROM name)) <= 80))),
    CONSTRAINT finance_categories_school_check CHECK ((school = ANY (ARRAY['hs'::text, 'ms'::text, 'joint'::text])))
);

-- Name: finance_entries; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.finance_entries (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    school text NOT NULL,
    category_id uuid,
    item_id uuid,
    kind text NOT NULL,
    amount_cents bigint NOT NULL,
    quantity integer DEFAULT 1 NOT NULL,
    method text NOT NULL,
    note text NOT NULL,
    recorded_by uuid NOT NULL,
    request_id uuid NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT finance_entries_check CHECK ((((kind = 'expense'::text) AND (amount_cents < 0)) OR ((kind = ANY (ARRAY['income'::text, 'sale'::text])) AND (amount_cents >= 0)))),
    CONSTRAINT finance_entries_kind_check CHECK ((kind = ANY (ARRAY['income'::text, 'expense'::text, 'sale'::text]))),
    CONSTRAINT finance_entries_method_check CHECK ((method = ANY (ARRAY['cash'::text, 'card'::text, 'other'::text]))),
    CONSTRAINT finance_entries_note_check CHECK (((length(note) >= 1) AND (length(note) <= 500))),
    CONSTRAINT finance_entries_quantity_check CHECK ((quantity > 0)),
    CONSTRAINT finance_entries_school_check CHECK ((school = ANY (ARRAY['hs'::text, 'ms'::text, 'joint'::text])))
);

-- Name: finance_items; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.finance_items (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    school text NOT NULL,
    category_id uuid NOT NULL,
    name text NOT NULL,
    kind text NOT NULL,
    price_cents integer NOT NULL,
    stock integer,
    active boolean DEFAULT true NOT NULL,
    CONSTRAINT finance_items_kind_check CHECK ((kind = ANY (ARRAY['item'::text, 'ticket'::text, 'service'::text]))),
    CONSTRAINT finance_items_name_check CHECK (((length(TRIM(BOTH FROM name)) >= 1) AND (length(TRIM(BOTH FROM name)) <= 160))),
    CONSTRAINT finance_items_price_cents_check CHECK (((price_cents >= 0) AND (price_cents <= 100000000))),
    CONSTRAINT finance_items_school_check CHECK ((school = ANY (ARRAY['hs'::text, 'ms'::text, 'joint'::text]))),
    CONSTRAINT finance_items_stock_check CHECK ((stock >= 0))
);

-- Name: treasury_entries; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.treasury_entries (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    event_id uuid,
    kind text NOT NULL,
    quantity integer DEFAULT 1 NOT NULL,
    amount_cents integer NOT NULL,
    payment_method text,
    note text,
    recorded_by uuid NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT treasury_entries_kind_check CHECK ((kind = ANY (ARRAY['ticket_sale'::text, 'refund'::text, 'expense'::text, 'adjustment'::text]))),
    CONSTRAINT treasury_entries_payment_method_check CHECK ((payment_method = ANY (ARRAY['cash'::text, 'card'::text, 'other'::text]))),
    CONSTRAINT treasury_entries_quantity_check CHECK ((quantity <> 0))
);

-- Name: treasury_events; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.treasury_events (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    title text NOT NULL,
    school text NOT NULL,
    ticket_price_cents integer DEFAULT 0 NOT NULL,
    status text DEFAULT 'draft'::text NOT NULL,
    created_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT treasury_events_school_check CHECK ((school = ANY (ARRAY['hs'::text, 'ms'::text, 'joint'::text]))),
    CONSTRAINT treasury_events_status_check CHECK ((status = ANY (ARRAY['draft'::text, 'on_sale'::text, 'closed'::text]))),
    CONSTRAINT treasury_events_ticket_price_cents_check CHECK ((ticket_price_cents >= 0)),
    CONSTRAINT treasury_events_title_check CHECK (((char_length(title) >= 2) AND (char_length(title) <= 160)))
);

-- Name: finance_ledger; Type: VIEW; Schema: public; Owner: -
--

CREATE VIEW public.finance_ledger WITH (security_invoker='true') AS
 SELECT finance_entries.id,
    finance_entries.school,
    finance_entries.kind,
    finance_entries.amount_cents,
    finance_entries.quantity,
    finance_entries.method,
    finance_entries.note,
    finance_entries.created_at
   FROM public.finance_entries
UNION ALL
 SELECT t.id,
    e.school,
    t.kind,
    (t.amount_cents)::bigint AS amount_cents,
    t.quantity,
    COALESCE(t.payment_method, 'other'::text) AS method,
    (e.title || COALESCE((' · '::text || t.note), ''::text)) AS note,
    t.created_at
   FROM (public.treasury_entries t
     JOIN public.treasury_events e ON ((e.id = t.event_id)));

-- Name: gov_action_items; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.gov_action_items (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    meeting_id uuid,
    title text NOT NULL,
    assignee_id uuid,
    due_on date,
    done boolean DEFAULT false NOT NULL,
    done_at timestamp with time zone,
    created_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);

-- Name: gov_agenda_items; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.gov_agenda_items (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    meeting_id uuid NOT NULL,
    "position" integer DEFAULT 0 NOT NULL,
    title text NOT NULL,
    kind text DEFAULT 'discussion'::text NOT NULL,
    presenter_id uuid,
    minutes_allotted integer,
    notes text,
    done boolean DEFAULT false NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT gov_agenda_items_kind_check CHECK ((kind = ANY (ARRAY['report'::text, 'discussion'::text, 'motion'::text, 'announcement'::text, 'other'::text]))),
    CONSTRAINT gov_agenda_items_minutes_allotted_check CHECK (((minutes_allotted IS NULL) OR ((minutes_allotted >= 1) AND (minutes_allotted <= 480))))
);

-- Name: gov_attendance; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.gov_attendance (
    meeting_id uuid NOT NULL,
    user_id uuid NOT NULL,
    status text NOT NULL,
    note text,
    recorded_by uuid,
    recorded_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT gov_attendance_status_check CHECK ((status = ANY (ARRAY['present'::text, 'late'::text, 'excused'::text, 'absent'::text])))
);

-- Name: gov_meetings; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.gov_meetings (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    title text NOT NULL,
    body text DEFAULT 'senate'::text NOT NULL,
    starts_at timestamp with time zone NOT NULL,
    ends_at timestamp with time zone,
    location text,
    status text DEFAULT 'scheduled'::text NOT NULL,
    minutes text,
    minutes_status text DEFAULT 'none'::text NOT NULL,
    minutes_approved_at timestamp with time zone,
    minutes_approved_by uuid,
    created_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    display_code character(4) NOT NULL,
    CONSTRAINT gov_meetings_body_check CHECK ((body = ANY (ARRAY['senate'::text, 'executive'::text, 'joint'::text]))),
    CONSTRAINT gov_meetings_check CHECK (((ends_at IS NULL) OR (ends_at >= starts_at))),
    CONSTRAINT gov_meetings_minutes_status_check CHECK ((minutes_status = ANY (ARRAY['none'::text, 'draft'::text, 'approved'::text]))),
    CONSTRAINT gov_meetings_status_check CHECK ((status = ANY (ARRAY['scheduled'::text, 'in_progress'::text, 'completed'::text, 'cancelled'::text])))
);

-- Name: gov_motion_ballots; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.gov_motion_ballots (
    motion_id uuid NOT NULL,
    user_id uuid NOT NULL,
    choice text NOT NULL,
    cast_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT gov_motion_ballots_choice_check CHECK ((choice = ANY (ARRAY['yes'::text, 'no'::text, 'abstain'::text])))
);

-- Name: gov_motions; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.gov_motions (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    meeting_id uuid NOT NULL,
    agenda_item_id uuid,
    text text NOT NULL,
    moved_by uuid,
    seconded_by uuid,
    status text DEFAULT 'pending'::text NOT NULL,
    votes_yes integer DEFAULT 0 NOT NULL,
    votes_no integer DEFAULT 0 NOT NULL,
    votes_abstain integer DEFAULT 0 NOT NULL,
    voted_at timestamp with time zone,
    created_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    voting_open boolean DEFAULT false NOT NULL,
    ballot_visibility text DEFAULT 'open'::text NOT NULL,
    CONSTRAINT gov_motions_ballot_visibility_check CHECK ((ballot_visibility = ANY (ARRAY['open'::text, 'anonymous'::text]))),
    CONSTRAINT gov_motions_check CHECK (((moved_by IS NULL) OR (seconded_by IS NULL) OR (moved_by <> seconded_by))),
    CONSTRAINT gov_motions_status_check CHECK ((status = ANY (ARRAY['pending'::text, 'passed'::text, 'failed'::text, 'tabled'::text, 'withdrawn'::text]))),
    CONSTRAINT gov_motions_votes_abstain_check CHECK ((votes_abstain >= 0)),
    CONSTRAINT gov_motions_votes_no_check CHECK ((votes_no >= 0)),
    CONSTRAINT gov_motions_votes_yes_check CHECK ((votes_yes >= 0))
);

-- Name: government_members; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.government_members (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    office text NOT NULL,
    grade_level integer,
    term text,
    status text DEFAULT 'active'::text NOT NULL,
    started_on date DEFAULT CURRENT_DATE NOT NULL,
    ended_on date,
    note text,
    created_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT government_members_grade_level_check CHECK (((grade_level IS NULL) OR ((grade_level >= 1) AND (grade_level <= 13)))),
    CONSTRAINT government_members_office_check CHECK ((office = ANY (ARRAY['hs_president'::text, 'hs_vice_president'::text, 'hs_secretary'::text, 'hs_treasurer'::text, 'ms_president'::text, 'ms_vice_president'::text, 'ms_secretary'::text, 'ms_treasurer'::text, 'hs_senator'::text, 'ms_senator'::text]))),
    CONSTRAINT government_members_status_check CHECK ((status = ANY (ARRAY['active'::text, 'ended'::text])))
);

-- Name: manual_candidates; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.manual_candidates (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    election_id uuid NOT NULL,
    race text NOT NULL,
    label text NOT NULL,
    sub text,
    members jsonb DEFAULT '[]'::jsonb NOT NULL,
    ord integer DEFAULT 0 NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT manual_candidates_label_check CHECK ((length(TRIM(BOTH FROM label)) > 0))
);

-- Name: notifications; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.notifications (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    title text NOT NULL,
    body text,
    link text,
    read boolean DEFAULT false NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);

-- Name: poll_options; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.poll_options (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    poll_id uuid NOT NULL,
    label text NOT NULL,
    "position" integer DEFAULT 0 NOT NULL,
    CONSTRAINT poll_options_label_check CHECK (((char_length(label) >= 1) AND (char_length(label) <= 120)))
);

-- Name: poll_voters; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.poll_voters (
    poll_id uuid NOT NULL,
    voter_id uuid NOT NULL,
    voted_at timestamp with time zone DEFAULT now() NOT NULL
);

-- Name: poll_votes; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.poll_votes (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    poll_id uuid NOT NULL,
    option_id uuid NOT NULL
);

-- Name: polls; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.polls (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    title text NOT NULL,
    description text,
    kind text DEFAULT 'single'::text NOT NULL,
    max_choices integer DEFAULT 1 NOT NULL,
    show_results text DEFAULT 'after_close'::text NOT NULL,
    status text DEFAULT 'draft'::text NOT NULL,
    closes_at timestamp with time zone,
    opened_at timestamp with time zone,
    closed_at timestamp with time zone,
    created_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT polls_check CHECK ((((kind = 'single'::text) AND (max_choices = 1)) OR ((kind = 'multiple'::text) AND (max_choices >= 2)))),
    CONSTRAINT polls_description_check CHECK (((description IS NULL) OR (char_length(description) <= 2000))),
    CONSTRAINT polls_kind_check CHECK ((kind = ANY (ARRAY['single'::text, 'multiple'::text]))),
    CONSTRAINT polls_max_choices_check CHECK (((max_choices >= 1) AND (max_choices <= 12))),
    CONSTRAINT polls_show_results_check CHECK ((show_results = ANY (ARRAY['live'::text, 'after_close'::text]))),
    CONSTRAINT polls_status_check CHECK ((status = ANY (ARRAY['draft'::text, 'open'::text, 'closed'::text]))),
    CONSTRAINT polls_title_check CHECK (((char_length(title) >= 3) AND (char_length(title) <= 200)))
);

-- Name: profiles; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.profiles (
    id uuid NOT NULL,
    email text NOT NULL,
    full_name text,
    grade_level integer,
    homeroom text,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    email_verified boolean DEFAULT false NOT NULL,
    account_status text DEFAULT 'active'::text NOT NULL,
    CONSTRAINT profiles_account_status_check CHECK ((account_status = ANY (ARRAY['active'::text, 'suspended'::text])))
);

-- Name: race_confirmations; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.race_confirmations (
    election_id uuid NOT NULL,
    race text NOT NULL,
    confirmed_by uuid NOT NULL,
    confirmed_at timestamp with time zone DEFAULT now() NOT NULL
);

-- Name: race_rounds; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.race_rounds (
    election_id uuid NOT NULL,
    race text NOT NULL,
    round integer DEFAULT 1 NOT NULL,
    started_by uuid,
    started_at timestamp with time zone DEFAULT now() NOT NULL,
    reason text
);

-- Name: user_roles; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.user_roles (
    user_id uuid NOT NULL,
    role text NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT user_roles_role_check CHECK ((role = ANY (ARRAY['student'::text, 'admin'::text])))
);

-- Name: academic_years academic_years_label_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.academic_years
    ADD CONSTRAINT academic_years_label_key UNIQUE (label);

-- Name: academic_years academic_years_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.academic_years
    ADD CONSTRAINT academic_years_pkey PRIMARY KEY (id);

-- Name: announcements announcements_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.announcements
    ADD CONSTRAINT announcements_pkey PRIMARY KEY (id);

-- Name: audit_logs audit_logs_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.audit_logs
    ADD CONSTRAINT audit_logs_pkey PRIMARY KEY (id);

-- Name: ballot_chain_tip ballot_chain_tip_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ballot_chain_tip
    ADD CONSTRAINT ballot_chain_tip_pkey PRIMARY KEY (election_id);

-- Name: ballot_checkins ballot_checkins_election_id_student_id_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ballot_checkins
    ADD CONSTRAINT ballot_checkins_election_id_student_id_key UNIQUE (election_id, student_id);

-- Name: ballot_checkins ballot_checkins_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ballot_checkins
    ADD CONSTRAINT ballot_checkins_pkey PRIMARY KEY (id);

-- Name: ballots ballots_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ballots
    ADD CONSTRAINT ballots_pkey PRIMARY KEY (id);

-- Name: election_config election_config_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.election_config
    ADD CONSTRAINT election_config_pkey PRIMARY KEY (id);

-- Name: election_integrity election_integrity_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.election_integrity
    ADD CONSTRAINT election_integrity_pkey PRIMARY KEY (election_id, school);

-- Name: elections elections_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.elections
    ADD CONSTRAINT elections_pkey PRIMARY KEY (id);

-- Name: finance_categories finance_categories_id_school_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.finance_categories
    ADD CONSTRAINT finance_categories_id_school_key UNIQUE (id, school);

-- Name: finance_categories finance_categories_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.finance_categories
    ADD CONSTRAINT finance_categories_pkey PRIMARY KEY (id);

-- Name: finance_categories finance_categories_school_name_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.finance_categories
    ADD CONSTRAINT finance_categories_school_name_key UNIQUE (school, name);

-- Name: finance_entries finance_entries_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.finance_entries
    ADD CONSTRAINT finance_entries_pkey PRIMARY KEY (id);

-- Name: finance_entries finance_entries_request_id_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.finance_entries
    ADD CONSTRAINT finance_entries_request_id_key UNIQUE (request_id);

-- Name: finance_items finance_items_id_school_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.finance_items
    ADD CONSTRAINT finance_items_id_school_key UNIQUE (id, school);

-- Name: finance_items finance_items_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.finance_items
    ADD CONSTRAINT finance_items_pkey PRIMARY KEY (id);

-- Name: gov_action_items gov_action_items_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.gov_action_items
    ADD CONSTRAINT gov_action_items_pkey PRIMARY KEY (id);

-- Name: gov_agenda_items gov_agenda_items_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.gov_agenda_items
    ADD CONSTRAINT gov_agenda_items_pkey PRIMARY KEY (id);

-- Name: gov_attendance gov_attendance_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.gov_attendance
    ADD CONSTRAINT gov_attendance_pkey PRIMARY KEY (meeting_id, user_id);

-- Name: gov_meetings gov_meetings_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.gov_meetings
    ADD CONSTRAINT gov_meetings_pkey PRIMARY KEY (id);

-- Name: gov_motion_ballots gov_motion_ballots_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.gov_motion_ballots
    ADD CONSTRAINT gov_motion_ballots_pkey PRIMARY KEY (motion_id, user_id);

-- Name: gov_motions gov_motions_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.gov_motions
    ADD CONSTRAINT gov_motions_pkey PRIMARY KEY (id);

-- Name: government_members government_members_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.government_members
    ADD CONSTRAINT government_members_pkey PRIMARY KEY (id);

-- Name: manual_candidates manual_candidates_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.manual_candidates
    ADD CONSTRAINT manual_candidates_pkey PRIMARY KEY (id);

-- Name: notifications notifications_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.notifications
    ADD CONSTRAINT notifications_pkey PRIMARY KEY (id);

-- Name: poll_options poll_options_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.poll_options
    ADD CONSTRAINT poll_options_pkey PRIMARY KEY (id);

-- Name: poll_voters poll_voters_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.poll_voters
    ADD CONSTRAINT poll_voters_pkey PRIMARY KEY (poll_id, voter_id);

-- Name: poll_votes poll_votes_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.poll_votes
    ADD CONSTRAINT poll_votes_pkey PRIMARY KEY (id);

-- Name: polls polls_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.polls
    ADD CONSTRAINT polls_pkey PRIMARY KEY (id);

-- Name: profiles profiles_email_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.profiles
    ADD CONSTRAINT profiles_email_key UNIQUE (email);

-- Name: profiles profiles_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.profiles
    ADD CONSTRAINT profiles_pkey PRIMARY KEY (id);

-- Name: race_confirmations race_confirmations_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.race_confirmations
    ADD CONSTRAINT race_confirmations_pkey PRIMARY KEY (election_id, race);

-- Name: race_rounds race_rounds_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.race_rounds
    ADD CONSTRAINT race_rounds_pkey PRIMARY KEY (election_id, race);

-- Name: treasury_entries treasury_entries_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.treasury_entries
    ADD CONSTRAINT treasury_entries_pkey PRIMARY KEY (id);

-- Name: treasury_events treasury_events_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.treasury_events
    ADD CONSTRAINT treasury_events_pkey PRIMARY KEY (id);

-- Name: user_roles user_roles_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.user_roles
    ADD CONSTRAINT user_roles_pkey PRIMARY KEY (user_id, role);

-- Name: ballots_client_ref_uniq; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX ballots_client_ref_uniq ON public.ballots USING btree (client_ref) WHERE (client_ref IS NOT NULL);

-- Name: finance_entries_school_date; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX finance_entries_school_date ON public.finance_entries USING btree (school, created_at DESC);

-- Name: gov_meetings_display_code_unique; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX gov_meetings_display_code_unique ON public.gov_meetings USING btree (display_code);

-- Name: government_one_officer; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX government_one_officer ON public.government_members USING btree (office) WHERE ((status = 'active'::text) AND (office <> ALL (ARRAY['hs_senator'::text, 'ms_senator'::text])));

-- Name: government_one_seat_each; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX government_one_seat_each ON public.government_members USING btree (user_id) WHERE (status = 'active'::text);

-- Name: idx_audit_created; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_audit_created ON public.audit_logs USING btree (created_at DESC);

-- Name: idx_ballots_race; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_ballots_race ON public.ballots USING btree (election_id, race, created_at);

-- Name: idx_ballots_seq; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_ballots_seq ON public.ballots USING btree (election_id, seq);

-- Name: idx_gov_actions_open; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_gov_actions_open ON public.gov_action_items USING btree (done, due_on);

-- Name: idx_gov_agenda_meeting; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_gov_agenda_meeting ON public.gov_agenda_items USING btree (meeting_id, "position");

-- Name: idx_gov_meetings_starts; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_gov_meetings_starts ON public.gov_meetings USING btree (starts_at DESC);

-- Name: idx_gov_motions_meeting; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_gov_motions_meeting ON public.gov_motions USING btree (meeting_id, created_at);

-- Name: idx_notifications_user; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_notifications_user ON public.notifications USING btree (user_id, read);

-- Name: idx_poll_options_poll; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_poll_options_poll ON public.poll_options USING btree (poll_id, "position");

-- Name: idx_poll_votes_option; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_poll_votes_option ON public.poll_votes USING btree (option_id);

-- Name: manual_candidates_race_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX manual_candidates_race_idx ON public.manual_candidates USING btree (election_id, race, ord);

-- Name: treasury_entries_event_created; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX treasury_entries_event_created ON public.treasury_entries USING btree (event_id, created_at DESC);

-- Name: ballots ballots_chain; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER ballots_chain BEFORE INSERT ON public.ballots FOR EACH ROW EXECUTE FUNCTION public.ballots_chain();

-- Name: ballots ballots_guard; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER ballots_guard BEFORE DELETE OR UPDATE ON public.ballots FOR EACH ROW EXECUTE FUNCTION public.ballots_guard();

-- Name: ballots ballots_no_truncate; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER ballots_no_truncate BEFORE TRUNCATE ON public.ballots FOR EACH STATEMENT EXECUTE FUNCTION public.ballots_guard();

-- Name: gov_meetings gov_meetings_audit; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER gov_meetings_audit AFTER INSERT OR DELETE OR UPDATE OF status, minutes_status ON public.gov_meetings FOR EACH ROW EXECUTE FUNCTION public.gov_audit();

-- Name: gov_meetings gov_meetings_code; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER gov_meetings_code BEFORE INSERT ON public.gov_meetings FOR EACH ROW EXECUTE FUNCTION public.assign_gov_meeting_code();

-- Name: gov_meetings gov_meetings_upd; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER gov_meetings_upd BEFORE UPDATE ON public.gov_meetings FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

-- Name: government_members gov_members_audit; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER gov_members_audit AFTER INSERT OR DELETE OR UPDATE OF status, office ON public.government_members FOR EACH ROW EXECUTE FUNCTION public.gov_audit();

-- Name: gov_motions gov_motion_ballot_visibility_guard; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER gov_motion_ballot_visibility_guard BEFORE UPDATE OF ballot_visibility ON public.gov_motions FOR EACH ROW EXECUTE FUNCTION public.guard_motion_ballot_visibility();

-- Name: polls polls_audit; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER polls_audit AFTER INSERT OR DELETE OR UPDATE OF status ON public.polls FOR EACH ROW EXECUTE FUNCTION public.gov_audit();

-- Name: polls polls_upd; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER polls_upd BEFORE UPDATE ON public.polls FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

-- Name: profiles profiles_upd; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER profiles_upd BEFORE UPDATE ON public.profiles FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

-- Name: announcements announcements_author_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.announcements
    ADD CONSTRAINT announcements_author_id_fkey FOREIGN KEY (author_id) REFERENCES public.profiles(id);

-- Name: audit_logs audit_logs_actor_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.audit_logs
    ADD CONSTRAINT audit_logs_actor_id_fkey FOREIGN KEY (actor_id) REFERENCES public.profiles(id);

-- Name: ballot_chain_tip ballot_chain_tip_election_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ballot_chain_tip
    ADD CONSTRAINT ballot_chain_tip_election_id_fkey FOREIGN KEY (election_id) REFERENCES public.elections(id) ON DELETE CASCADE;

-- Name: ballot_checkins ballot_checkins_election_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ballot_checkins
    ADD CONSTRAINT ballot_checkins_election_id_fkey FOREIGN KEY (election_id) REFERENCES public.elections(id) ON DELETE CASCADE;

-- Name: ballot_checkins ballot_checkins_issued_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ballot_checkins
    ADD CONSTRAINT ballot_checkins_issued_by_fkey FOREIGN KEY (issued_by) REFERENCES public.profiles(id);

-- Name: ballot_checkins ballot_checkins_student_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ballot_checkins
    ADD CONSTRAINT ballot_checkins_student_id_fkey FOREIGN KEY (student_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

-- Name: ballots ballots_election_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ballots
    ADD CONSTRAINT ballots_election_id_fkey FOREIGN KEY (election_id) REFERENCES public.elections(id) ON DELETE CASCADE;

-- Name: ballots ballots_entered_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ballots
    ADD CONSTRAINT ballots_entered_by_fkey FOREIGN KEY (entered_by) REFERENCES public.profiles(id);

-- Name: ballots ballots_voided_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ballots
    ADD CONSTRAINT ballots_voided_by_fkey FOREIGN KEY (voided_by) REFERENCES public.profiles(id);

-- Name: election_config election_config_updated_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.election_config
    ADD CONSTRAINT election_config_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id);

-- Name: election_integrity election_integrity_election_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.election_integrity
    ADD CONSTRAINT election_integrity_election_id_fkey FOREIGN KEY (election_id) REFERENCES public.elections(id) ON DELETE CASCADE;

-- Name: election_integrity election_integrity_updated_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.election_integrity
    ADD CONSTRAINT election_integrity_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id);

-- Name: elections elections_academic_year_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.elections
    ADD CONSTRAINT elections_academic_year_id_fkey FOREIGN KEY (academic_year_id) REFERENCES public.academic_years(id);

-- Name: elections elections_disabled_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.elections
    ADD CONSTRAINT elections_disabled_by_fkey FOREIGN KEY (disabled_by) REFERENCES public.profiles(id);

-- Name: finance_entries finance_entries_category_id_school_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.finance_entries
    ADD CONSTRAINT finance_entries_category_id_school_fkey FOREIGN KEY (category_id, school) REFERENCES public.finance_categories(id, school);

-- Name: finance_entries finance_entries_item_id_school_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.finance_entries
    ADD CONSTRAINT finance_entries_item_id_school_fkey FOREIGN KEY (item_id, school) REFERENCES public.finance_items(id, school);

-- Name: finance_entries finance_entries_recorded_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.finance_entries
    ADD CONSTRAINT finance_entries_recorded_by_fkey FOREIGN KEY (recorded_by) REFERENCES public.profiles(id);

-- Name: finance_items finance_items_category_id_school_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.finance_items
    ADD CONSTRAINT finance_items_category_id_school_fkey FOREIGN KEY (category_id, school) REFERENCES public.finance_categories(id, school);

-- Name: gov_action_items gov_action_items_assignee_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.gov_action_items
    ADD CONSTRAINT gov_action_items_assignee_id_fkey FOREIGN KEY (assignee_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

-- Name: gov_action_items gov_action_items_created_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.gov_action_items
    ADD CONSTRAINT gov_action_items_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id);

-- Name: gov_action_items gov_action_items_meeting_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.gov_action_items
    ADD CONSTRAINT gov_action_items_meeting_id_fkey FOREIGN KEY (meeting_id) REFERENCES public.gov_meetings(id) ON DELETE SET NULL;

-- Name: gov_agenda_items gov_agenda_items_meeting_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.gov_agenda_items
    ADD CONSTRAINT gov_agenda_items_meeting_id_fkey FOREIGN KEY (meeting_id) REFERENCES public.gov_meetings(id) ON DELETE CASCADE;

-- Name: gov_agenda_items gov_agenda_items_presenter_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.gov_agenda_items
    ADD CONSTRAINT gov_agenda_items_presenter_id_fkey FOREIGN KEY (presenter_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

-- Name: gov_attendance gov_attendance_meeting_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.gov_attendance
    ADD CONSTRAINT gov_attendance_meeting_id_fkey FOREIGN KEY (meeting_id) REFERENCES public.gov_meetings(id) ON DELETE CASCADE;

-- Name: gov_attendance gov_attendance_recorded_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.gov_attendance
    ADD CONSTRAINT gov_attendance_recorded_by_fkey FOREIGN KEY (recorded_by) REFERENCES public.profiles(id);

-- Name: gov_attendance gov_attendance_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.gov_attendance
    ADD CONSTRAINT gov_attendance_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

-- Name: gov_meetings gov_meetings_created_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.gov_meetings
    ADD CONSTRAINT gov_meetings_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id);

-- Name: gov_meetings gov_meetings_minutes_approved_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.gov_meetings
    ADD CONSTRAINT gov_meetings_minutes_approved_by_fkey FOREIGN KEY (minutes_approved_by) REFERENCES public.profiles(id);

-- Name: gov_motion_ballots gov_motion_ballots_motion_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.gov_motion_ballots
    ADD CONSTRAINT gov_motion_ballots_motion_id_fkey FOREIGN KEY (motion_id) REFERENCES public.gov_motions(id) ON DELETE CASCADE;

-- Name: gov_motion_ballots gov_motion_ballots_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.gov_motion_ballots
    ADD CONSTRAINT gov_motion_ballots_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

-- Name: gov_motions gov_motions_agenda_item_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.gov_motions
    ADD CONSTRAINT gov_motions_agenda_item_id_fkey FOREIGN KEY (agenda_item_id) REFERENCES public.gov_agenda_items(id) ON DELETE SET NULL;

-- Name: gov_motions gov_motions_created_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.gov_motions
    ADD CONSTRAINT gov_motions_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id);

-- Name: gov_motions gov_motions_meeting_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.gov_motions
    ADD CONSTRAINT gov_motions_meeting_id_fkey FOREIGN KEY (meeting_id) REFERENCES public.gov_meetings(id) ON DELETE CASCADE;

-- Name: gov_motions gov_motions_moved_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.gov_motions
    ADD CONSTRAINT gov_motions_moved_by_fkey FOREIGN KEY (moved_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

-- Name: gov_motions gov_motions_seconded_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.gov_motions
    ADD CONSTRAINT gov_motions_seconded_by_fkey FOREIGN KEY (seconded_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

-- Name: government_members government_members_created_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.government_members
    ADD CONSTRAINT government_members_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id);

-- Name: government_members government_members_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.government_members
    ADD CONSTRAINT government_members_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

-- Name: manual_candidates manual_candidates_election_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.manual_candidates
    ADD CONSTRAINT manual_candidates_election_id_fkey FOREIGN KEY (election_id) REFERENCES public.elections(id) ON DELETE CASCADE;

-- Name: notifications notifications_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.notifications
    ADD CONSTRAINT notifications_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

-- Name: poll_options poll_options_poll_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.poll_options
    ADD CONSTRAINT poll_options_poll_id_fkey FOREIGN KEY (poll_id) REFERENCES public.polls(id) ON DELETE CASCADE;

-- Name: poll_voters poll_voters_poll_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.poll_voters
    ADD CONSTRAINT poll_voters_poll_id_fkey FOREIGN KEY (poll_id) REFERENCES public.polls(id) ON DELETE CASCADE;

-- Name: poll_voters poll_voters_voter_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.poll_voters
    ADD CONSTRAINT poll_voters_voter_id_fkey FOREIGN KEY (voter_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

-- Name: poll_votes poll_votes_option_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.poll_votes
    ADD CONSTRAINT poll_votes_option_id_fkey FOREIGN KEY (option_id) REFERENCES public.poll_options(id) ON DELETE CASCADE;

-- Name: poll_votes poll_votes_poll_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.poll_votes
    ADD CONSTRAINT poll_votes_poll_id_fkey FOREIGN KEY (poll_id) REFERENCES public.polls(id) ON DELETE CASCADE;

-- Name: polls polls_created_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.polls
    ADD CONSTRAINT polls_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id);

-- Name: race_confirmations race_confirmations_confirmed_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.race_confirmations
    ADD CONSTRAINT race_confirmations_confirmed_by_fkey FOREIGN KEY (confirmed_by) REFERENCES public.profiles(id);

-- Name: race_confirmations race_confirmations_election_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.race_confirmations
    ADD CONSTRAINT race_confirmations_election_id_fkey FOREIGN KEY (election_id) REFERENCES public.elections(id) ON DELETE CASCADE;

-- Name: race_rounds race_rounds_election_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.race_rounds
    ADD CONSTRAINT race_rounds_election_id_fkey FOREIGN KEY (election_id) REFERENCES public.elections(id) ON DELETE CASCADE;

-- Name: race_rounds race_rounds_started_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.race_rounds
    ADD CONSTRAINT race_rounds_started_by_fkey FOREIGN KEY (started_by) REFERENCES public.profiles(id);

-- Name: treasury_entries treasury_entries_event_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.treasury_entries
    ADD CONSTRAINT treasury_entries_event_id_fkey FOREIGN KEY (event_id) REFERENCES public.treasury_events(id) ON DELETE SET NULL;

-- Name: treasury_entries treasury_entries_recorded_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.treasury_entries
    ADD CONSTRAINT treasury_entries_recorded_by_fkey FOREIGN KEY (recorded_by) REFERENCES public.profiles(id);

-- Name: treasury_events treasury_events_created_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.treasury_events
    ADD CONSTRAINT treasury_events_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id);

-- Name: user_roles user_roles_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.user_roles
    ADD CONSTRAINT user_roles_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

-- Name: academic_years; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.academic_years ENABLE ROW LEVEL SECURITY;

-- Name: academic_years academic_years admin; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "academic_years admin" ON public.academic_years USING (public.is_admin(auth.uid())) WITH CHECK (public.is_admin(auth.uid()));

-- Name: academic_years academic_years read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "academic_years read" ON public.academic_years FOR SELECT USING (true);

-- Name: announcements; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.announcements ENABLE ROW LEVEL SECURITY;

-- Name: announcements announcements manage; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "announcements manage" ON public.announcements USING (public.is_staff(auth.uid())) WITH CHECK (public.is_staff(auth.uid()));

-- Name: announcements announcements read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "announcements read" ON public.announcements FOR SELECT USING (((published = true) OR public.is_staff(auth.uid())));

-- Name: audit_logs audit insert; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "audit insert" ON public.audit_logs FOR INSERT WITH CHECK ((auth.uid() IS NOT NULL));

-- Name: audit_logs audit read admin; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "audit read admin" ON public.audit_logs FOR SELECT USING (public.is_admin(auth.uid()));

-- Name: audit_logs; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.audit_logs ENABLE ROW LEVEL SECURITY;

-- Name: ballot_chain_tip; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.ballot_chain_tip ENABLE ROW LEVEL SECURITY;

-- Name: ballot_checkins; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.ballot_checkins ENABLE ROW LEVEL SECURITY;

-- Name: ballots; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.ballots ENABLE ROW LEVEL SECURITY;

-- Name: ballots ballots staff read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "ballots staff read" ON public.ballots FOR SELECT USING (public.is_staff(auth.uid()));

-- Name: ballot_checkins checkins issue; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "checkins issue" ON public.ballot_checkins FOR INSERT WITH CHECK ((public.can_run_polls(auth.uid()) AND (issued_by = auth.uid()) AND (EXISTS ( SELECT 1
   FROM public.elections e
  WHERE ((e.id = ballot_checkins.election_id) AND e.is_enabled)))));

-- Name: ballot_checkins checkins read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "checkins read" ON public.ballot_checkins FOR SELECT USING (public.can_run_polls(auth.uid()));

-- Name: ballot_checkins checkins undo; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "checkins undo" ON public.ballot_checkins FOR DELETE USING (public.is_staff(auth.uid()));

-- Name: election_config; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.election_config ENABLE ROW LEVEL SECURITY;

-- Name: election_config election_config public read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "election_config public read" ON public.election_config FOR SELECT USING (true);

-- Name: election_integrity; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.election_integrity ENABLE ROW LEVEL SECURITY;

-- Name: election_integrity election_integrity staff read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "election_integrity staff read" ON public.election_integrity FOR SELECT USING (public.is_staff(auth.uid()));

-- Name: elections; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.elections ENABLE ROW LEVEL SECURITY;

-- Name: elections elections admin; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "elections admin" ON public.elections USING (public.is_admin(auth.uid())) WITH CHECK (public.is_admin(auth.uid()));

-- Name: elections elections read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "elections read" ON public.elections FOR SELECT USING (true);

-- Name: finance_categories finance categories insert; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "finance categories insert" ON public.finance_categories FOR INSERT TO authenticated WITH CHECK (public.can_manage_finance_for_school(auth.uid(), school));

-- Name: finance_categories finance categories read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "finance categories read" ON public.finance_categories FOR SELECT TO authenticated USING (public.can_view_finance(auth.uid(), school));

-- Name: finance_entries finance entries read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "finance entries read" ON public.finance_entries FOR SELECT TO authenticated USING (public.can_view_finance(auth.uid(), school));

-- Name: finance_items finance items insert; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "finance items insert" ON public.finance_items FOR INSERT TO authenticated WITH CHECK (public.can_manage_finance_for_school(auth.uid(), school));

-- Name: finance_items finance items read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "finance items read" ON public.finance_items FOR SELECT TO authenticated USING (public.can_view_finance(auth.uid(), school));

-- Name: finance_categories; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.finance_categories ENABLE ROW LEVEL SECURITY;

-- Name: finance_entries; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.finance_entries ENABLE ROW LEVEL SECURITY;

-- Name: finance_items; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.finance_items ENABLE ROW LEVEL SECURITY;

-- Name: gov_action_items; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.gov_action_items ENABLE ROW LEVEL SECURITY;

-- Name: gov_action_items gov_action_items read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "gov_action_items read" ON public.gov_action_items FOR SELECT USING (public.can_see_government(auth.uid()));

-- Name: gov_action_items gov_action_items run; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "gov_action_items run" ON public.gov_action_items USING (public.can_run_government(auth.uid())) WITH CHECK (public.can_run_government(auth.uid()));

-- Name: gov_agenda_items; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.gov_agenda_items ENABLE ROW LEVEL SECURITY;

-- Name: gov_agenda_items gov_agenda_items read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "gov_agenda_items read" ON public.gov_agenda_items FOR SELECT USING (public.can_see_government(auth.uid()));

-- Name: gov_agenda_items gov_agenda_items run; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "gov_agenda_items run" ON public.gov_agenda_items USING (public.can_run_government(auth.uid())) WITH CHECK (public.can_run_government(auth.uid()));

-- Name: gov_attendance; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.gov_attendance ENABLE ROW LEVEL SECURITY;

-- Name: gov_attendance gov_attendance read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "gov_attendance read" ON public.gov_attendance FOR SELECT USING (public.can_see_government(auth.uid()));

-- Name: gov_attendance gov_attendance run; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "gov_attendance run" ON public.gov_attendance USING (public.can_run_government(auth.uid())) WITH CHECK (public.can_run_government(auth.uid()));

-- Name: gov_meetings; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.gov_meetings ENABLE ROW LEVEL SECURITY;

-- Name: gov_meetings gov_meetings read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "gov_meetings read" ON public.gov_meetings FOR SELECT USING (public.can_see_government(auth.uid()));

-- Name: gov_meetings gov_meetings run; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "gov_meetings run" ON public.gov_meetings USING (public.can_run_government(auth.uid())) WITH CHECK (public.can_run_government(auth.uid()));

-- Name: government_members gov_members admin; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "gov_members admin" ON public.government_members USING (public.is_admin(auth.uid())) WITH CHECK (public.is_admin(auth.uid()));

-- Name: government_members gov_members read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "gov_members read" ON public.government_members FOR SELECT USING (((user_id = auth.uid()) OR public.can_see_government(auth.uid())));

-- Name: gov_motion_ballots; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.gov_motion_ballots ENABLE ROW LEVEL SECURITY;

-- Name: gov_motions; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.gov_motions ENABLE ROW LEVEL SECURITY;

-- Name: gov_motions gov_motions read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "gov_motions read" ON public.gov_motions FOR SELECT USING (public.can_see_government(auth.uid()));

-- Name: gov_motions gov_motions run; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "gov_motions run" ON public.gov_motions USING (public.can_run_government(auth.uid())) WITH CHECK (public.can_run_government(auth.uid()));

-- Name: government_members; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.government_members ENABLE ROW LEVEL SECURITY;

-- Name: manual_candidates; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.manual_candidates ENABLE ROW LEVEL SECURITY;

-- Name: manual_candidates manual_candidates public read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "manual_candidates public read" ON public.manual_candidates FOR SELECT USING (true);

-- Name: gov_motion_ballots motion ballots own vote; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "motion ballots own vote" ON public.gov_motion_ballots FOR INSERT WITH CHECK ((user_id = auth.uid()));

-- Name: gov_motion_ballots motion ballots visible read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "motion ballots visible read" ON public.gov_motion_ballots FOR SELECT USING ((public.can_see_government(auth.uid()) AND (EXISTS ( SELECT 1
   FROM public.gov_motions motion
  WHERE ((motion.id = gov_motion_ballots.motion_id) AND (motion.ballot_visibility = 'open'::text))))));

-- Name: notifications; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.notifications ENABLE ROW LEVEL SECURITY;

-- Name: notifications notifications own; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "notifications own" ON public.notifications USING ((user_id = auth.uid())) WITH CHECK ((user_id = auth.uid()));

-- Name: notifications notifications staff insert; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "notifications staff insert" ON public.notifications FOR INSERT WITH CHECK (public.is_staff(auth.uid()));

-- Name: poll_options; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.poll_options ENABLE ROW LEVEL SECURITY;

-- Name: poll_options poll_options read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "poll_options read" ON public.poll_options FOR SELECT TO authenticated USING ((EXISTS ( SELECT 1
   FROM public.polls p
  WHERE (p.id = poll_options.poll_id))));

-- Name: poll_voters; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.poll_voters ENABLE ROW LEVEL SECURITY;

-- Name: poll_voters poll_voters own; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "poll_voters own" ON public.poll_voters FOR SELECT TO authenticated USING ((voter_id = auth.uid()));

-- Name: poll_votes; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.poll_votes ENABLE ROW LEVEL SECURITY;

-- Name: polls; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.polls ENABLE ROW LEVEL SECURITY;

-- Name: polls polls read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "polls read" ON public.polls FOR SELECT TO authenticated USING (((status <> 'draft'::text) OR public.can_run_government(auth.uid())));

-- Name: profiles; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.profiles ENABLE ROW LEVEL SECURITY;

-- Name: profiles profiles select self or admin; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "profiles select self or admin" ON public.profiles FOR SELECT TO authenticated USING (((auth.uid() = id) OR public.is_admin(auth.uid())));

-- Name: profiles profiles update self; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "profiles update self" ON public.profiles FOR UPDATE TO authenticated USING ((auth.uid() = id)) WITH CHECK ((auth.uid() = id));

-- Name: race_confirmations; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.race_confirmations ENABLE ROW LEVEL SECURITY;

-- Name: race_confirmations race_confirmations staff read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "race_confirmations staff read" ON public.race_confirmations FOR SELECT USING (public.is_staff(auth.uid()));

-- Name: race_rounds; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.race_rounds ENABLE ROW LEVEL SECURITY;

-- Name: race_rounds race_rounds staff read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "race_rounds staff read" ON public.race_rounds FOR SELECT USING (public.is_staff(auth.uid()));

-- Name: treasury_entries treasury entries manage by school; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "treasury entries manage by school" ON public.treasury_entries USING ((EXISTS ( SELECT 1
   FROM public.treasury_events e
  WHERE ((e.id = treasury_entries.event_id) AND public.can_manage_finance_for_school(auth.uid(), e.school))))) WITH CHECK ((EXISTS ( SELECT 1
   FROM public.treasury_events e
  WHERE ((e.id = treasury_entries.event_id) AND public.can_manage_finance_for_school(auth.uid(), e.school)))));

-- Name: treasury_entries treasury entries read by school; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "treasury entries read by school" ON public.treasury_entries FOR SELECT USING ((EXISTS ( SELECT 1
   FROM public.treasury_events e
  WHERE ((e.id = treasury_entries.event_id) AND public.can_view_finance(auth.uid(), e.school)))));

-- Name: treasury_events treasury events manage by school; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "treasury events manage by school" ON public.treasury_events USING (public.can_manage_finance_for_school(auth.uid(), school)) WITH CHECK (public.can_manage_finance_for_school(auth.uid(), school));

-- Name: treasury_events treasury events read by school; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "treasury events read by school" ON public.treasury_events FOR SELECT USING (public.can_view_finance(auth.uid(), school));

-- Name: treasury_entries; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.treasury_entries ENABLE ROW LEVEL SECURITY;

-- Name: treasury_events; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.treasury_events ENABLE ROW LEVEL SECURITY;

-- Name: user_roles; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.user_roles ENABLE ROW LEVEL SECURITY;

-- Name: user_roles user_roles admin manage; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "user_roles admin manage" ON public.user_roles USING (public.is_admin(auth.uid())) WITH CHECK (public.is_admin(auth.uid()));

-- Name: user_roles user_roles self read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "user_roles self read" ON public.user_roles FOR SELECT USING (((auth.uid() = user_id) OR public.is_admin(auth.uid())));


-- ============================================================================
-- Permissions that differ from Supabase's defaults
-- ============================================================================

-- New tables and functions in public are open to anon, authenticated and service_role by default.
-- These lines close off what the app does not expose.

revoke all on function public.ballot_history(p_race text, p_limit integer, p_offset integer) from public, anon, authenticated;
grant execute on function public.ballot_history(p_race text, p_limit integer, p_offset integer) to authenticated;
grant execute on function public.ballot_history(p_race text, p_limit integer, p_offset integer) to service_role;
revoke all on function public.can_run_government(uid uuid) from public, anon, authenticated;
grant execute on function public.can_run_government(uid uuid) to authenticated;
grant execute on function public.can_run_government(uid uuid) to service_role;
revoke all on function public.can_run_polls(uid uuid) from public, anon, authenticated;
grant execute on function public.can_run_polls(uid uuid) to authenticated;
grant execute on function public.can_run_polls(uid uuid) to service_role;
revoke all on function public.can_see_government(uid uuid) from public, anon, authenticated;
grant execute on function public.can_see_government(uid uuid) to authenticated;
grant execute on function public.can_see_government(uid uuid) to service_role;
revoke all on function public.cancel_counting() from public, anon, authenticated;
grant execute on function public.cancel_counting() to authenticated;
grant execute on function public.cancel_counting() to service_role;
revoke all on function public.candidate_lists() from public, anon, authenticated;
grant execute on function public.candidate_lists() to authenticated;
grant execute on function public.candidate_lists() to service_role;
revoke all on function public.cast_poll_vote(p_poll uuid, p_options uuid[]) from public, anon, authenticated;
grant execute on function public.cast_poll_vote(p_poll uuid, p_options uuid[]) to authenticated;
grant execute on function public.cast_poll_vote(p_poll uuid, p_options uuid[]) to service_role;
revoke all on function public.config_races() from public, anon, authenticated;
grant execute on function public.config_races() to authenticated;
grant execute on function public.config_races() to service_role;
revoke all on function public.config_schools() from public, anon, authenticated;
grant execute on function public.config_schools() to authenticated;
grant execute on function public.config_schools() to service_role;
revoke all on function public.confirm_race(p_race text) from public, anon, authenticated;
grant execute on function public.confirm_race(p_race text) to authenticated;
grant execute on function public.confirm_race(p_race text) to service_role;
revoke all on function public.delete_poll(p_poll uuid) from public, anon, authenticated;
grant execute on function public.delete_poll(p_poll uuid) to authenticated;
grant execute on function public.delete_poll(p_poll uuid) to service_role;
revoke all on function public.effective_issued(p_election uuid, p_school text) from public, anon, authenticated;
grant execute on function public.effective_issued(p_election uuid, p_school text) to authenticated;
grant execute on function public.effective_issued(p_election uuid, p_school text) to service_role;
revoke all on function public.effective_registered(p_election uuid, p_school text) from public, anon, authenticated;
grant execute on function public.effective_registered(p_election uuid, p_school text) to authenticated;
grant execute on function public.effective_registered(p_election uuid, p_school text) to service_role;
revoke all on function public.eligible_voter_count() from public, anon, authenticated;
grant execute on function public.eligible_voter_count() to authenticated;
grant execute on function public.eligible_voter_count() to service_role;
revoke all on function public.finance_adjust_item(p_item uuid, p_add integer, p_active boolean) from public, anon, authenticated;
grant execute on function public.finance_adjust_item(p_item uuid, p_add integer, p_active boolean) to authenticated;
grant execute on function public.finance_adjust_item(p_item uuid, p_add integer, p_active boolean) to service_role;
revoke all on function public.finance_record(p_school text, p_kind text, p_amount integer, p_category uuid, p_method text, p_note text, p_request uuid) from public, anon, authenticated;
grant execute on function public.finance_record(p_school text, p_kind text, p_amount integer, p_category uuid, p_method text, p_note text, p_request uuid) to authenticated;
grant execute on function public.finance_record(p_school text, p_kind text, p_amount integer, p_category uuid, p_method text, p_note text, p_request uuid) to service_role;
revoke all on function public.finance_sell(p_item uuid, p_quantity integer, p_method text, p_request uuid) from public, anon, authenticated;
grant execute on function public.finance_sell(p_item uuid, p_quantity integer, p_method text, p_request uuid) to authenticated;
grant execute on function public.finance_sell(p_item uuid, p_quantity integer, p_method text, p_request uuid) to service_role;
revoke all on function public.finance_totals() from public, anon, authenticated;
grant execute on function public.finance_totals() to authenticated;
grant execute on function public.finance_totals() to service_role;
revoke all on function public.gov_audit() from public, anon, authenticated;
grant execute on function public.gov_audit() to service_role;
revoke all on function public.gov_cast_motion_vote(p_motion uuid, p_choice text) from public, anon, authenticated;
grant execute on function public.gov_cast_motion_vote(p_motion uuid, p_choice text) to authenticated;
grant execute on function public.gov_cast_motion_vote(p_motion uuid, p_choice text) to service_role;
revoke all on function public.gov_close_motion_vote(p_motion uuid) from public, anon, authenticated;
grant execute on function public.gov_close_motion_vote(p_motion uuid) to authenticated;
grant execute on function public.gov_close_motion_vote(p_motion uuid) to service_role;
revoke all on function public.gov_notify(p_title text, p_body text, p_link text) from public, anon, authenticated;
grant execute on function public.gov_notify(p_title text, p_body text, p_link text) to authenticated;
grant execute on function public.gov_notify(p_title text, p_body text, p_link text) to service_role;
revoke all on function public.gov_open_motion_vote(p_motion uuid) from public, anon, authenticated;
grant execute on function public.gov_open_motion_vote(p_motion uuid) to authenticated;
grant execute on function public.gov_open_motion_vote(p_motion uuid) to service_role;
revoke all on function public.gov_people() from public, anon, authenticated;
grant execute on function public.gov_people() to authenticated;
grant execute on function public.gov_people() to service_role;
revoke all on function public.gov_reopen_motion_vote(p_motion uuid) from public, anon, authenticated;
grant execute on function public.gov_reopen_motion_vote(p_motion uuid) to authenticated;
grant execute on function public.gov_reopen_motion_vote(p_motion uuid) to service_role;
revoke all on function public.gov_set_motion_status(p_motion uuid, p_status text) from public, anon, authenticated;
grant execute on function public.gov_set_motion_status(p_motion uuid, p_status text) to authenticated;
grant execute on function public.gov_set_motion_status(p_motion uuid, p_status text) to service_role;
revoke all on function public.integrity_settings() from public, anon, authenticated;
grant execute on function public.integrity_settings() to authenticated;
grant execute on function public.integrity_settings() to service_role;
revoke all on function public.is_gov_member(uid uuid) from public, anon, authenticated;
grant execute on function public.is_gov_member(uid uuid) to authenticated;
grant execute on function public.is_gov_member(uid uuid) to service_role;
revoke all on function public.live_results() from public, anon, authenticated;
grant execute on function public.live_results() to authenticated;
grant execute on function public.live_results() to service_role;
revoke all on function public.notify_admins(p_title text, p_body text, p_link text) from public, anon, authenticated;
grant execute on function public.notify_admins(p_title text, p_body text, p_link text) to service_role;
revoke all on function public.poll_summaries(p_polls uuid[]) from public, anon, authenticated;
grant execute on function public.poll_summaries(p_polls uuid[]) to authenticated;
grant execute on function public.poll_summaries(p_polls uuid[]) to service_role;
revoke all on function public.poll_summary(p_poll uuid) from public, anon, authenticated;
grant execute on function public.poll_summary(p_poll uuid) to authenticated;
grant execute on function public.poll_summary(p_poll uuid) to service_role;
revoke all on function public.race_candidates(p_election uuid, p_race text) from public, anon, authenticated;
grant execute on function public.race_candidates(p_election uuid, p_race text) to service_role;
revoke all on function public.reconciliation() from public, anon, authenticated;
grant execute on function public.reconciliation() to authenticated;
grant execute on function public.reconciliation() to service_role;
revoke all on function public.reconciliation_base() from public, anon, authenticated;
grant execute on function public.reconciliation_base() to authenticated;
grant execute on function public.reconciliation_base() to service_role;
revoke all on function public.record_ballot(p_race text, p_kind text, p_choices uuid[], p_device text, p_ref uuid) from public, anon, authenticated;
grant execute on function public.record_ballot(p_race text, p_kind text, p_choices uuid[], p_device text, p_ref uuid) to authenticated;
grant execute on function public.record_ballot(p_race text, p_kind text, p_choices uuid[], p_device text, p_ref uuid) to service_role;
revoke all on function public.reopen_race(p_race text) from public, anon, authenticated;
grant execute on function public.reopen_race(p_race text) to authenticated;
grant execute on function public.reopen_race(p_race text) to service_role;
revoke all on function public.save_candidates(p_race text, p_entries jsonb) from public, anon, authenticated;
grant execute on function public.save_candidates(p_race text, p_entries jsonb) to authenticated;
grant execute on function public.save_candidates(p_race text, p_entries jsonb) to service_role;
revoke all on function public.save_config(p jsonb) from public, anon, authenticated;
grant execute on function public.save_config(p jsonb) to authenticated;
grant execute on function public.save_config(p jsonb) to service_role;
revoke all on function public.save_poll(p_id uuid, p_title text, p_description text, p_kind text, p_max integer, p_closes_at timestamp with time zone, p_show_results text, p_options text[]) from public, anon, authenticated;
grant execute on function public.save_poll(p_id uuid, p_title text, p_description text, p_kind text, p_max integer, p_closes_at timestamp with time zone, p_show_results text, p_options text[]) to authenticated;
grant execute on function public.save_poll(p_id uuid, p_title text, p_description text, p_kind text, p_max integer, p_closes_at timestamp with time zone, p_show_results text, p_options text[]) to service_role;
revoke all on function public.school_label(p_key text) from public, anon, authenticated;
grant execute on function public.school_label(p_key text) to authenticated;
grant execute on function public.school_label(p_key text) to service_role;
revoke all on function public.search_students(q text, lim integer) from public, anon, authenticated;
grant execute on function public.search_students(q text, lim integer) to authenticated;
grant execute on function public.search_students(q text, lim integer) to service_role;
revoke all on function public.senate_vote_checks() from public, anon, authenticated;
grant execute on function public.senate_vote_checks() to authenticated;
grant execute on function public.senate_vote_checks() to service_role;
revoke all on function public.set_counting(p_status text, p_acknowledge text) from public, anon, authenticated;
grant execute on function public.set_counting(p_status text, p_acknowledge text) to authenticated;
grant execute on function public.set_counting(p_status text, p_acknowledge text) to service_role;
revoke all on function public.set_election_enabled(p_enabled boolean, p_reason text) from public, anon, authenticated;
grant execute on function public.set_election_enabled(p_enabled boolean, p_reason text) to authenticated;
grant execute on function public.set_election_enabled(p_enabled boolean, p_reason text) to service_role;
revoke all on function public.set_integrity(p_school text, p_printed_government integer, p_printed_senate integer, p_issued integer, p_registered integer, p_note text) from public, anon, authenticated;
grant execute on function public.set_integrity(p_school text, p_printed_government integer, p_printed_senate integer, p_issued integer, p_registered integer, p_note text) to authenticated;
grant execute on function public.set_integrity(p_school text, p_printed_government integer, p_printed_senate integer, p_issued integer, p_registered integer, p_note text) to service_role;
revoke all on function public.set_poll_status(p_poll uuid, p_status text) from public, anon, authenticated;
grant execute on function public.set_poll_status(p_poll uuid, p_status text) to authenticated;
grant execute on function public.set_poll_status(p_poll uuid, p_status text) to service_role;
revoke all on function public.start_recount(p_race text, p_reason text) from public, anon, authenticated;
grant execute on function public.start_recount(p_race text, p_reason text) to authenticated;
grant execute on function public.start_recount(p_race text, p_reason text) to service_role;
revoke all on function public.undo_ballot(p_race text, p_device text) from public, anon, authenticated;
grant execute on function public.undo_ballot(p_race text, p_device text) to authenticated;
grant execute on function public.undo_ballot(p_race text, p_device text) to service_role;
revoke all on function public.verify_ballot_chain() from public, anon, authenticated;
grant execute on function public.verify_ballot_chain() to authenticated;
grant execute on function public.verify_ballot_chain() to service_role;
revoke all on table public.finance_categories from anon, authenticated;
grant select,insert on table public.finance_categories to authenticated;
revoke all on table public.finance_entries from anon, authenticated;
grant select on table public.finance_entries to authenticated;
revoke all on table public.finance_items from anon, authenticated;
grant select,insert on table public.finance_items to authenticated;
revoke all on table public.poll_options from anon, authenticated;
grant select on table public.poll_options to authenticated;
revoke all on table public.poll_voters from anon, authenticated;
grant select on table public.poll_voters to authenticated;
revoke all on table public.poll_votes from anon, authenticated;
revoke all on table public.polls from anon, authenticated;
grant select on table public.polls to authenticated;


-- ============================================================================
-- Realtime
-- ============================================================================

alter publication supabase_realtime add table public.ballots, public.election_integrity, public.elections, public.gov_agenda_items, public.gov_attendance, public.gov_meetings, public.gov_motion_ballots, public.gov_motions, public.race_confirmations, public.race_rounds;


-- ============================================================================
-- Starting data
-- ============================================================================

INSERT INTO public.academic_years (id, label, start_date, end_date, is_current, created_at) VALUES ('11111111-1111-1111-1111-111111111111', '2025-2026', '2025-09-01', '2026-06-30', true, '2026-11-30 22:47:55.679533+01');
INSERT INTO public.election_config (id, organization_name, site_name, tagline, logo_url, email_domains, schools, senate_seats, senate_max_choices, government_label, senate_label, updated_by, updated_at) VALUES (true, 'American School of Kosovo', 'ASK Votes', 'Student Government', '/images/logo-mark.png', '{askosova.org}', '[{"key": "middle", "label": "Middle School", "max_grade": 8, "min_grade": 0}, {"key": "high", "label": "High School", "max_grade": 99, "min_grade": 9}]', 5, 3, 'Government', 'Senator', NULL, '2026-11-30 22:47:56.113429+01');
INSERT INTO public.elections (id, academic_year_id, title, timezone, current_stage, created_at, updated_at, counting_status, counting_started_at, counting_ended_at, is_enabled, disabled_at, disabled_by, disabled_reason) VALUES ('22222222-2222-2222-2222-222222222222', '11111111-1111-1111-1111-111111111111', 'ASK Student Government Election 2025-2026', 'Europe/Berlin', 'applications_open', '2026-11-30 22:47:55.680074+01', '2026-11-30 22:47:55.680074+01', 'not_started', NULL, NULL, true, NULL, NULL, NULL);


-- ============================================================================
-- Sign-in: passwords, sessions and email links
-- ============================================================================
-- Credentials live in these tables instead of Supabase Auth. The app checks a password, then signs
-- a short-lived JWT (sub = profiles.id, role = authenticated) with the project's JWT secret, so every
-- RLS policy that calls auth.uid(), and Realtime, keep working.
--
-- All three tables are private: RLS is on, there are no policies, and anon and authenticated have no
-- grants. Only the service role (server code) can read or write them.

create table public.user_credentials (
  user_id uuid primary key references public.profiles(id) on delete cascade,
  password_hash text not null,
  password_changed_at timestamptz not null default now(),
  failed_attempts int not null default 0,
  locked_until timestamptz,
  created_at timestamptz not null default now()
);

-- Only a SHA-256 of the session token is stored, so a leaked table cannot be replayed as cookies.
create table public.auth_sessions (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  token_hash text not null unique,
  created_at timestamptz not null default now(),
  last_seen_at timestamptz not null default now(),
  expires_at timestamptz not null,
  user_agent text
);
create index auth_sessions_user_idx on public.auth_sessions (user_id);
create index auth_sessions_expires_idx on public.auth_sessions (expires_at);

-- One-time email links (verify an address, reset a password). Hashed, expiring, single use.
create table public.auth_tokens (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  purpose text not null check (purpose in ('verify_email', 'reset_password')),
  token_hash text not null unique,
  expires_at timestamptz not null,
  used_at timestamptz,
  created_at timestamptz not null default now()
);
create index auth_tokens_user_idx on public.auth_tokens (user_id, purpose, created_at desc);

alter table public.user_credentials enable row level security;
alter table public.auth_sessions enable row level security;
alter table public.auth_tokens enable row level security;

revoke all on public.user_credentials from anon, authenticated;
revoke all on public.auth_sessions from anon, authenticated;
revoke all on public.auth_tokens from anon, authenticated;

-- Profiles are created by the app (service role), not by a trigger on auth.users.
alter table public.profiles alter column id set default gen_random_uuid();

-- Signed-in users may read their own profile and change only their name, grade and homeroom.
-- email, email_verified and account_status are set by the server alone. (A column-level REVOKE cannot
-- take away a table-level UPDATE, so the table-level grant is removed and columns are granted one by one.)
revoke all on public.profiles from anon, authenticated;
grant select on public.profiles to authenticated;
grant update (full_name, grade_level, homeroom) on public.profiles to authenticated;

-- Only the allowed email domains can register, even if a profile is written directly.
drop trigger if exists enforce_signup_domain on public.profiles;
create trigger enforce_signup_domain before insert on public.profiles
  for each row execute function public.enforce_signup_domain();

-- Housekeeping the app calls when someone signs in: removes expired sessions and spent or expired links.
create function public.purge_expired_auth()
returns void language sql security definer set search_path = public as $$
  delete from public.auth_sessions where expires_at < now();
  delete from public.auth_tokens where expires_at < now() - interval '1 day' or used_at < now() - interval '1 day';
$$;
revoke all on function public.purge_expired_auth() from public, anon, authenticated;
grant execute on function public.purge_expired_auth() to service_role;
