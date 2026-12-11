-- v1.21.14: 고수 홈페이지 문의 접수취소 반영 · 고수 데이터 구조 정리 (제안: 김경덕 이사)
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
  '1.21.14',
  '김경덕 이사',
  jsonb_build_array(
    jsonb_build_object(
      'note',
      '고수 홈페이지 문의를 통화 후 취소하고 고수 사이트에서 정리한 건이 「접수중」으로 남지 않고 접수취소로 바뀝니다',
      'proposer',
      '김경덕 이사'
    ),
    jsonb_build_object(
      'note',
      '고수 홈페이지 문의 데이터를 새 구조로 읽어 웹(고수 팔로업)과 같은 자료를 봅니다',
      'proposer',
      '김경덕 이사'
    )
  ),
  now(),
  true
where not exists (
  select 1
  from public.app_update_history
  where version = '1.21.14'
);
