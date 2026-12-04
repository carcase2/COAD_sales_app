-- v1.21.5 빌드 233: 기능 변경 없는 재배포 (iOS·Android). 업데이트 내역은 버전별 한 줄이라 v1.21.5 항목에 한 줄 덧붙인다.
-- 이미 덧붙였으면 다시 넣지 않는다.

update public.app_update_history
set release_notes = release_notes || jsonb_build_array(
  jsonb_build_object(
    'note',
    '빌드 233: 기능은 그대로이고, 음성 입력에 쓰는 iOS 패키지 설정을 정리해 다시 배포했습니다',
    'proposer',
    '김경덕 이사'
  )
)
where version = '1.21.5'
  and not release_notes::text like '%빌드 233%';
