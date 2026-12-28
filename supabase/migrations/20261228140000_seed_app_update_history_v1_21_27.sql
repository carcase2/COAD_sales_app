-- v1.21.27: 고수 접수 1차 팔로업 예정일, 인트라넷 최근 기능 맞추기 (제안: 김경덕 이사)
-- app_update_policy.latest_version 은 건드리지 않는다: 정식 출시 때 올린다.

insert into public.app_update_history (
  version,
  proposer,
  release_notes,
  created_at,
  is_visible
)
select
  '1.21.27',
  '김경덕 이사',
  jsonb_build_array(
    jsonb_build_object(
      'note',
      '자동문의고수 접수에서 「1차 팔로업 예정일」을 바로 적습니다 (필수, 「간단 문의」를 켜면 비워도 됩니다)',
      'proposer',
      '김경덕 이사'
    ),
    jsonb_build_object(
      'note',
      '영남지사(예전 대구지사) 지사장·센터장이 지사 일정을 볼 수 있습니다',
      'proposer',
      '김경덕 이사'
    ),
    jsonb_build_object(
      'note',
      '세금계산서 발급요청에서 일부만 요청한 건은 이번 요청 금액이 보입니다',
      'proposer',
      '김경덕 이사'
    ),
    jsonb_build_object(
      'note',
      '셔터 견적 기술 사양에 일반·단열 부품 비교표와 선정 기준표를 넣었습니다',
      'proposer',
      '김경덕 이사'
    ),
    jsonb_build_object(
      'note',
      '명함·사업자등록증을 「주식회사」「(주)」 표기와 상관없이 찾습니다',
      'proposer',
      '김경덕 이사'
    ),
    jsonb_build_object(
      'note',
      '사용 중지된 계정은 앱을 다시 열 때 로그아웃됩니다',
      'proposer',
      '김경덕 이사'
    )
  ),
  now(),
  true
where not exists (
  select 1
  from public.app_update_history
  where version = '1.21.27'
);
