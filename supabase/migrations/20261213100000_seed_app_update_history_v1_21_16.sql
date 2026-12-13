-- v1.21.16: 사업자등록증 보관함에 사업자번호만으로 등록 (제안: 김경덕 이사)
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
  '1.21.16',
  '김경덕 이사',
  jsonb_build_array(
    jsonb_build_object(
      'note',
      '사업자등록증 파일이 없어도 「사업자번호로 등록」으로 번호만 넣으면 보관함에 저장되고 국세청 영업중·휴업·폐업을 바로 조회합니다',
      'proposer',
      '김경덕 이사'
    ),
    jsonb_build_object(
      'note',
      '사업자번호 검증번호로 잘못 입력한 번호를 걸러 내고, 이미 있는 번호면 그 등록증을 열어 줍니다',
      'proposer',
      '김경덕 이사'
    )
  ),
  now(),
  true
where not exists (
  select 1
  from public.app_update_history
  where version = '1.21.16'
);
