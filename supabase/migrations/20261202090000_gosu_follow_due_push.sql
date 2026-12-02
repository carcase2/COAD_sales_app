-- 자동문의고수 팔로업 예정일 아침 알림.
-- 매일 09:00 KST(00:00 UTC)에 notify-gosu-follow-due 를 부른다.
-- 함수가 오늘이 next_scheduled_date 인 미종료 건과 예정일이 지난 미처리 건(최근 60일)을
-- 담당자별로 묶어 푸시한다. 지난 건만 있는 사람은 주말에는 건너뛴다
-- 관리자는 담당자가 아니어도 모든 건을 받는다
-- (같은 날 같은 사람 중복은 gosu_reception_push_dedup 의 `follow:날짜:사용자` 키로 막는다).

create extension if not exists pg_net with schema extensions;

do $$
begin
  begin
    create extension if not exists pg_cron;
  exception
    when others then
      raise notice 'pg_cron unavailable: %', sqlerrm;
  end;

  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    begin
      perform cron.unschedule('gosu-follow-due-morning');
    exception
      when others then
        null;
    end;

    perform cron.schedule(
      'gosu-follow-due-morning',
      '0 0 * * *',
      $cron$
      select net.http_post(
        url := 'https://qemerxtickpvjcgowyrd.supabase.co/functions/v1/notify-gosu-follow-due',
        headers := '{"Content-Type":"application/json"}'::jsonb,
        body := '{}'::jsonb
      );
      $cron$
    );
  else
    raise notice 'pg_cron 없음. 팔로업 예정일 알림 스케줄을 등록하지 못했습니다.';
  end if;
end;
$$;
