-- 본사일반·대구지사 일정을 외주시공에 맡긴 경우.
-- 외주 일정은 본사(지사) 팀 칸(schedule_slots*)을 차지하지 않는다: slot 행 없이 start~end_date 로만 표시한다.
ALTER TABLE public.sales_schedule
  ADD COLUMN IF NOT EXISTS outsourced boolean NOT NULL DEFAULT false,
  ADD COLUMN IF NOT EXISTS outsource_team text NOT NULL DEFAULT '',
  ADD COLUMN IF NOT EXISTS outsource_cost integer;

ALTER TABLE public.sales_schedule_daegu
  ADD COLUMN IF NOT EXISTS outsourced boolean NOT NULL DEFAULT false,
  ADD COLUMN IF NOT EXISTS outsource_team text NOT NULL DEFAULT '',
  ADD COLUMN IF NOT EXISTS outsource_cost integer;

COMMENT ON COLUMN public.sales_schedule.outsourced IS '외주시공. true 면 schedule_slots 없이 기간으로만 표시';
COMMENT ON COLUMN public.sales_schedule.outsource_team IS '외주시공 업체·팀 이름';
COMMENT ON COLUMN public.sales_schedule.outsource_cost IS '외주시공비 (원, 선택)';
COMMENT ON COLUMN public.sales_schedule_daegu.outsourced IS '외주시공. true 면 schedule_slots_daegu 없이 기간으로만 표시';
COMMENT ON COLUMN public.sales_schedule_daegu.outsource_team IS '외주시공 업체·팀 이름';
COMMENT ON COLUMN public.sales_schedule_daegu.outsource_cost IS '외주시공비 (원, 선택)';
