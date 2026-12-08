-- v1.21.9: 자동문의고수 팔로업 저장·삭제 안정화, 삭제 권한, 목록 1000건 한도 대응 (제안: 김경덕 이사)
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
  '1.21.9',
  '김경덕 이사',
  jsonb_build_array(
    jsonb_build_object(
      'note',
      '자동문의고수 팔로업 저장이 중간에 끊겨도 같은 기록이 두 번 들어가지 않고, 두 사람이 동시에 저장해도 차수가 겹치지 않습니다',
      'proposer',
      '김경덕 이사'
    ),
    jsonb_build_object(
      'note',
      '자동문의고수 전화 접수 삭제는 관리자·접수한 사람·담당자만 할 수 있습니다',
      'proposer',
      '김경덕 이사'
    ),
    jsonb_build_object(
      'note',
      '건수가 많을 때 자동문의고수 목록·달력에서 일부가 빠져 보이던 것을 고쳤습니다',
      'proposer',
      '김경덕 이사'
    )
  ),
  now(),
  true
where not exists (
  select 1
  from public.app_update_history
  where version = '1.21.9'
);
