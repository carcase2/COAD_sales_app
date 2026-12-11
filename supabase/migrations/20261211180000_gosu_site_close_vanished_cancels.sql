-- 앱에서 "N차 통화 · 취소"로 기록한 고수 문의가 고수 사이트에서 정리되면(중복 접수 삭제 등)
-- 동기화 목록에서 빠져 `gosu_sites` 가 '접수중'으로 영영 남는다.
-- 동기화가 정상으로 돌고 있는데 30분 넘게 갱신되지 않은 '접수중' 건 중 마지막 통화가 취소인 건을 '취소'로 닫는다.
--
-- 고수 목록에 아직 있는(최근 동기화된) 건은 건드리지 않는다. 그런 건은 고수에서 접수취소를 해야 하므로
-- 앱의 "통화에서 취소 — 고수에서 접수취소 처리 필요" 알림이 그대로 뜬다.
-- 나중에 고수 목록에 다시 나타나면 동기화 upsert 가 고수 값으로 덮어쓴다.

create or replace function public.gosu_close_vanished_cancels()
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  latest timestamptz;
  closed integer;
begin
  select max(synced_at) into latest from public.gosu_sites;
  -- 동기화가 멈춘 상태면 '목록에서 빠짐'을 판단할 수 없다
  if latest is null or latest < now() - interval '30 minutes' then
    return 0;
  end if;

  with last_call as (
    select distinct on (f.gosu_id) f.gosu_id, f.result
    from public.gosu_site_followups f
    order by f.gosu_id, f.created_at desc
  )
  update public.gosu_sites s
     set worker_status = '취소',
         is_active = false,
         canceled_at = coalesce(s.canceled_at, now())
    from last_call l
   where l.gosu_id = s.gosu_id
     and s.worker_status = '접수중'
     and s.synced_at < latest - interval '30 minutes'
     and l.result ~ '^\d+차 통화 · (취소|연결·취소 의사)$';

  get diagnostics closed = row_count;
  return closed;
end;
$$;

revoke all on function public.gosu_close_vanished_cancels() from public, anon, authenticated;

-- 동기화 시간대(07~22시 KST)에 10분마다
do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    begin
      perform cron.unschedule('gosu-close-vanished-cancels');
    exception
      when others then
        null;
    end;
    perform cron.schedule(
      'gosu-close-vanished-cancels',
      '*/10 0-12,22-23 * * *',
      $cron$ select public.gosu_close_vanished_cancels(); $cron$
    );
  else
    raise notice 'pg_cron 없음. gosu-close-vanished-cancels 스케줄을 등록하지 못했습니다.';
  end if;
end;
$$;
