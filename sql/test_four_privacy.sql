\set ON_ERROR_STOP 1
create or replace function pg_temp.ok(c boolean, t text) returns void language plpgsql as $$ begin if not c then raise exception 'FAIL: %', t; end if; raise notice 'ok   %', t; end $$;
do $$
declare d text := repeat('9', 64); r1 uuid; r2 uuid; n int;
begin
  insert into four_runs (device_hash, ip_hash, client, started_at) values (d, 'iphash', 'web', now() - interval '120 days') returning run_id into r1;
  insert into four_station_scores (run_id, station, game, score) values (r1, 1, 'recall', 5);
  insert into four_runs (device_hash, ip_hash, client) values (d, 'iphash2', 'web') returning run_id into r2;
  perform pg_temp.ok((select count(*) from four_runs where device_hash = d and ip_hash is not null) = 2, 'before: address codes exist');
end $$;
\i sql/four_privacy.sql
do $$
declare n int;
begin
  perform pg_temp.ok((select count(*) from four_runs where ip_hash is not null or client is not null) = 0, 'cleanup removed address codes and client labels');
  perform pg_temp.ok((select count(*) from four_runs where device_hash = repeat('9', 64)) = 2, 'cleanup deleted nothing');
  n := four_purge(90);
  perform pg_temp.ok(n >= 1 and (select count(*) from four_runs where device_hash = repeat('9', 64) and started_at < now() - interval '90 days') = 0, 'purge deleted the run older than 90 days');
  perform pg_temp.ok((select count(*) from four_runs where device_hash = repeat('9', 64)) = 1 and (select count(*) from four_station_scores s where s.score = 5 and s.game = 'recall' and not exists (select 1 from four_runs r where r.run_id = s.run_id)) = 0, 'recent run kept; old run''s scores gone');
  begin perform four_purge(5); perform pg_temp.ok(false, 'short retention must be refused'); exception when others then perform pg_temp.ok(sqlerrm = 'retention too short', 'retention under 30 days refused'); end;
end $$;
set role anon;
do $$ begin begin perform four_purge(90); raise exception 'FAIL: anon can purge'; exception when insufficient_privilege then raise notice 'ok   anon cannot call purge'; end; end $$;
reset role;
