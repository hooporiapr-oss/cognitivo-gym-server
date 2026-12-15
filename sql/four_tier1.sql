-- ═══════════════════════════════════════════════════════════════════════
-- THE FOUR · TIER 1 · PUBLIC ARENA (practice rankings) · 15 Dec 2026
-- Project sdaphocueugzfvjovuxd. NEW objects only; nothing existing changes.
-- NOT executed: requires executive approval. Rollback at the end of file.
--
-- Rules live here so every check happens in one locked transaction:
--   one run id per championship (server-issued), stations in order 1-4,
--   one score per station (a resend returns the stored result), server
--   timing per station, score range, total calculated here, suspicious
--   runs flagged (kept, hidden from rankings until an admin reviews them).
-- The public key can only read the practice leaderboard: nickname or
-- "PLAYER-XXXX", total, date. Never device ids, run ids or flags.
-- tier: 1 = practice (this file). 2 = verified championships (future).
-- ═══════════════════════════════════════════════════════════════════════
begin;

create table public.four_runs (
  run_id       uuid primary key default gen_random_uuid(),
  tier         smallint not null default 1 check (tier in (1, 2)),
  event_id     uuid,                                   -- scheduled championships (Tier 2)
  device_hash  text not null check (length(device_hash) between 32 and 128),
  ip_hash      text,
  nickname     text check (nickname is null or nickname ~ '^[A-Za-z0-9][A-Za-z0-9 ._-]{1,14}[A-Za-z0-9]$'),
  status       text not null default 'running' check (status in ('running','complete','flagged','hidden','abandoned')),
  flags        text[] not null default '{}',
  total        integer check (total is null or total >= 0),
  started_at   timestamptz not null default now(),
  finished_at  timestamptz,
  reviewed_at  timestamptz,
  client       text check (client is null or length(client) <= 40)
);
create index four_runs_board on public.four_runs (tier, status, finished_at);
create index four_runs_device on public.four_runs (device_hash, started_at desc);

create table public.four_station_scores (
  run_id       uuid not null references public.four_runs(run_id) on delete restrict,
  station      smallint not null check (station between 1 and 4),
  game         text not null check (game in ('recall','recognition','replay','fortress')),
  score        integer not null check (score between 0 and 100000),
  received_at  timestamptz not null default now(),
  primary key (run_id, station)
);

alter table public.four_runs enable row level security;
alter table public.four_station_scores enable row level security;
revoke all on public.four_runs, public.four_station_scores from public, anon, authenticated;
grant all on public.four_runs, public.four_station_scores to service_role;

-- ── Tunables (practice tier). Ceilings only FLAG; they never reject. ──
create or replace function public.four_rules() returns jsonb language sql immutable as $$
  select jsonb_build_object(
    'station_seconds', 60,       -- each station is a 60-second clock
    'min_gap_seconds', 58,       -- a station result cannot arrive sooner than this after the previous one
    'max_run_minutes', 30,       -- an unfinished run older than this is abandoned
    'runs_per_hour',   20,       -- per device
    'ceiling', jsonb_build_object('recall',120,'recognition',120,'replay',40,'fortress',120)  -- calibrate from real play
  ) $$;

-- ── Start a run (server only) ──
create or replace function public.four_start(p_device_hash text, p_ip_hash text, p_client text)
 returns jsonb language plpgsql security definer set search_path to 'public' as $$
declare r jsonb := four_rules(); n int; id uuid;
begin
  if p_device_hash is null or length(p_device_hash) < 32 then
    return jsonb_build_object('ok', false, 'error', 'device');
  end if;
  select count(*) into n from four_runs
   where device_hash = p_device_hash and started_at > now() - interval '1 hour';
  if n >= (r->>'runs_per_hour')::int then
    return jsonb_build_object('ok', false, 'error', 'too-many');
  end if;
  -- a device plays one championship at a time: an earlier unfinished one ends here
  update four_runs set status = 'abandoned', finished_at = now()
   where device_hash = p_device_hash and status = 'running';
  insert into four_runs (device_hash, ip_hash, client) values (p_device_hash, p_ip_hash, left(p_client, 40))
  returning run_id into id;
  return jsonb_build_object('ok', true, 'run', id, 'tier', 1);
end $$;

-- ── Record one station (server only) ──
create or replace function public.four_station(p_run uuid, p_device_hash text, p_station int, p_score int)
 returns jsonb language plpgsql security definer set search_path to 'public' as $$
declare
  r jsonb := four_rules(); run four_runs%rowtype; have four_station_scores%rowtype;
  games text[] := array['recall','recognition','replay','fortress'];
  g text; prev timestamptz; n int; f text[] := '{}'; tot int; st text;
begin
  if p_station is null or p_station < 1 or p_station > 4 then return jsonb_build_object('ok', false, 'error', 'station'); end if;
  if p_score is null or p_score < 0 or p_score > 100000 then return jsonb_build_object('ok', false, 'error', 'range'); end if;
  select * into run from four_runs where run_id = p_run for update;
  if not found or run.device_hash <> p_device_hash then return jsonb_build_object('ok', false, 'error', 'run'); end if;
  g := games[p_station];

  -- duplicate: the same station again returns what is stored; nothing changes
  select * into have from four_station_scores where run_id = p_run and station = p_station;
  if found then
    return jsonb_build_object('ok', true, 'duplicate', true, 'station', p_station, 'score', have.score,
                              'status', run.status, 'total', run.total);
  end if;

  if run.status <> 'running' then return jsonb_build_object('ok', false, 'error', 'closed', 'status', run.status); end if;
  if now() - run.started_at > make_interval(mins => (r->>'max_run_minutes')::int) then
    update four_runs set status = 'abandoned', finished_at = now() where run_id = p_run;
    return jsonb_build_object('ok', false, 'error', 'expired');
  end if;

  select count(*), max(received_at) into n, prev from four_station_scores where run_id = p_run;
  if p_station <> n + 1 then return jsonb_build_object('ok', false, 'error', 'order', 'expected', n + 1); end if;

  -- timing: a 60-second station cannot finish sooner than the minimum gap
  if now() - coalesce(prev, run.started_at) < make_interval(secs => (r->>'min_gap_seconds')::int) then
    f := array_append(f, 'fast-s' || p_station);
  end if;
  if p_score > ((r->'ceiling')->>g)::int then
    f := array_append(f, 'ceiling-s' || p_station);
  end if;

  insert into four_station_scores (run_id, station, game, score) values (p_run, p_station, g, p_score);
  if array_length(f, 1) > 0 then
    update four_runs set flags = flags || f where run_id = p_run;
  end if;

  if p_station = 4 then
    select sum(score) into tot from four_station_scores where run_id = p_run;
    select case when cardinality(flags) > 0 then 'flagged' else 'complete' end into st from four_runs where run_id = p_run;
    update four_runs set total = tot, status = st, finished_at = now() where run_id = p_run;
    return jsonb_build_object('ok', true, 'station', 4, 'score', p_score, 'total', tot, 'status', st);
  end if;
  return jsonb_build_object('ok', true, 'station', p_station, 'score', p_score, 'status', 'running');
end $$;

-- ── PURE PLAY CODE: nickname filter (zero toxicity) ──
-- Normalises look-alike spellings (0→o, 1→i, 3→e, 4→a, 5→s, 7→t, @→a, $→s, ñ→n), drops
-- separators, collapses repeated letters, then refuses names containing offensive,
-- bullying, hateful, sexual or violent terms (English and Spanish). Admins can also remove
-- any nickname (four_admin_nickname). The list is maintained here, in one place.
create or replace function public.four_nickname_ok(p text) returns boolean language sql immutable as $$
  with n as (
    select regexp_replace(regexp_replace(translate(lower(coalesce(p, '')), '013457@$!ñáéíóúü', 'oieastasinaeiouu'),
                          '[^a-z]', '', 'g'), '(.)\1+', '\1', 'g') as t
  )
  select not exists (
    select 1 from n, unnest(array[
      'fuck','fuk','fck','shit','bitch','cunt','dick','cock','pusy','penis','porn','sex','tits','bobs','whor','slut',
      'bastard','nigr','niga','niger','fagot','fag','retard','nazi','hitler','rapist','raping','molest','pedo',
      'kys','kilyou','kilself','murder','terorist','suicid','idiot','stupid','moron','loser','dumbas','ugly',
      'puta','puto','pendej','cabron','mierda','joder','verga','bicho','mamao','mamabicho','perra','zora','maric',
      'cono','carajo','estupid','idiota','imbecil','asesin','matarte','muerete','tematare','gordo','feo','nazi'
    ]) w where n.t like '%' || w || '%'
  ) $$;

-- ── Optional nickname, once, on a finished run (server only) ──
create or replace function public.four_nickname(p_run uuid, p_device_hash text, p_nickname text)
 returns jsonb language plpgsql security definer set search_path to 'public' as $$
declare nick text := btrim(regexp_replace(coalesce(p_nickname, ''), '\s+', ' ', 'g')); run four_runs%rowtype;
begin
  if nick !~ '^[A-Za-z0-9][A-Za-z0-9 ._-]{1,14}[A-Za-z0-9]$' then return jsonb_build_object('ok', false, 'error', 'format'); end if;
  if lower(regexp_replace(nick, '[^A-Za-z0-9]', '', 'g')) ~ '(admin|gostar|hooporia|official|oficial|moderator|staff|support|soporte)' then
    return jsonb_build_object('ok', false, 'error', 'reserved');
  end if;
  if not public.four_nickname_ok(nick) then return jsonb_build_object('ok', false, 'error', 'blocked'); end if;
  select * into run from four_runs where run_id = p_run for update;
  if not found or run.device_hash <> p_device_hash then return jsonb_build_object('ok', false, 'error', 'run'); end if;
  if run.status not in ('complete', 'flagged') then return jsonb_build_object('ok', false, 'error', 'unfinished'); end if;
  if run.nickname is not null then return jsonb_build_object('ok', false, 'error', 'set'); end if;
  if 'nickname-removed' = any(run.flags) then return jsonb_build_object('ok', false, 'error', 'removed'); end if;
  update four_runs set nickname = nick where run_id = p_run;
  return jsonb_build_object('ok', true, 'nickname', nick);
end $$;

-- ── Public practice leaderboard (the only public read) ──
create or replace function public.four_leaderboard(p_period text default 'day', p_limit int default 50)
 returns table(rank bigint, name text, total int, played_at timestamptz)
 language sql stable security definer set search_path to 'public' as $$
  with w as (
    select case lower(coalesce(p_period, 'day'))
             when 'day'   then date_trunc('day',   now() at time zone 'America/Puerto_Rico') at time zone 'America/Puerto_Rico'
             when 'week'  then date_trunc('week',  now() at time zone 'America/Puerto_Rico') at time zone 'America/Puerto_Rico'
             when 'month' then date_trunc('month', now() at time zone 'America/Puerto_Rico') at time zone 'America/Puerto_Rico'
             else '-infinity'::timestamptz end as since
  ), best as (
    select distinct on (device_hash) device_hash, nickname, total, finished_at
      from four_runs, w
     where tier = 1 and status = 'complete' and finished_at >= w.since
     order by device_hash, total desc, finished_at asc
  )
  select rank() over (order by total desc, finished_at asc),
         coalesce(nickname, 'PLAYER-' || upper(substr(md5(device_hash), 1, 4))),
         total, finished_at
    from best
   order by total desc, finished_at asc
   limit greatest(1, least(coalesce(p_limit, 50), 100));
$$;

-- ── Admin reporting (signed-in admins only, existing is_admin rule) ──
create or replace function public.four_admin_runs(p_from timestamptz default null, p_to timestamptz default null, p_status text default null)
 returns table(run_id uuid, tier smallint, status text, flags text[], nickname text, player text,
               s1 int, s2 int, s3 int, s4 int, total int, started_at timestamptz, finished_at timestamptz, reviewed_at timestamptz)
 language plpgsql stable security definer set search_path to 'public' as $$
begin
  if not coalesce(public.is_admin(), false) then raise exception 'not authorized' using errcode = '42501'; end if;
  return query
  select r.run_id, r.tier, r.status, r.flags, r.nickname,
         'PLAYER-' || upper(substr(md5(r.device_hash), 1, 4)),
         max(s.score) filter (where s.station = 1), max(s.score) filter (where s.station = 2),
         max(s.score) filter (where s.station = 3), max(s.score) filter (where s.station = 4),
         r.total, r.started_at, r.finished_at, r.reviewed_at
    from four_runs r left join four_station_scores s on s.run_id = r.run_id
   where (p_from is null or r.started_at >= p_from) and (p_to is null or r.started_at < p_to)
     and (p_status is null or r.status = p_status)
   group by r.run_id
   order by r.started_at desc
   limit 5000;
end $$;

create or replace function public.four_admin_review(p_run uuid, p_status text)
 returns jsonb language plpgsql security definer set search_path to 'public' as $$
begin
  if not coalesce(public.is_admin(), false) then raise exception 'not authorized' using errcode = '42501'; end if;
  if p_status not in ('complete', 'hidden', 'flagged') then return jsonb_build_object('ok', false, 'error', 'status'); end if;
  update four_runs set status = p_status, reviewed_at = now()
   where run_id = p_run and status in ('complete', 'hidden', 'flagged') and total is not null;
  return jsonb_build_object('ok', found);
end $$;

-- Moderation: remove a nickname (the run then shows PLAYER-XXXX and cannot be renamed)
create or replace function public.four_admin_nickname(p_run uuid)
 returns jsonb language plpgsql security definer set search_path to 'public' as $$
begin
  if not coalesce(public.is_admin(), false) then raise exception 'not authorized' using errcode = '42501'; end if;
  update four_runs set nickname = null, reviewed_at = now(),
         flags = case when 'nickname-removed' = any(flags) then flags else flags || '{nickname-removed}'::text[] end
   where run_id = p_run;
  return jsonb_build_object('ok', found);
end $$;

-- ── Who may call what ──
revoke all on function public.four_rules(), public.four_start(text, text, text), public.four_station(uuid, text, int, int),
  public.four_nickname(uuid, text, text), public.four_leaderboard(text, int), public.four_admin_runs(timestamptz, timestamptz, text),
  public.four_admin_review(uuid, text), public.four_admin_nickname(uuid), public.four_nickname_ok(text) from public, anon, authenticated;
grant execute on function public.four_start(text, text, text), public.four_station(uuid, text, int, int),
  public.four_nickname(uuid, text, text), public.four_rules() to service_role;
grant execute on function public.four_leaderboard(text, int) to anon, authenticated, service_role;
grant execute on function public.four_admin_runs(timestamptz, timestamptz, text), public.four_admin_review(uuid, text), public.four_admin_nickname(uuid) to authenticated, service_role;
grant execute on function public.four_nickname_ok(text) to service_role;

commit;

-- ═══ ROLLBACK (removes only what this file created; run only if no results need keeping) ═══
-- begin;
-- drop function if exists public.four_admin_nickname(uuid), public.four_nickname_ok(text), public.four_admin_review(uuid, text), public.four_admin_runs(timestamptz, timestamptz, text),
--   public.four_leaderboard(text, int), public.four_nickname(uuid, text, text), public.four_station(uuid, text, int, int),
--   public.four_start(text, text, text), public.four_rules();
-- drop table if exists public.four_station_scores, public.four_runs;
-- commit;
