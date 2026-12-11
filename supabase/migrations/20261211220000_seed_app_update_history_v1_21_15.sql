-- v1.21.15: 사업자등록증 보관함 국세청 휴·폐업 자동 조회 (제안: 김경덕 이사)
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
  '1.21.15',
  '김경덕 이사',
  jsonb_build_array(
    jsonb_build_object(
      'note',
      '사업자등록증을 올리거나 사업자번호를 넣으면 국세청에서 영업중·휴업·폐업을 자동으로 확인해 저장합니다 (매주 월요일 전체 다시 확인)',
      'proposer',
      '김경덕 이사'
    ),
    jsonb_build_object(
      'note',
      '보관함 목록에 상태 배지와 「휴·폐업」 필터가 생겼고, 상세에서 [다시 조회]할 수 있습니다',
      'proposer',
      '김경덕 이사'
    ),
    jsonb_build_object(
      'note',
      '계약서 요청에서 휴업·폐업 업체를 고르면 한 번 더 확인합니다',
      'proposer',
      '김경덕 이사'
    )
  ),
  now(),
  true
where not exists (
  select 1
  from public.app_update_history
  where version = '1.21.15'
);
