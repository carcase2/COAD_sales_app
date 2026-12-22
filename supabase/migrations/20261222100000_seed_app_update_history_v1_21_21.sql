-- v1.21.21: 세금계산서 잔여분 발급요청이 대기 목록에 나오도록 수정 (제안: 김경덕 이사)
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
  '1.21.21',
  '김경덕 이사',
  jsonb_build_array(
    jsonb_build_object(
      'note',
      '일부 발급된 세금계산서의 남은 금액을 요청하면 발급대기 목록과 배지에 바로 나옵니다',
      'proposer',
      '김경덕 이사'
    ),
    jsonb_build_object(
      'note',
      '잔여 %에서 이미 요청한 몫을 빼고 보여주며, 남은 비율보다 많이 요청하거나 같은 금액을 두 번 요청할 수 없습니다',
      'proposer',
      '김경덕 이사'
    )
  ),
  now(),
  true
where not exists (
  select 1
  from public.app_update_history
  where version = '1.21.21'
);
