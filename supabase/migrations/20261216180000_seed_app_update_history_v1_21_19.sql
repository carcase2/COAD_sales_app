-- v1.21.19: 휴대폰 홈 화면 위젯 「내 담당 현장」 (제안: 김경덕 이사)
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
  '1.21.19',
  '김경덕 이사',
  jsonb_build_array(
    jsonb_build_object(
      'note',
      '휴대폰 홈 화면 위젯을 추가했습니다 — 내 담당 진행 중 현장·처리할 미통화·금일 팔로우·금일 접수를 크게 보고, 숫자를 누르면 그 목록이 바로 열립니다',
      'proposer',
      '김경덕 이사'
    )
  ),
  now(),
  true
where not exists (
  select 1
  from public.app_update_history
  where version = '1.21.19'
);
