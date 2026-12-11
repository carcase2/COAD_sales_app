import { serve } from 'https://deno.land/std@0.177.0/http/server.ts'
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2'
import { GoogleAuth } from 'https://esm.sh/google-auth-library@9'

const GOSU_GROUP = '자동문의고수'
const ADMIN_GROUP = '관리자'

type GroupEmbed = { name?: string | null; permissions?: unknown } | GroupEmbed[] | null

type PushUser = {
  id: string
  name: string
  role: string
  fcm_token?: string | null
  is_active?: boolean | null
  group_id?: string | null
  groups?: GroupEmbed
}

function errorMessage(error: unknown): string {
  if (error instanceof Error) return error.message
  if (error && typeof error === 'object') {
    const o = error as {
      message?: unknown
      code?: unknown
      details?: unknown
      hint?: unknown
    }
    const parts = [o.code, o.message, o.details, o.hint]
      .map((v) => (v == null ? '' : v.toString().trim()))
      .filter((s) => s.length > 0)
    if (parts.length > 0) return parts.join(' ')
  }
  try {
    return JSON.stringify(error)
  } catch {
    return String(error)
  }
}

function groupNameOf(u: PushUser): string {
  const g = u.groups
  if (Array.isArray(g) && g[0] && typeof g[0] === 'object') {
    return (g[0].name ?? '').toString().trim()
  }
  if (g && typeof g === 'object') {
    return ((g as { name?: string | null }).name ?? '').toString().trim()
  }
  return ''
}

function permissionList(raw: unknown): string[] {
  if (!Array.isArray(raw)) return []
  return raw.map((p) => p.toString().trim().toLowerCase()).filter((p) => p.length > 0)
}

function isAdminUser(u: PushUser, adminGroupIds: Set<string>): boolean {
  const role = (u.role ?? '').toString().trim().toLowerCase()
  const groupName = groupNameOf(u)
  const gid = (u.group_id ?? '').toString().trim()
  const perms = permissionList(
    Array.isArray(u.groups)
      ? u.groups[0]?.permissions
      : u.groups && typeof u.groups === 'object'
        ? (u.groups as { permissions?: unknown }).permissions
        : [],
  )
  return (
    role === 'admin' ||
    groupName === ADMIN_GROUP ||
    (gid.length > 0 && adminGroupIds.has(gid)) ||
    perms.includes('all') ||
    perms.includes('admin')
  )
}

function isGosuDeptUser(u: PushUser, gosuGroupIds: Set<string>): boolean {
  if (groupNameOf(u) === GOSU_GROUP) return true
  const gid = (u.group_id ?? '').toString().trim()
  return gid.length > 0 && gosuGroupIds.has(gid)
}

async function loadGroupIdsByName(
  supabaseAdmin: ReturnType<typeof createClient>,
  name: string,
): Promise<Set<string>> {
  const { data, error } = await supabaseAdmin
    .from('groups')
    .select('id')
    .eq('name', name)
  if (error) {
    console.error(`Error loading group ${name}:`, error)
    return new Set()
  }
  return new Set(
    (data ?? [])
      .map((g) => (g?.id ?? '').toString().trim())
      .filter((id) => id.length > 0),
  )
}

async function resolveGosuReceptionUsers(
  supabaseAdmin: ReturnType<typeof createClient>,
): Promise<PushUser[]> {
  const adminGroupIds = await loadGroupIdsByName(supabaseAdmin, ADMIN_GROUP)
  const gosuGroupIds = await loadGroupIdsByName(supabaseAdmin, GOSU_GROUP)

  // users.permissions 컬럼은 없음. 권한은 groups.permissions / users.role / group_id 로 판별.
  const { data: users, error } = await supabaseAdmin
    .from('users')
    .select(
      'id, name, role, fcm_token, is_active, group_id, groups(name, permissions)',
    )

  if (error) throw new Error(`users select failed: ${errorMessage(error)}`)

  const byId = new Map<string, PushUser>()
  for (const raw of users ?? []) {
    const u = raw as PushUser
    const id = (u.id ?? '').toString().trim()
    if (!id) continue
    if (u.is_active === false) continue
    const allowed =
      isAdminUser(u, adminGroupIds) || isGosuDeptUser(u, gosuGroupIds)
    if (!allowed) continue
    byId.set(id, u)
  }
  return Array.from(byId.values())
}

async function resolvePushTokens(
  supabaseAdmin: ReturnType<typeof createClient>,
  users: PushUser[],
): Promise<string[]> {
  const userIds = Array.from(
    new Set(users.map((u) => (u.id ?? '').toString()).filter((id) => id.length > 0)),
  )
  if (userIds.length === 0) return []

  const { data: tokenRows, error: tokenError } = await supabaseAdmin
    .from('user_push_tokens')
    .select('fcm_token')
    .in('user_id', userIds)
    .eq('is_active', true)
    .not('fcm_token', 'is', null)

  if (tokenError) {
    console.error('Error loading user_push_tokens:', tokenError)
  }

  const tableTokens = (tokenRows ?? [])
    .map((r) => (r?.fcm_token ?? '').toString().trim())
    .filter((t) => t.length > 5)
  const legacyTokens = users
    .map((u) => (u.fcm_token ?? '').toString().trim())
    .filter((t) => t.length > 5)
  return Array.from(new Set([...tableTokens, ...legacyTokens]))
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

async function releaseGosuPushDedup(
  supabaseAdmin: ReturnType<typeof createClient>,
  gosuId: string,
): Promise<void> {
  try {
    await supabaseAdmin.schema('gosu').from('gosu_reception_push_dedup').delete().eq('id', gosuId)
  } catch (e) {
    console.error('Failed to release gosu push dedup:', e)
  }
}

serve(async (req) => {
  let supabaseAdmin: ReturnType<typeof createClient> | null = null
  let gosuId = ''
  try {
    const payload = await req.json()
    const eventType = (payload?.type ?? 'INSERT').toString()
    if (eventType !== 'INSERT') {
      return new Response(JSON.stringify({ message: 'Only INSERT events are notified' }), {
        status: 200,
      })
    }
    const record = (payload?.record ?? payload ?? {}) as Record<string, unknown>
    // gosu_sites = 고수 사이트 홈페이지 문의 신규(coad-gosu-followup 동기화)
    // gosu_status_history = 그 문의의 접수중 → 접수완료/취소 변화 (record 에 gosu_sites 행 + from/to)
    // 그 외 = 전화 접수(gosu_sales_calls)
    const table = (payload?.table ?? '').toString()
    const isStatus = table === 'gosu_status_history'
    const isSite = table === 'gosu_sites' || isStatus
    const siteId = isSite ? (record.gosu_id ?? '').toString().trim() : ''
    const historyId = (record.history_id ?? '').toString().trim()
    gosuId = isStatus
      ? (siteId && historyId ? `status:${historyId}` : '')
      : isSite
        ? (siteId ? `site:${siteId}` : '')
        : (record.id ?? record.gosu_id ?? '').toString().trim()
    if (!gosuId) {
      return new Response(JSON.stringify({ error: 'Missing gosu call id' }), { status: 400 })
    }

    supabaseAdmin = createClient(
      Deno.env.get('SUPABASE_URL') ?? '',
      Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? '',
    )

    // 중복 방지 테이블은 gosu 스키마 (public.gosu_reception_push_dedup 은 옛 앱용 호환 뷰)
    const { error: dedupError } = await supabaseAdmin
      .schema('gosu')
      .from('gosu_reception_push_dedup')
      .insert({ id: gosuId })
    if (dedupError && (dedupError as { code?: string }).code === '23505') {
      return new Response(JSON.stringify({ message: 'Already notified', id: gosuId }), {
        status: 200,
      })
    }

    const users = await resolveGosuReceptionUsers(supabaseAdmin)
    if (users.length === 0) {
      await releaseGosuPushDedup(supabaseAdmin, gosuId)
      return new Response(JSON.stringify({ message: 'No gosu/admin users found' }), {
        status: 200,
      })
    }

    const tokens = await resolvePushTokens(supabaseAdmin, users)
    if (tokens.length === 0) {
      await releaseGosuPushDedup(supabaseAdmin, gosuId)
      return new Response(
        JSON.stringify({
          message: 'No FCM tokens for gosu/admin recipients',
          recipientUsers: users.map((u) => u.name),
        }),
        { status: 200 },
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

    const customerName = (record.customer_name ?? '이름없음').toString()
    const phone = (record.customer_phone ?? '').toString()
    const createdBy = (record.created_by ?? '').toString().trim()
    const assignedTo = (record.assigned_to ?? '').toString().trim()
    const content = (record.inquiry_content ?? '').toString().replace(/\s+/g, ' ').trim()
    const sido = (record.region_sido ?? '').toString().trim()
    const regionName = (record.region_name ?? '').toString().trim()
    const regionText =
      sido && regionName ? `[${sido}]${regionName}` : sido || regionName

    const siteAddress = (record.address ?? record.area ?? '').toString().trim()
    const siteRegion = siteAddress.split(/\s+/).slice(0, 2).join(' ')
    const siteProduct = [record.product_name, record.product_size]
      .map((v) => (v ?? '').toString().trim())
      .filter((v) => v.length > 0)
      .join(' ')
    const siteRequest = (record.request_text ?? '').toString().replace(/\s+/g, ' ').trim()

    const statusLabel = (v: unknown) => {
      const t = (v ?? '').toString().trim()
      return t === '취소' ? '접수취소' : t
    }
    const fromStatus = statusLabel(record.from_status)
    const toStatus = statusLabel(record.to_status)
    const onsiteRaw = (record.onsite_at ?? '').toString().trim()
    const onsiteText = onsiteRaw
      ? new Date(onsiteRaw).toLocaleString('ko-KR', {
          timeZone: 'Asia/Seoul',
          month: 'numeric',
          day: 'numeric',
          weekday: 'short',
          hour: '2-digit',
          minute: '2-digit',
          hour12: false,
        })
      : ''
    const workerName = (record.worker_name ?? '').toString().trim()
    const memo = (record.gosu_memo ?? '').toString().replace(/\s+/g, ' ').trim()

    const title = isStatus
      ? `[홈페이지 문의] ${customerName} ${fromStatus} → ${toStatus}`
      : isSite
        ? `[홈페이지 문의] ${customerName}`
        : `[자동문의고수] ${customerName}`
    const body = isStatus
      ? [
          phone ? `📞 ${phone}` : '',
          siteRegion ? `📍 ${siteRegion}` : '',
          toStatus !== '접수취소' && onsiteText ? `📅 방문 ${onsiteText}` : '',
          workerName ? `담당 ${workerName}` : '',
          toStatus === '접수취소' && memo ? `📝 ${memo}` : '',
        ]
          .filter((s) => s.length > 0)
          .join(' · ') || `고수에서 ${toStatus}(으)로 바뀌었습니다.`
      : isSite
      ? [
          phone ? `📞 ${phone}` : '',
          siteRegion ? `📍 ${siteRegion}` : '',
          siteProduct ? `🚪 ${siteProduct}` : '',
          siteRequest ? `📝 ${siteRequest}` : '고수 사이트에 무료견적상담이 접수되었습니다.',
        ]
          .filter((s) => s.length > 0)
          .join(' · ')
      : [
      phone ? `📞 ${phone}` : '',
      assignedTo ? `담당 ${assignedTo}` : '',
      createdBy && createdBy !== assignedTo ? `작성 ${createdBy}` : '',
      regionText ? `📍 ${regionText}` : '',
      content ? `📝 ${content}` : '새 자동문의고수 접수가 등록되었습니다.',
    ]
      .filter((s) => s.length > 0)
      .join(' · ')

    console.log(
      `Gosu push gosuId=${gosuId} users=${users.map((u) => u.name).join(',')} tokens=${tokens.length}`,
    )

    const results = await Promise.all(
      tokens.map(async (token: string) => {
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
                  data: isSite
                    ? {
                        type: 'gosu_site_reception',
                        gosu_site_id: siteId,
                        title,
                        body,
                        click_action: 'FLUTTER_NOTIFICATION_CLICK',
                      }
                    : {
                    type: 'gosu_reception',
                    gosu_id: gosuId,
                    title,
                    body,
                    click_action: 'FLUTTER_NOTIFICATION_CLICK',
                  },
                  android: { priority: 'high' },
                  apns: {
                    headers: {
                      'apns-push-type': 'alert',
                      'apns-priority': '10',
                    },
                    payload: {
                      aps: {
                        alert: { title, body },
                        sound: 'default',
                      },
                    },
                  },
                },
              }),
            },
          )
          const resText = await res.text()
          console.log(`FCM Response (Status: ${res.status}):`, resText)
          if (res.status === 404 && resText.includes('UNREGISTERED')) {
            await deactivateInvalidToken(supabaseAdmin!, token)
          }
          return { status: res.status, body: resText }
        } catch (e: unknown) {
          const msg = e instanceof Error ? e.message : String(e)
          return { error: msg }
        }
      }),
    )

    const successCount = results.filter((r) => r.status === 200).length
    if (successCount === 0) {
      await releaseGosuPushDedup(supabaseAdmin, gosuId)
    }

    return new Response(
      JSON.stringify({
        success: successCount > 0,
        recipientCount: tokens.length,
        successCount,
        recipientUsers: users.map((u) => u.name),
        results,
      }),
      { headers: { 'Content-Type': 'application/json' }, status: 200 },
    )
  } catch (error: unknown) {
    if (supabaseAdmin && gosuId) {
      await releaseGosuPushDedup(supabaseAdmin, gosuId)
    }
    const msg = errorMessage(error)
    console.error('Error:', msg)
    return new Response(JSON.stringify({ error: msg }), {
      headers: { 'Content-Type': 'application/json' },
      status: 500,
    })
  }
})
