-- v1.21.5: 홈 AI 비서 버튼 (제안: 김경덕 이사)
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
  '1.21.5',
  '김경덕 이사',
  jsonb_build_array(
    jsonb_build_object(
      'note',
      '홈 오른쪽 아래 AI 버튼(메뉴 「AI 비서」)을 누르고 말하거나 글로 물으면 미통화·팔로우·접수·명함·자동문의고수·A/S 를 찾아 보여 줍니다. 결과를 누르면 그 화면으로 바로 갑니다',
      'proposer',
      '김경덕 이사'
    ),
    jsonb_build_object(
      'note',
      '「○○ 현장 체크시트 찾아줘」처럼 체크시트·사업자등록증·계약서 요청·세금계산서/이행증권 발급요청도 찾을 수 있습니다',
      'proposer',
      '김경덕 이사'
    )
  ),
  now(),
  true
where not exists (
  select 1
  from public.app_update_history
  where version = '1.21.5'
);
