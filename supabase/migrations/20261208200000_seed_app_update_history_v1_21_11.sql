-- v1.21.11: 자동문의고수 홈 오늘 조치 — 이미 처리된 홈페이지 문의가 「지난 통화」로 남던 것 수정 (제안: 김경덕 이사)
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
  '1.21.11',
  '김경덕 이사',
  jsonb_build_array(
    jsonb_build_object(
      'note',
      '자동문의고수 홈 「오늘 조치」와 달력에서, 방문·계약까지 이미 진행된 홈페이지 문의가 예전에 적은 통화 예정일 때문에 「지난 통화」로 계속 남던 것을 고쳤습니다. 아직 접수중이라 통화가 남은 건만 보입니다',
      'proposer',
      '김경덕 이사'
    )
  ),
  now(),
  true
where not exists (
  select 1
  from public.app_update_history
  where version = '1.21.11'
);
