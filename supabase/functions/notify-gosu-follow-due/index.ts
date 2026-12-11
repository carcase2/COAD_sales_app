// 자동문의고수 팔로업 예정일 아침 알림.
// pg_cron 이 매일 09·12·15·18·19시(KST)에 부른다. 처리(종료·재예약)한 건은 다음 회차부터 빠진다. 오늘이 `next_scheduled_date` 인 미종료 건과
// 예정일이 지났는데 아직 처리하지 않은 건(최근 60일)을 담당자(assigned_to)별로 묶어
// 그 사람에게만 보낸다. 지난 건만 있는 사람은 주말에는 알리지 않는다. 담당자가 없거나 계정과 이름이
// 맞지 않는 건은 자동문의고수 부서 전원에게 보낸다. 관리자는 담당자가 아니어도 모든 건을 받는다.
import { serve } from 'https://deno.land/std@0.177.0/http/server.ts'
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2'
import { GoogleAuth } from 'https://esm.sh/google-auth-library@9'

const GOSU_GROUP = '자동문의고수'
const ADMIN_GROUP = '관리자'
const CLOSED = '종료'

type GroupRow = { name?: string | null; permissions?: unknown }
type GroupEmbed = GroupRow | GroupRow[] | null

type PushUser = {
  id: string
  name: string
  role?: string | null
  fcm_token?: string | null
  is_active?: boolean | null
  group_id?: string | null
  groups?: GroupEmbed
}

type DueCall = {
  id: string
  customer_name: string | null
  customer_phone: string | null
  assigned_to: string | null
  call_stage: number | null
  next_scheduled_date: string | null
  follow_up: string | null
}

function errorMessage(error: unknown): string {
  if (error instanceof Error) return error.message
  try {
    return JSON.stringify(error)
  } catch {
    return String(error)
  }
}

function todayKstYmd(): string {
  return new Intl.DateTimeFormat('en-CA', {
    timeZone: 'Asia/Seoul',
    year: 'numeric',
    month: '2-digit',
    day: '2-digit',
  }).format(new Date())
}

function kstHour(): number {
  const raw = new Intl.DateTimeFormat('en-US', {
    timeZone: 'Asia/Seoul',
    hour: 'numeric',
    hour12: false,
  }).format(new Date())
  const n = Number(raw) % 24
  return Number.isFinite(n) ? n : 0
}

function addDays(ymd: string, delta: number): string {
  const d = new Date(`${ymd}T00:00:00Z`)
  d.setUTCDate(d.getUTCDate() + delta)
  return d.toISOString().slice(0, 10)
}

function ymdOf(raw: unknown): string {
  const s = (raw ?? '').toString().trim()
  return s.length >= 10 ? s.slice(0, 10) : s
}

/** 앱 `parseGosuAssignees` 와 같은 구분자. */
function parseAssignees(value: unknown): string[] {
  const seen = new Set<string>()
  for (const part of (value ?? '').toString().split(/[,/·、，]/)) {
    const name = part.trim()
    if (name) seen.add(name)
  }
  return Array.from(seen)
}

function groupOf(u: PushUser): GroupRow | null {
  const g = u.groups
  return (Array.isArray(g) ? g[0] : g) ?? null
}

function groupNameOf(u: PushUser): string {
  return (groupOf(u)?.name ?? '').toString().trim()
}

/** notify-gosu-reception 과 같은 관리자 판별: role / 관리자 그룹 / 그룹 권한 all·admin. */
function isAdminUser(u: PushUser): boolean {
  const role = (u.role ?? '').toString().trim().toLowerCase()
  const raw = groupOf(u)?.permissions
  const perms = Array.isArray(raw)
    ? raw.map((p) => p.toString().trim().toLowerCase())
    : []
  return (
    role === 'admin' ||
    groupNameOf(u) === ADMIN_GROUP ||
    perms.includes('all') ||
    perms.includes('admin')
  )
}

function displayName(c: DueCall): string {
  const n = (c.customer_name ?? '').trim()
  return n || '상호없음'
}

function nameList(list: DueCall[]): string {
  const names = list.slice(0, 3).map(displayName).join(', ')
  return list.length > 3 ? `${names} 외 ${list.length - 3}건` : names
}

function daysBetween(fromYmd: string, toYmd: string): number {
  const a = Date.parse(`${fromYmd}T00:00:00Z`)
  const b = Date.parse(`${toYmd}T00:00:00Z`)
  return Math.round((b - a) / 86400000)
}

function isKstWeekend(ymd: string): boolean {
  const day = new Date(`${ymd}T00:00:00Z`).getUTCDay()
  return day === 0 || day === 6
}

function buildTitle(today: DueCall[], overdue: DueCall[]): string {
  if (today.length === 1) return `[자동문의고수] 오늘 팔로업 · ${displayName(today[0])}`
  if (today.length > 1) return `[자동문의고수] 오늘 팔로업 ${today.length}건`
  if (overdue.length === 1) return `[자동문의고수] 지난 팔로업 · ${displayName(overdue[0])}`
  return `[자동문의고수] 지난 팔로업 ${overdue.length}건`
}

function buildBody(today: DueCall[], overdue: DueCall[], todayYmd: string): string {
  const parts: string[] = []
  const single = today.length === 1 ? today[0] : today.length === 0 && overdue.length === 1 ? overdue[0] : null
  if (today.length > 0) {
    parts.push(today.length === 1 ? nameList(today) : `오늘 ${nameList(today)}`)
  }
  if (single) {
    const phone = (single.customer_phone ?? '').trim()
    if (phone) parts.push(`📞 ${phone}`)
    parts.push(`${Number(single.call_stage ?? 0) + 1}차 팔로업`)
  }
  if (overdue.length > 0) {
    // overdue 는 예정일 오래된 순 — 가장 오래 밀린 일수를 함께 보여준다.
    const oldest = daysBetween(ymdOf(overdue[0].next_scheduled_date), todayYmd)
    parts.push(
      today.length === 0 && overdue.length === 1
        ? `예정일 ${oldest}일 지남`
        : `지난 팔로업 ${overdue.length}건(${nameList(overdue)} · 최대 ${oldest}일 지남)`,
    )
  }
  return parts.join(' · ')
}

async function tokensFor(
  supabaseAdmin: ReturnType<typeof createClient>,
  user: PushUser,
): Promise<string[]> {
  const { data, error } = await supabaseAdmin
    .from('user_push_tokens')
    .select('fcm_token')
    .eq('user_id', user.id)
    .eq('is_active', true)
    .not('fcm_token', 'is', null)
  if (error) console.error('Error loading user_push_tokens:', error)
  const tokens = (data ?? [])
    .map((r) => (r?.fcm_token ?? '').toString().trim())
    .filter((t) => t.length > 5)
  const legacy = (user.fcm_token ?? '').toString().trim()
  if (legacy.length > 5) tokens.push(legacy)
  return Array.from(new Set(tokens))
}

async function deactivateInvalidToken(
  supabaseAdmin: ReturnType<typeof createClient>,
  token: string,
): Promise<void> {
  try {
    await supabaseAdmin
      .from('user_push_tokens')
      .update({ is_active: false, updated_at: new Date().toISOString() })
      .eq('fcm_token', token)
    await supabaseAdmin.from('users').update({ fcm_token: null }).eq('fcm_token', token)
  } catch (e) {
    console.error('Failed to deactivate invalid token:', e)
  }
}

serve(async (_req) => {
  try {
    const supabaseAdmin = createClient(
      Deno.env.get('SUPABASE_URL') ?? '',
      Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? '',
    )
    const today = todayKstYmd()

    // 오늘 예정 + 지난 60일 미처리. 날짜 컬럼 형식(date/timestamp/text)에 기대지 않게 범위로 받고 코드에서 가른다.
    const { data: rows, error } = await supabaseAdmin
      .from('gosu_sales_calls')
      .select(
        'id, customer_name, customer_phone, assigned_to, call_stage, next_scheduled_date, follow_up',
      )
      .or(`follow_up.is.null,follow_up.neq.${CLOSED}`)
      .not('next_scheduled_date', 'is', null)
      .gte('next_scheduled_date', addDays(today, -60))
      .lt('next_scheduled_date', addDays(today, 1))
      .order('next_scheduled_date', { ascending: true })
      .limit(2000)
    if (error) throw new Error(`gosu_sales_calls select failed: ${errorMessage(error)}`)

    const calls = ((rows ?? []) as DueCall[]).filter((c) => c.follow_up !== CLOSED)
    const dueToday = calls.filter((c) => ymdOf(c.next_scheduled_date) === today)
    const overdue = calls.filter((c) => {
      const ymd = ymdOf(c.next_scheduled_date)
      return ymd.length === 10 && ymd < today
    })
    if (dueToday.length === 0 && overdue.length === 0) {
      return new Response(
        JSON.stringify({ message: 'No follow-ups due or overdue', today }),
        { headers: { 'Content-Type': 'application/json' }, status: 200 },
      )
    }

    const { data: userRows, error: userError } = await supabaseAdmin
      .from('users')
      .select('id, name, role, fcm_token, is_active, group_id, groups(name, permissions)')
    if (userError) throw new Error(`users select failed: ${errorMessage(userError)}`)
    const users = ((userRows ?? []) as PushUser[]).filter(
      (u) => (u.id ?? '').toString().trim() && u.is_active !== false,
    )
    const byName = new Map<string, PushUser[]>()
    for (const u of users) {
      const name = (u.name ?? '').toString().trim()
      if (!name) continue
      byName.set(name, [...(byName.get(name) ?? []), u])
    }
    const gosuDept = users.filter((u) => groupNameOf(u) === GOSU_GROUP)
    const admins = users.filter(isAdminUser)

    // 사용자 id → 오늘 건 / 지난 건
    const todayByUser = new Map<string, DueCall[]>()
    const overdueByUser = new Map<string, DueCall[]>()
    const userById = new Map<string, PushUser>()
    const recipientsOf = (c: DueCall): PushUser[] => {
      const matched = parseAssignees(c.assigned_to).flatMap((n) => byName.get(n) ?? [])
      const unique = new Map<string, PushUser>()
      for (const u of [...(matched.length > 0 ? matched : gosuDept), ...admins]) {
        unique.set(u.id, u)
      }
      return Array.from(unique.values())
    }
    for (const c of dueToday) {
      for (const u of recipientsOf(c)) {
        userById.set(u.id, u)
        const list = todayByUser.get(u.id) ?? []
        if (!list.some((x) => x.id === c.id)) list.push(c)
        todayByUser.set(u.id, list)
      }
    }
    for (const c of overdue) {
      for (const u of recipientsOf(c)) {
        userById.set(u.id, u)
        const list = overdueByUser.get(u.id) ?? []
        if (!list.some((x) => x.id === c.id)) list.push(c)
        overdueByUser.set(u.id, list)
      }
    }
    // 지난 건만 있는 사람은 주말에 건너뛴다 (월요일 아침에 다시 간다).
    const weekend = isKstWeekend(today)
    const recipientIds = Array.from(userById.keys()).filter(
      (id) => (todayByUser.get(id)?.length ?? 0) > 0 || !weekend,
    )
    if (recipientIds.length === 0) {
      return new Response(
        JSON.stringify({ message: 'Only overdue follow-ups on a weekend', today, overdue: overdue.length }),
        { headers: { 'Content-Type': 'application/json' }, status: 200 },
      )
    }

    const FIREBASE_PROJECT_ID = Deno.env.get('FIREBASE_PROJECT_ID')
    const FIREBASE_SERVICE_ACCOUNT = JSON.parse(Deno.env.get('FIREBASE_SERVICE_ACCOUNT') || '{}')
    const auth = new GoogleAuth({
      credentials: FIREBASE_SERVICE_ACCOUNT,
      scopes: ['https://www.googleapis.com/auth/firebase.messaging'],
    })
    const client = await auth.getClient()
    const accessToken = (await client.getAccessToken()).token
    if (!accessToken) throw new Error('Failed to get FCM access token')

    const summary: Record<string, unknown>[] = []
    for (const userId of recipientIds) {
      const user = userById.get(userId)!
      const list = todayByUser.get(userId) ?? []
      const late = overdueByUser.get(userId) ?? []
      const first = list[0] ?? late[0]
      // 같은 회차(시)에 같은 사람에게 두 번 보내지 않는다 (크론 재시도·수동 호출 대비).
      // 중복 방지 테이블은 gosu 스키마 (public.gosu_reception_push_dedup 은 옛 앱용 호환 뷰)
      const dedupId = `follow:${today}:${String(kstHour()).padStart(2, '0')}:${userId}`
      const { error: dedupError } = await supabaseAdmin
        .schema('gosu')
        .from('gosu_reception_push_dedup')
        .insert({ id: dedupId })
      if (dedupError) {
        summary.push({
          user: user.name,
          skipped:
            (dedupError as { code?: string }).code === '23505'
              ? 'already notified'
              : errorMessage(dedupError),
        })
        continue
      }

      const tokens = await tokensFor(supabaseAdmin, user)
      const title = buildTitle(list, late)
      const body = buildBody(list, late, today)

      let success = 0
      for (const token of tokens) {
        try {
          const res = await fetch(
            `https://fcm.googleapis.com/v1/projects/${FIREBASE_PROJECT_ID}/messages:send`,
            {
              method: 'POST',
              headers: {
                Authorization: `Bearer ${accessToken}`,
                'Content-Type': 'application/json',
              },
              body: JSON.stringify({
                message: {
                  token,
                  data: {
                    type: 'gosu_follow_due',
                    // 구버전 앱은 action + gosu_id 로 첫 건 상세를 연다.
                    action: 'open_gosu_reception',
                    gosu_id: first.id.toString(),
                    follow_date: today,
                    // 오늘 + 지난 건. 2건 이상이면 새 앱은 달력을 연다.
                    follow_count: String(list.length + late.length),
                    title,
                    body,
                    click_action: 'FLUTTER_NOTIFICATION_CLICK',
                  },
                  android: { priority: 'high' },
                  apns: {
                    headers: { 'apns-push-type': 'alert', 'apns-priority': '10' },
                    payload: { aps: { alert: { title, body }, sound: 'default' } },
                  },
                },
              }),
            },
          )
          const resText = await res.text()
          if (res.status === 200) success += 1
          else console.log(`FCM Response (Status: ${res.status}):`, resText)
          if (res.status === 404 && resText.includes('UNREGISTERED')) {
            await deactivateInvalidToken(supabaseAdmin, token)
          }
        } catch (e: unknown) {
          console.error('FCM send failed:', errorMessage(e))
        }
      }
      // 하나도 못 보냈으면 다음 호출에서 다시 시도할 수 있게 풀어 둔다.
      if (success === 0) {
        await supabaseAdmin.schema('gosu').from('gosu_reception_push_dedup').delete().eq('id', dedupId)
      }
      summary.push({
        user: user.name,
        due: list.length,
        overdue: late.length,
        tokens: tokens.length,
        success,
      })
    }

    console.log(`Gosu follow-due push ${today}: ${JSON.stringify(summary)}`)
    return new Response(
      JSON.stringify({
        success: true,
        today,
        dueToday: dueToday.length,
        overdue: overdue.length,
        recipients: summary,
      }),
      { headers: { 'Content-Type': 'application/json' }, status: 200 },
    )
  } catch (error: unknown) {
    const msg = errorMessage(error)
    console.error('notify-gosu-follow-due error:', msg)
    return new Response(JSON.stringify({ error: msg }), {
      headers: { 'Content-Type': 'application/json' },
      status: 500,
    })
  }
})
