\set ON_ERROR_STOP 1
create or replace function pg_temp.ok(c boolean, t text) returns void language plpgsql as $$ begin if not c then raise exception 'FAIL: %', t; end if; raise notice 'ok   %', t; end $$;
-- helper: pretend time passed for a run
create or replace function pg_temp.age(r uuid, secs int) returns void language sql as $$
  update four_runs set started_at = started_at - make_interval(secs => secs) where run_id = r;
  update four_station_scores set received_at = received_at - make_interval(secs => secs) where run_id = r; $$;
do $$
declare d text := repeat('a', 64); d2 text := repeat('b', 64); s jsonb; r uuid; r2 uuid; i int;
begin
  -- 1 start
  s := four_start(d, 'ip', 'test'); perform pg_temp.ok((s->>'ok')::bool and s->>'run' is not null, 'start issues a run id (tier 1)'); r := (s->>'run')::uuid;
  perform pg_temp.ok((four_start('short', null, null)->>'error') = 'device', 'bad device id refused');
  -- 2 order
  perform pg_temp.age(r, 61);
  perform pg_temp.ok((four_station(r, d, 2, 10)->>'error') = 'order', 'station 2 before 1 refused');
  perform pg_temp.ok((four_station(r, d2, 1, 10)->>'error') = 'run', 'another device cannot write this run');
  -- 3 station 1 + duplicate
  perform pg_temp.ok((four_station(r, d, 1, 21)->>'ok')::bool, 'station 1 recorded');
  s := four_station(r, d, 1, 999); perform pg_temp.ok((s->>'duplicate')::bool and (s->>'score')::int = 21, 'resend of station 1 returns stored score, changes nothing');
  perform pg_temp.ok((select count(*) from four_station_scores where run_id = r) = 1, 'still one row for station 1');
  -- 4 timing flag: station 2 immediately
  perform pg_temp.ok((four_station(r, d, 2, 15)->>'ok')::bool, 'station 2 accepted (too fast)');
  perform pg_temp.ok((select flags from four_runs where run_id = r) @> array['fast-s2'], 'too-fast station flagged');
  perform pg_temp.age(r, 61); perform four_station(r, d, 3, 6);
  perform pg_temp.age(r, 61); s := four_station(r, d, 4, 28);
  perform pg_temp.ok((s->>'total')::int = 70 and s->>'status' = 'flagged', 'server total 21+15+6+28=70, flagged run not complete');
  perform pg_temp.ok((four_station(r, d, 4, 1)->>'duplicate')::bool, 'resend after finish is a duplicate');
  -- 5 clean run, ceiling, range
  r2 := (four_start(d2, 'ip', 'test')->>'run')::uuid;
  for i in 1..4 loop perform pg_temp.age(r2, 61); s := four_station(r2, d2, i, case i when 3 then 8 else 30 end); end loop;
  perform pg_temp.ok(s->>'status' = 'complete' and (s->>'total')::int = 98, 'clean run completes with total 98');
  perform pg_temp.ok((four_station(r2, d2, 1, -1)->>'error') = 'range', 'negative score refused');
  r := (four_start(d, 'ip', 'test')->>'run')::uuid; perform pg_temp.age(r, 61);
  perform four_station(r, d, 1, 500); perform pg_temp.ok((select flags from four_runs where run_id = r) @> array['ceiling-s1'], 'over-ceiling score flagged');
  -- 6 one running run per device
  perform four_start(d, 'ip', 'test');
  perform pg_temp.ok((select status from four_runs where run_id = r) = 'abandoned', 'new start abandons the device''s unfinished run');
  -- 7 expiry
  r := (four_start(d, 'ip', 'test')->>'run')::uuid; update four_runs set started_at = now() - interval '31 minutes' where run_id = r;
  perform pg_temp.ok((four_station(r, d, 1, 5)->>'error') = 'expired', 'run older than 30 minutes expires');
  -- 8 nickname
  perform pg_temp.ok((four_nickname(r2, d2, 'Admin1')->>'error') = 'reserved', 'reserved nickname refused');
  perform pg_temp.ok((four_nickname(r2, d2, '<b>x')->>'error') = 'format', 'nickname with markup refused');
  perform pg_temp.ok((four_nickname(r2, d, 'Thief')->>'error') = 'run', 'nickname only from the run''s own device');
  perform pg_temp.ok((four_nickname(r2, d2, 'L0s3r')->>'error') = 'blocked', 'bullying nickname in disguise refused (L0s3r)');
  perform pg_temp.ok((four_nickname(r2, d2, 'p.u.t.o 1')->>'error') = 'blocked', 'Spanish insult with separators refused');
  perform pg_temp.ok((four_nickname(r2, d2, 'Kilyou99')->>'error') = 'blocked', 'violent nickname refused');
  perform pg_temp.ok(four_nickname_ok('Clutch PR') and four_nickname_ok('Shooter 23') and four_nickname_ok('La Bala'), 'clean basketball names accepted');
  perform pg_temp.ok((four_nickname(r2, d2, 'Clutch PR')->>'ok')::bool, 'nickname set');
  perform pg_temp.ok((four_nickname(r2, d2, 'Again')->>'error') = 'set', 'nickname set only once');
  -- 9 rate limit
  for i in 1..25 loop s := four_start(repeat('c',64), null, null); end loop;
  perform pg_temp.ok(s->>'error' = 'too-many', 'more than 20 runs per hour per device refused');
end $$;
-- 10 leaderboard as the public key
set role anon;
select pg_temp.ok((select count(*) from four_leaderboard('day')) = 1, 'public board shows only complete unflagged runs (1)');
select pg_temp.ok((select name from four_leaderboard('all')) = 'Clutch PR' and (select total from four_leaderboard('all')) = 98, 'board shows nickname + total');
do $$ begin begin perform * from four_runs; raise exception 'FAIL: public read of runs'; exception when insufficient_privilege then raise notice 'ok   public key cannot read runs table'; end; end $$;
do $$ begin begin perform four_start(repeat('z',64), null, null); raise exception 'FAIL: public start'; exception when insufficient_privilege then raise notice 'ok   public key cannot start a run (server only)'; end; end $$;
do $$ begin begin perform four_station(gen_random_uuid(), repeat('z',64), 1, 1); raise exception 'FAIL'; exception when insufficient_privilege then raise notice 'ok   public key cannot record a station'; end; end $$;
do $$ begin begin perform * from four_admin_runs(); raise exception 'FAIL'; exception when insufficient_privilege then raise notice 'ok   public key cannot open admin report'; end; end $$;
reset role;
-- 11 admin
set request.jwt.claims = '{"email":"someone@x.test"}'; set role authenticated;
do $$ begin begin perform * from four_admin_runs(); raise exception 'FAIL'; exception when insufficient_privilege then raise notice 'ok   signed-in non-admin refused'; end; end $$;
reset role; set request.jwt.claims = '{"email":"owner@example.test"}'; set role authenticated;
select pg_temp.ok((select count(*) from four_admin_runs()) >= 5, 'admin report lists runs');
select pg_temp.ok((select s1 from four_admin_runs(null,null,'flagged') limit 1) is not null, 'admin report shows station scores and flagged filter');
select pg_temp.ok((select (four_admin_review(run_id,'complete')->>'ok')::bool from four_admin_runs(null,null,'flagged') limit 1), 'admin can clear a flagged run after review');
select pg_temp.ok((select (four_admin_nickname(run_id)->>'ok')::bool from four_admin_runs() where nickname = 'Clutch PR' limit 1), 'admin can remove a nickname');
reset role;
select pg_temp.ok((select nickname is null and 'nickname-removed' = any(flags) from four_runs where flags @> '{nickname-removed}' limit 1), 'removed nickname is gone and marked');
select pg_temp.ok((four_nickname((select run_id from four_runs where flags @> '{nickname-removed}' limit 1), repeat('b',64), 'NewName')->>'error') = 'removed', 'a run whose name was removed cannot be renamed');
set request.jwt.claims = '{"email":"owner@example.test"}'; set role authenticated;
reset role; set role anon;
select pg_temp.ok((select count(*) from four_leaderboard('all')) = 2, 'reviewed run now appears on the board');
select pg_temp.ok((select count(*) from four_leaderboard('all') where name like 'PLAYER-%') = 2, 'after removal the board shows PLAYER-XXXX, never the removed name');
reset role;
