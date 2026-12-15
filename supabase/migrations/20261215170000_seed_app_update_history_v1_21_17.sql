-- v1.21.17: 업무 결정대기 목록·상태 변경 (제안: 김경덕 이사)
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
  '1.21.17',
  '김경덕 이사',
  jsonb_build_array(
    jsonb_build_object(
      'note',
      '지시한 사람의 결정을 기다리는 업무를 「결정대기」 목록에 따로 모았습니다. 할 일 건수에는 들어가지 않습니다',
      'proposer',
      '김경덕 이사'
    ),
    jsonb_build_object(
      'note',
      '업무 상세에서 「결정대기」로 바꿀 수 있고, 시작·보류·완료로 다시 바꾸거나 실행 취소할 수 있습니다',
      'proposer',
      '김경덕 이사'
    )
  ),
  now(),
  true
where not exists (
  select 1
  from public.app_update_history
  where version = '1.21.17'
);
