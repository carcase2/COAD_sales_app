-- v1.21.6: 홈페이지 문의(고수) 진행 단계·일정 알림, 자동문의고수 달력에 홈페이지 문의 일정 (제안: 김경덕 이사)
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
  '1.21.6',
  '김경덕 이사',
  jsonb_build_array(
    jsonb_build_object(
      'note',
      '홈페이지 문의(고수)에 진행 단계 ①~⑪ 이 보이고, 목록 「진행」 탭에서 단계·멈춘 건으로 걸러 볼 수 있습니다. 상세에서 방문 결과와 견적·계약금 확인 통화를 기록합니다',
      'proposer',
      '김경덕 이사'
    ),
    jsonb_build_object(
      'note',
      '내 담당 홈페이지 문의의 방문·정밀실측·설치 전날·당일, 확인 통화 예정일에 알림이 옵니다 (설정에서 켜고 끄기)',
      'proposer',
      '김경덕 이사'
    ),
    jsonb_build_object(
      'note',
      '자동문의고수 달력에 전화 접수 팔로업과 함께 홈페이지 문의의 방문·실측·설치·임시 시공·통화 예정일이 보입니다. 날짜를 누르면 한 번에 모아 보여 줍니다',
      'proposer',
      '김경덕 이사'
    ),
    jsonb_build_object(
      'note',
      '화면이 좁은 폰에서 달력의 「오늘 팔로업」·주 날짜·오늘 칸 글자가 잘리던 것을 고쳤습니다',
      'proposer',
      '김경덕 이사'
    )
  ),
  now(),
  true
where not exists (
  select 1
  from public.app_update_history
  where version = '1.21.6'
);
