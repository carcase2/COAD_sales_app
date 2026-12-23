-- v1.21.22: 앱 전체 검토 — 화면·속도·오류 안내 개선 (제안: 김경덕 이사)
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
  '1.21.22',
  '김경덕 이사',
  jsonb_build_array(
    jsonb_build_object(
      'note',
      '홈 탭과 화면 제목이 더 또렷하게 보이고, 작은 버튼을 누르기 쉽게 키웠습니다',
      'proposer',
      '김경덕 이사'
    ),
    jsonb_build_object(
      'note',
      '영업 상세를 보고 돌아와도 목록이 보던 자리에 그대로 있습니다',
      'proposer',
      '김경덕 이사'
    ),
    jsonb_build_object(
      'note',
      '일정 달력에서 두 달보다 오래된 일정도 보이고, 일정을 수정해도 외주 업체·비용이 지워지지 않습니다',
      'proposer',
      '김경덕 이사'
    ),
    jsonb_build_object(
      'note',
      '불러오지 못했을 때 빈 화면 대신 안내와 다시 시도 버튼이 나옵니다',
      'proposer',
      '김경덕 이사'
    )
  ),
  now(),
  true
where not exists (
  select 1
  from public.app_update_history
  where version = '1.21.22'
);
