-- 사업자등록증 보관함: 국세청 사업자 상태(계속·휴업·폐업) 자동 조회.
-- 조회는 Edge Function check-business-status 가 한다 (국세청 키는 함수 비밀값 DATA_GO_KR_SERVICE_KEY).
--   1) 새로 넣거나 사업자번호가 바뀌면 그 건만 바로 조회 (트리거 → pg_net)
--   2) 매주 월요일 08:00 KST 전체 다시 조회 (pg_cron)

alter table public.business_licenses
  -- 'active' 계속사업자 / 'suspended' 휴업자 / 'closed' 폐업자 / 'unregistered' 국세청 미등록 / null 아직 조회 전
  add column if not exists nts_status text
    check (nts_status in ('active', 'suspended', 'closed', 'unregistered')),
  -- 국세청 과세유형 문구 (예: 부가가치세 일반과세자)
  add column if not exists nts_tax_type text,
  -- 폐업일
  add column if not exists nts_closed_on date,
  add column if not exists nts_checked_at timestamptz;

create index if not exists business_licenses_nts_status_idx
  on public.business_licenses (nts_status)
  where deleted_at is null;

-- 국세청 결과만 바뀐 UPDATE 는 updated_at 을 건드리지 않는다 (목록이 최근 수정순이라 매주 조회로 순서가 뒤섞이지 않게).
-- 사업자번호가 바뀌면 옛 조회 결과는 지운다.
create or replace function public.business_licenses_touch_search()
returns trigger
language plpgsql
as $$
begin
  NEW.biz_no := regexp_replace(coalesce(NEW.biz_no, ''), '[^0-9]', '', 'g');
  NEW.search_text := lower(concat_ws(
    ' ',
    NEW.company_name,
    NEW.biz_no,
    case when length(NEW.biz_no) = 10
      then substr(NEW.biz_no, 1, 3) || '-' || substr(NEW.biz_no, 4, 2) || '-' || substr(NEW.biz_no, 6)
      else '' end,
    NEW.representative,
    NEW.address,
    NEW.memo,
    NEW.created_by_name
  ));

  if TG_OP = 'UPDATE' then
    if NEW.biz_no is distinct from OLD.biz_no then
      NEW.nts_status := null;
      NEW.nts_tax_type := null;
      NEW.nts_closed_on := null;
      NEW.nts_checked_at := null;
    end if;
    if (to_jsonb(NEW) - array['nts_status', 'nts_tax_type', 'nts_closed_on', 'nts_checked_at', 'updated_at'])
       = (to_jsonb(OLD) - array['nts_status', 'nts_tax_type', 'nts_closed_on', 'nts_checked_at', 'updated_at']) then
      NEW.updated_at := OLD.updated_at;
      return NEW;
    end if;
  end if;

  NEW.updated_at := now();
  return NEW;
end;
$$;

-- 새 건·사업자번호 변경 → 그 건만 바로 조회
create or replace function public.trg_business_license_nts_check()
returns trigger
language plpgsql
security definer
set search_path = public, extensions
as $$
begin
  if NEW.deleted_at is not null or length(NEW.biz_no) <> 10 then
    return NEW;
  end if;
  if TG_OP = 'UPDATE' and NEW.biz_no is not distinct from OLD.biz_no then
    return NEW;
  end if;
  perform net.http_post(
    url := 'https://qemerxtickpvjcgowyrd.supabase.co/functions/v1/check-business-status',
    headers := jsonb_build_object('Content-Type', 'application/json'),
    body := jsonb_build_object('ids', jsonb_build_array(NEW.id))
  );
  return NEW;
exception
  when others then
    raise warning 'trg_business_license_nts_check failed: %', SQLERRM;
    return NEW;
end;
$$;

drop trigger if exists business_licenses_nts_check on public.business_licenses;
create trigger business_licenses_nts_check
  after insert or update of biz_no on public.business_licenses
  for each row
  execute function public.trg_business_license_nts_check();

-- 매주 월요일 08:00 KST (= 일요일 23:00 UTC) 전체 다시 조회
do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    begin
      perform cron.unschedule('business-license-nts-weekly');
    exception
      when others then
        null;
    end;
    perform cron.schedule(
      'business-license-nts-weekly',
      '0 23 * * 0',
      $cron$
      select net.http_post(
        url := 'https://qemerxtickpvjcgowyrd.supabase.co/functions/v1/check-business-status',
        headers := '{"Content-Type":"application/json"}'::jsonb,
        body := '{"all":true}'::jsonb,
        timeout_milliseconds := 60000
      );
      $cron$
    );
  else
    raise notice 'pg_cron 없음. business-license-nts-weekly 스케줄을 등록하지 못했습니다.';
  end if;
end;
$$;
