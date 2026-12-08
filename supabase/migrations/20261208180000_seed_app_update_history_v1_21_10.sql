-- v1.21.10: 계약서 작성 화면 — 미리보기·요청하기 하단 고정, 구역 바로 가기, 빠른 입력, 미리보기 글자 수정 (제안: 김경덕 이사)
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
  '1.21.10',
  '김경덕 이사',
  jsonb_build_array(
    jsonb_build_object(
      'note',
      '계약서 작성 화면 아래에 「미리보기」와 「요청하기」가 늘 붙어 있어, 쓰는 도중 언제든 계약서 모양을 확인하고 바로 요청할 수 있습니다',
      'proposer',
      '김경덕 이사'
    ),
    jsonb_build_object(
      'note',
      '계약서 작성 화면 위의 구역 칸(첨부 서류·발주자·공사 내용·대금·보증·발송)을 누르면 그 자리로 바로 갑니다. 기성금 지급시기·무상보증기간은 자주 쓰는 문구를 눌러 넣을 수 있습니다',
      'proposer',
      '김경덕 이사'
    ),
    jsonb_build_object(
      'note',
      '계약서 미리보기에서 쪽을 누르면 크게 띄워 두 손가락으로 키워 볼 수 있습니다. 미리보기 글자에 노란 밑줄이 보이던 것을 고쳤습니다',
      'proposer',
      '김경덕 이사'
    )
  ),
  now(),
  true
where not exists (
  select 1
  from public.app_update_history
  where version = '1.21.10'
);
