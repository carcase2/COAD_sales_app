-- v1.21.23: 앱 전체 재검토 — 데이터 유실·중복 저장, 오류 안내, 속도 개선 (제안: 김경덕 이사)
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
  '1.21.23',
  '김경덕 이사',
  jsonb_build_array(
    jsonb_build_object(
      'note',
      '오프라인에서 등록한 접수나 상담이 두 번 올라가지 않고, 접수를 수정해도 담당자와 진행 상태가 바뀌지 않습니다',
      'proposer',
      '김경덕 이사'
    ),
    jsonb_build_object(
      'note',
      '처리할 미통화가 목록에서 빠지지 않고, 날이 바뀌면 홈이 오늘 날짜로 넘어갑니다',
      'proposer',
      '김경덕 이사'
    ),
    jsonb_build_object(
      'note',
      '홈과 현장 기록에서 쓴 A/S 견적서도 저장되고, 저장하지 못하면 바로 알려 줍니다',
      'proposer',
      '김경덕 이사'
    ),
    jsonb_build_object(
      'note',
      '셔터 견적에서 일부 규격의 단가가 빠지지 않고, 메일 다시 보내기가 됩니다',
      'proposer',
      '김경덕 이사'
    ),
    jsonb_build_object(
      'note',
      '이미 저장된 발급요청·일정·접수가 실패로 나와 두 번 등록되던 문제를 고쳤습니다',
      'proposer',
      '김경덕 이사'
    ),
    jsonb_build_object(
      'note',
      '로그아웃하면 이전 사용자의 알림이 그 휴대폰으로 오지 않습니다',
      'proposer',
      '김경덕 이사'
    )
  ),
  now(),
  true
where not exists (
  select 1
  from public.app_update_history
  where version = '1.21.23'
);
