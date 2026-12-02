-- 자동문의고수 팔로업 알림을 하루 한 번(09시)에서 09·12·15·18·19시(KST)로 늘린다.
-- UTC 로는 00·03·06·09·10시. 같은 회차 중복은 함수가 `follow:날짜:시:사용자` 키로 막는다.

do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    begin
      perform cron.unschedule('gosu-follow-due-morning');
    exception
      when others then
        null;
    end;
    begin
      perform cron.unschedule('gosu-follow-due');
    exception
      when others then
        null;
    end;

    perform cron.schedule(
      'gosu-follow-due',
      '0 0,3,6,9,10 * * *',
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
