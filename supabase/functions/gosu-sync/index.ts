// 앱의 「고수에서 새로고침」. 동기화 토큰을 앱에 넣지 않으려고 서버에서 coad-gosu-followup 을 부른다.
//
// POST { userId }
// 응답: { ok: true, statusChanges }
//
// 비밀값: GOSU_SYNC_TOKEN (supabase secrets set GOSU_SYNC_TOKEN=...)
//   같은 토큰을 DB 크론(gosu-site-sync)은 Vault 의 gosu_sync_token 에서 읽는다. 바꿀 때 같이 바꾼다.
// 선택: GOSU_FOLLOWUP_URL
import { isActiveUser } from '../_shared/active_user.ts'

const DEFAULT_URL = 'https://coad-gosu-followup.vercel.app'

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
  if (!userId) return json({ ok: false, error: '로그인 정보가 없습니다.' }, 401)

  const token = (Deno.env.get('GOSU_SYNC_TOKEN') ?? '').trim()
  if (!token) return json({ ok: false, error: '고수 동기화 토큰이 설정되지 않았습니다.' }, 503)

  try {
    if (!(await isActiveUser(userId))) {
      return json({ ok: false, error: '사용할 수 없는 계정입니다.' }, 403)
    }
  } catch (e) {
    console.error('user check failed', e)
    return json({ ok: false, error: '계정 확인에 실패했습니다.' }, 500)
  }

  const base = ((Deno.env.get('GOSU_FOLLOWUP_URL') ?? '').trim() || DEFAULT_URL).replace(/\/+$/, '')
  try {
    const res = await fetch(`${base}/api/sync`, {
      method: 'POST',
      headers: { 'x-sync-token': token },
      signal: AbortSignal.timeout(75_000),
    })
    const data = await res.json().catch(() => null)
    if (res.ok && data?.ok === true) {
      return json({ ok: true, statusChanges: Number(data.statusChanges) || 0 })
    }
    console.error('gosu sync error', res.status)
    const error = res.status === 401
      ? '고수 새로고침 권한이 없습니다. 관리자에게 알려 주세요. (401)'
      : `고수에서 가져오지 못했습니다. 잠시 후 다시 시도해 주세요. (${res.status})`
    return json({ ok: false, error }, 502)
  } catch (e) {
    console.error('gosu sync failed', e)
    const timedOut = e instanceof DOMException && e.name === 'TimeoutError'
    return json({
      ok: false,
      error: timedOut
        ? '고수 동기화가 오래 걸려 중단했습니다. 잠시 후 다시 시도해 주세요.'
        : '고수에서 가져오지 못했습니다. 잠시 후 다시 시도해 주세요.',
    }, timedOut ? 504 : 502)
  }
})
