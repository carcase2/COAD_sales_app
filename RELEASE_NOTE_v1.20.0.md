# 출시명

**COAD DOOR v1.20.0 — 사업자등록증 보관함·계약서 첨부 수정·사진 저장소 이전**

## 출시 노트

### Play Console / TestFlight용 (복사용)

**출시명**  
`v1.20.0 사업자등록증 보관함`

**출시노트**  
```
• 명함 수첩에 「사업자등록증」 탭이 생겼습니다. 사진·PDF를 올리면 상호·사업자번호·대표자·주소를 자동으로 읽어 저장합니다
• 계약서 작성 요청에 첨부한 사업자등록증도 보관함에 자동으로 쌓입니다
• 계약서 작성 요청 때 오류가 뜨고 첨부가 빠지던 문제를 고쳤습니다
• 개인 발주자는 사업자등록증·명함 없이도 계약서를 요청할 수 있습니다
• 사진·첨부를 새 저장소(Cloudflare)로 올립니다
• 버전 1.20.0 / 빌드 225
```

### 변경 요약
- **사업자등록증 보관함**: 명함 수첩 [명함 | 사업자등록증] 탭. 등록 시 인트라넷 recognize(Claude)로 인식해 `business_licenses` 에 저장, 같은 사업자번호는 한 장. 목록·검색·상세·고치기·나만 보기 (v1.19.0, #14)
- **계약서 첨부**: 인트라넷의 prepare → 저장소 PUT → commit 방식으로 바꿔 404 로 첨부가 빠지던 문제 수정 (v1.19.0, #14)
- **사진 저장소**: 앱 `.env` 의 B2 비밀 키로 직접 올리던 것을 인트라넷 `/api/storage/media/presign` 이 내준 주소로 올림 → R2 `coad` 버킷. `minio` 제거 (v1.20.0, #15·#16)
- **제안**: 김경덕 이사

### 배포 시 함께 필요
- 인트라넷 v9.11.0 이상 배포 (이미 배포됨 — `/api/storage/media/presign`)
- Android: `scripts/upload_android_play.sh --notes-file …` (내부 테스트)
- iOS: `scripts/upload_ios_testflight.sh`
- Supabase: 스토어 반영 뒤 `20261203130000_seed_app_update_history_v1_20_0.sql` 적용, `app_update_policy.latest_version` = 1.20.0
- 옛 앱은 B2 로 올리므로 강제 업데이트 뒤 `scripts/media-migrate-b2-to-r2.mjs copy` → `rewrite-db --apply` (COAD_home)

### 버전 정보
- 버전: **1.20.0** / versionCode **225**
