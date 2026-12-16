-- v1.21.18: AI 비서 입력칸이 안드로이드 하단 버튼에 가려지는 문제 수정 (제안: 김경덕 이사)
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
  '1.21.18',
  '김경덕 이사',
  jsonb_build_array(
    jsonb_build_object(
      'note',
      'AI 비서의 입력칸과 마이크 버튼이 안드로이드 하단 버튼(◁ ○ ▢)에 가려지던 문제를 고쳤습니다',
      'proposer',
      '김경덕 이사'
    )
  ),
  now(),
  true
where not exists (
  select 1
  from public.app_update_history
  where version = '1.21.18'
);
