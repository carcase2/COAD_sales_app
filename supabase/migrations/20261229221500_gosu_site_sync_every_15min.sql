-- 고수 사이트 자동 동기화(gosu-site-sync) 간격을 5분 → 15분으로 바꾼다.
-- 도는 시간대(07:00~21:45 KST)와 부르는 내용(20261126200000 에서 등록한 명령)은 그대로 둔다.
do $$
declare
  sync_job_id bigint;
begin
  select jobid into sync_job_id from cron.job where jobname = 'gosu-site-sync';
  if sync_job_id is null then
    raise notice 'gosu-site-sync 예약이 없습니다. 20261126200000 을 먼저 돌리세요.';
    return;
  end if;
  perform cron.alter_job(job_id := sync_job_id, schedule := '*/15 0-12,22-23 * * *');
end;
$$;
