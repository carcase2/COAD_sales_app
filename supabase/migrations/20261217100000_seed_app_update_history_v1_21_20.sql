-- v1.21.20: 홈페이지 문의(고수) 「입찰」 탭 · 입찰 단계 통화 기록 (제안: 김경덕 이사)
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
  '1.21.20',
  '김경덕 이사',
  jsonb_build_array(
    jsonb_build_object(
      'note',
      '홈페이지 문의에 「입찰」 탭이 생겼습니다. 입찰진행중·견적 도착·입찰실패(최근 30일) 건을 모아 보고, 확인할 날이 된 건이 맨 위에 옵니다',
      'proposer',
      '김경덕 이사'
    ),
    jsonb_build_object(
      'note',
      '입찰진행중에는 「입찰 안내」, 입찰실패에는 「입찰실패 재연락」 통화 결과와 다음 확인일을 기록할 수 있습니다',
      'proposer',
      '김경덕 이사'
    )
  ),
  now(),
  true
where not exists (
  select 1
  from public.app_update_history
  where version = '1.21.20'
);
