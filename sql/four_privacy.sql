-- THE FOUR · data minimization (Dec 2026). PREPARED, NOT EXECUTED: needs separate authorization.
-- 1) four_purge(p_days): deletes championship records older than p_days (minimum 30). Called by the gym server
--    at most once an hour after a run starts. Server only.
-- 2) One-time cleanup: the network-address code and client label that earlier runs stored are removed.
-- Rollback: drop function public.four_purge(int). Deleted rows and cleared codes are not recoverable by design.
begin;
create or replace function public.four_purge(p_days int default 90)
 returns int language plpgsql security definer set search_path to 'public' as $$
declare n int;
begin
  if p_days is null or p_days < 30 then raise exception 'retention too short'; end if;
  delete from four_station_scores where run_id in
    (select run_id from four_runs where started_at < now() - make_interval(days => p_days));
  with d as (delete from four_runs where started_at < now() - make_interval(days => p_days) returning 1)
  select count(*) into n from d;
  return n;
end $$;
revoke all on function public.four_purge(int) from public, anon, authenticated;
grant execute on function public.four_purge(int) to service_role;

update public.four_runs set ip_hash = null, client = null where ip_hash is not null or client is not null;
commit;
