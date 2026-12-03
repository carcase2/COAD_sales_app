-- v1.20.0: 사업자등록증 보관함·계약서 첨부 수정·사진 저장소 이전 (제안: 김경덕 이사)

insert into public.app_update_history (version, proposer, release_notes, created_at, is_visible)
select '1.20.0', '김경덕 이사', jsonb_build_array(
    jsonb_build_object('note', '명함 수첩에 「사업자등록증」 탭이 생겼습니다. 사진·PDF를 올리면 상호·사업자번호·대표자·주소를 자동으로 읽어 저장합니다', 'proposer', '김경덕 이사'),
    jsonb_build_object('note', '계약서 작성 요청에 첨부한 사업자등록증도 보관함에 자동으로 쌓입니다', 'proposer', '김경덕 이사'),
    jsonb_build_object('note', '계약서 작성 요청 때 오류가 뜨고 첨부가 빠지던 문제를 고쳤습니다', 'proposer', '김경덕 이사'),
    jsonb_build_object('note', '개인 발주자는 사업자등록증·명함 없이도 계약서를 요청할 수 있습니다', 'proposer', '김경덕 이사'),
    jsonb_build_object('note', '사진·첨부를 새 저장소(Cloudflare)로 올립니다', 'proposer', '김경덕 이사')
  ), now(), true
where not exists (select 1 from public.app_update_history where version = '1.20.0');

update public.app_update_history
set proposer = '김경덕 이사', release_notes = jsonb_build_array(
    jsonb_build_object('note', '명함 수첩에 「사업자등록증」 탭이 생겼습니다. 사진·PDF를 올리면 상호·사업자번호·대표자·주소를 자동으로 읽어 저장합니다', 'proposer', '김경덕 이사'),
    jsonb_build_object('note', '계약서 작성 요청에 첨부한 사업자등록증도 보관함에 자동으로 쌓입니다', 'proposer', '김경덕 이사'),
    jsonb_build_object('note', '계약서 작성 요청 때 오류가 뜨고 첨부가 빠지던 문제를 고쳤습니다', 'proposer', '김경덕 이사'),
    jsonb_build_object('note', '개인 발주자는 사업자등록증·명함 없이도 계약서를 요청할 수 있습니다', 'proposer', '김경덕 이사'),
    jsonb_build_object('note', '사진·첨부를 새 저장소(Cloudflare)로 올립니다', 'proposer', '김경덕 이사')
  )
where version = '1.20.0';

update public.app_update_policy
set latest_version = '1.20.0', updated_at = now()
where is_active = true;
