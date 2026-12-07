-- v1.21.7: 자동문의고수 금일 목록에 홈페이지 문의 합치기·필터 정리, 업무 달력 칸 넘침 수정 (제안: 김경덕 이사)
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
  '1.21.7',
  '김경덕 이사',
  jsonb_build_array(
    jsonb_build_object(
      'note',
      '홈 오늘 조치에 홈페이지 문의의 오늘 방문·실측·설치·통화 일정이 함께 보입니다',
      'proposer',
      '김경덕 이사'
    ),
    jsonb_build_object(
      'note',
      '자동문의고수 금일 접수·금일 업데이트·팔로업중·금일 팔로우가 모두 전화 접수와 홈페이지 문의를 한 목록으로 보여 줍니다. 출처·상태·세부 필터와 검색으로 좁혀 볼 수 있습니다',
      'proposer',
      '김경덕 이사'
    ),
    jsonb_build_object(
      'note',
      '업무 달력의 날짜 칸이 넘쳐 화면이 깨지던 것을 고쳤습니다',
      'proposer',
      '김경덕 이사'
    )
  ),
  now(),
  true
where not exists (
  select 1
  from public.app_update_history
  where version = '1.21.7'
);
