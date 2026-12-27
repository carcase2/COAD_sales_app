// 카카오 주소·장소 검색 중계. 카카오 REST 키를 앱에 넣지 않으려고 서버에서 부른다.
//
// POST { userId, type: 'keyword' | 'address', query, page? }
// 응답: { ok: true, documents: [...] }  — documents 는 카카오 응답 그대로
//
// 비밀값: KAKAO_REST_API_KEY (supabase secrets set KAKAO_REST_API_KEY=...)
import { isActiveUser } from '../_shared/active_user.ts'

const PATHS: Record<string, string> = {
  keyword: '/v2/local/search/keyword.json',
  address: '/v2/local/search/address.json',
}
const MAX_QUERY_LENGTH = 100
const MAX_PAGE = 3

function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { 'Content-Type': 'application/json' },
  })
}

Deno.serve(async (req) => {
  if (req.method !== 'POST') return json({ ok: false, error: 'POST 만 받습니다.' }, 405)

  let body: Record<string, unknown>
  try {
    body = await req.json()
  } catch {
    return json({ ok: false, error: '요청 형식이 잘못됐습니다.' }, 400)
  }

  const userId = (body?.userId ?? '').toString().trim()
  const type = (body?.type ?? '').toString()
  const query = (body?.query ?? '').toString().trim().slice(0, MAX_QUERY_LENGTH)
  const page = Number(body?.page ?? 1)
  if (!userId) return json({ ok: false, error: '로그인 정보가 없습니다.' }, 401)
  if (!Object.hasOwn(PATHS, type)) {
    return json({ ok: false, error: '검색 종류가 잘못됐습니다.' }, 400)
  }
  if (!query) return json({ ok: false, error: '검색어가 비어 있습니다.' }, 400)
  if (!Number.isInteger(page) || page < 1 || page > MAX_PAGE) {
    return json({ ok: false, error: '쪽 번호가 잘못됐습니다.' }, 400)
  }

  const key = (Deno.env.get('KAKAO_REST_API_KEY') ?? '').trim()
  if (!key) return json({ ok: false, error: '주소 검색 키가 설정되지 않았습니다.' }, 503)

  try {
    if (!(await isActiveUser(userId))) {
      return json({ ok: false, error: '사용할 수 없는 계정입니다.' }, 403)
    }
  } catch (e) {
    console.error('user check failed', e)
    return json({ ok: false, error: '계정 확인에 실패했습니다.' }, 500)
  }

  const url = new URL(PATHS[type], 'https://dapi.kakao.com')
  url.searchParams.set('query', query)
  url.searchParams.set('size', '15')
  url.searchParams.set('page', String(page))
  try {
    const res = await fetch(url, {
      headers: { Authorization: `KakaoAK ${key}` },
      signal: AbortSignal.timeout(10_000),
    })
    if (!res.ok) {
      console.error('kakao error', res.status)
      await res.body?.cancel()
      // 카카오가 못 알아듣는 검색어는 오류가 아니라 결과 없음으로 본다.
      if (res.status === 400) return json({ ok: true, documents: [] })
      const error = res.status === 401 || res.status === 403
        ? '카카오 주소 검색 키가 거부되었습니다.'
        : '주소 검색에 실패했습니다.'
      return json({ ok: false, error }, 502)
    }
    const data = await res.json()
    return json({ ok: true, documents: Array.isArray(data?.documents) ? data.documents : [] })
  } catch (e) {
    console.error('kakao failed', e)
    return json({ ok: false, error: '주소 검색에 실패했습니다.' }, 502)
  }
})
