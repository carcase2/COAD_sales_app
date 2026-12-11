-- 고수 현장 테이블이 gosu 스키마로 옮겨짐 (coad-gosu-followup 마이그레이션 gosu_schema).
-- public.gosu_sites / public.gosu_site_followups 는 옛 앱 버전용 호환 뷰라,
-- 20261211180000_gosu_site_close_vanished_cancels 의 함수를 gosu 테이블을 직접 보도록 다시 만든다.
-- 동작(조건·스케줄)은 그대로. 크론은 public.gosu_close_vanished_cancels() 를 계속 부른다.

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
  select max(synced_at) into latest from gosu.gosu_sites;
  -- 동기화가 멈춘 상태면 '목록에서 빠짐'을 판단할 수 없다
  if latest is null or latest < now() - interval '30 minutes' then
    return 0;
  end if;

  with last_call as (
    select distinct on (f.gosu_id) f.gosu_id, f.result
    from gosu.gosu_site_followups f
    order by f.gosu_id, f.created_at desc
  )
  update gosu.gosu_sites s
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
