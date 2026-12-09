-- 본사일반·대구지사 일정 알림 내역.
-- Edge Function notify-general-schedule / notify-daegu-schedule 이 알림을 보낼 때마다
-- (수신자가 없어도) 한 줄씩 남기고, 앱 일정 탭의 「알림 내역」 화면이 최근 순으로 읽는다.
-- 쓰기는 service_role(Edge Function)만, 읽기는 앱(anon/authenticated)도 가능
-- — 내용은 일정 화면에 이미 보이는 현장·입력자·날짜와 같다.

create table if not exists public.schedule_notification_log (
  id uuid primary key default gen_random_uuid(),
  branch text not null check (branch in ('general', 'daegu')),
  action text not null,
  site text,
  title text not null,
  body text,
  actor_name text,
  schedule_id text,
  start_date text,
  end_date text,
  -- 수정 때 바뀐 항목 (`현장: A → B` 문자열 배열). 등록·삭제는 빈 배열.
  changes jsonb not null default '[]'::jsonb,
  created_at timestamptz not null default now()
);

comment on table public.schedule_notification_log is
  '본사일반(general)·대구지사(daegu) 일정 등록·수정·삭제 알림 내역. Edge Function 이 기록.';

create index if not exists schedule_notification_log_branch_created_idx
  on public.schedule_notification_log (branch, created_at desc);

alter table public.schedule_notification_log enable row level security;

revoke all on table public.schedule_notification_log from public, anon, authenticated;
grant select on table public.schedule_notification_log to anon, authenticated;
grant all on table public.schedule_notification_log to service_role;

drop policy if exists schedule_notification_log_read on public.schedule_notification_log;
create policy schedule_notification_log_read
  on public.schedule_notification_log
  for select
  to anon, authenticated
  using (true);
