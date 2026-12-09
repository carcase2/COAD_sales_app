-- v1.21.13: 본사일반·대구지사 일정 알림 내역(변경 이력) · 속도·검색 개선 (제안: 김경덕 이사)
-- app_update_policy.latest_version 은 건드리지 않는다: 아직 내부 테스트 트랙·TestFlight 에만 있어
-- 올리면 스토어에서 받을 수 없는 버전으로 업데이트를 안내하게 된다. 정식 출시 때 올린다.

insert into public.app_update_history (
  version,
  proposer,
  release_notes,
  created_at,
  is_visible
)
select
  '1.21.13',
  '김경덕 이사',
  jsonb_build_array(
    jsonb_build_object(
      'note',
      '본사일반·대구지사 일정 화면 위 🔔 「알림 내역」에서 누가 언제 일정을 등록·수정·삭제했는지 볼 수 있습니다',
      'proposer',
      '김경덕 이사'
    ),
    jsonb_build_object(
      'note',
      '일정을 수정하면 현장·기간·모델·외주 등 바뀐 항목이 「전 → 후」로 함께 남습니다',
      'proposer',
      '김경덕 이사'
    ),
    jsonb_build_object(
      'note',
      'A/S 접수·FAQ·견적·단가 검색창에 지우기(X) 버튼이 생겼고, 키보드를 열 때와 버튼을 누를 때 더 부드러워졌습니다',
      'proposer',
      '김경덕 이사'
    )
  ),
  now(),
  true
where not exists (
  select 1
  from public.app_update_history
  where version = '1.21.13'
);
