-- v1.21.12: 자동문의고수 홈 오늘 조치 — 내 담당/전체 전환 (제안: 김경덕 이사)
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
  '1.21.12',
  '김경덕 이사',
  jsonb_build_array(
    jsonb_build_object(
      'note',
      '자동문의고수 홈 「오늘 조치」 오른쪽의 「내 담당 · 전체」를 눌러 내 담당 건만 보거나 전체를 볼 수 있습니다. 고른 쪽은 다음에도 그대로 열립니다',
      'proposer',
      '김경덕 이사'
    ),
    jsonb_build_object(
      'note',
      '「전체」로 볼 때는 다른 담당자 건에 담당자 이름이 함께 보입니다',
      'proposer',
      '김경덕 이사'
    )
  ),
  now(),
  true
where not exists (
  select 1
  from public.app_update_history
  where version = '1.21.12'
);
