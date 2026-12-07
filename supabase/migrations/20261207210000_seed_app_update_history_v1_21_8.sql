-- v1.21.8: 자동문의고수 전체 점검 — 숫자·저장 오류 수정, 달력·목록·상세 사용성 개선 (제안: 김경덕 이사)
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
  '1.21.8',
  '김경덕 이사',
  jsonb_build_array(
    jsonb_build_object(
      'note',
      '자동문의고수 전화 접수 상세 아래에 「전화」「팔로업 입력」 버튼이 고정되고, 목록에서도 전화 아이콘으로 바로 걸 수 있습니다. 적던 내용이 있으면 나가기 전에 한 번 묻습니다',
      'proposer',
      '김경덕 이사'
    ),
    jsonb_build_object(
      'note',
      '자동문의고수 달력에 「오늘 일정」(전화 팔로업 + 홈페이지 문의)과 색 설명이 생겼고, 날짜를 누르면 그날 일정을 한 번에 보여 줍니다. 「이번주」 버튼과 넘길 때 일정이 비어 보이던 문제를 고쳤습니다',
      'proposer',
      '김경덕 이사'
    ),
    jsonb_build_object(
      'note',
      '금일 접수 등 목록에서 「담당 미배정 보기」「전체 보기」로 바로 넘어가고, 전화 접수 카드에도 다음 팔로업 날짜가 보입니다. 홈의 숫자와 오늘 조치가 돌아올 때마다 함께 갱신됩니다',
      'proposer',
      '김경덕 이사'
    ),
    jsonb_build_object(
      'note',
      '지난 날짜가 팔로업 예정일로 다시 저장되던 것, 홈페이지 문의 통화 차수가 잘못 저장되던 것, 방문 시간이 00:00으로 저장되던 것을 고쳤습니다. 로그아웃하면 홈페이지 문의 일정 알림도 꺼집니다',
      'proposer',
      '김경덕 이사'
    )
  ),
  now(),
  true
where not exists (
  select 1
  from public.app_update_history
  where version = '1.21.8'
);
