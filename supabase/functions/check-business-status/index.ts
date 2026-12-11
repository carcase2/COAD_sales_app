// 사업자등록증 보관함(business_licenses) → 국세청 사업자 상태(계속·휴업·폐업) 조회 후 저장.
//
// POST { "ids": ["uuid", ...] }   그 건들만 (새로 넣었을 때 트리거, 앱의 [다시 조회])
// POST { "all": true }             지우지 않은 전체 (매주 크론)
// 응답: { checked, counts: { active, suspended, closed, unregistered }, items: [{ id, nts_status, ... }] }
//
// 국세청 키: 함수 비밀값 DATA_GO_KR_SERVICE_KEY (data.go.kr 일반 인증키, Encoding·Decoding 아무거나)
import { serve } from 'https://deno.land/std@0.177.0/http/server.ts'
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2'

const NTS_URL = 'https://api.odcloud.kr/api/nts-businessman/v1/status'
const CHUNK = 100 // 국세청 한 번 요청 최대 건수
const MAX_IDS = 1000

type NtsStatus = 'active' | 'suspended' | 'closed' | 'unregistered'

type NtsItem = {
  b_no: string
  b_stt_cd?: string // 01 계속 / 02 휴업 / 03 폐업
  tax_type?: string
  tax_type_cd?: string
  end_dt?: string // YYYYMMDD
}

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
}

function json(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, 'Content-Type': 'application/json' },
  })
}

function toStatus(d: NtsItem | undefined): NtsStatus {
  switch (d?.b_stt_cd) {
    case '01':
      return 'active'
    case '02':
      return 'suspended'
    case '03':
      return 'closed'
    default:
      return 'unregistered'
  }
}

function toDate(ymd?: string): string | null {
  return ymd && /^\d{8}$/.test(ymd) ? `${ymd.slice(0, 4)}-${ymd.slice(4, 6)}-${ymd.slice(6)}` : null
}

async function queryNts(key: string, bizNos: string[]): Promise<Map<string, NtsItem>> {
  const sk = key.includes('%') ? key : encodeURIComponent(key)
  const out = new Map<string, NtsItem>()
  for (let i = 0; i < bizNos.length; i += CHUNK) {
    const res = await fetch(`${NTS_URL}?serviceKey=${sk}&returnType=JSON`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', Accept: 'application/json' },
      body: JSON.stringify({ b_no: bizNos.slice(i, i + CHUNK) }),
    })
    if (!res.ok) {
      throw new Error(`국세청 조회 실패 (${res.status}): ${(await res.text()).slice(0, 200)}`)
    }
    const body = await res.json()
    for (const d of (body?.data ?? []) as NtsItem[]) out.set(d.b_no, d)
  }
  return out
}

serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: corsHeaders })
  if (req.method !== 'POST') return json({ error: 'POST 만 됩니다' }, 405)

  try {
    const key = Deno.env.get('DATA_GO_KR_SERVICE_KEY') ?? ''
    if (!key) return json({ error: 'DATA_GO_KR_SERVICE_KEY 비밀값이 없습니다' }, 500)

    const payload = await req.json().catch(() => ({}))
    const all = payload?.all === true
    const ids: string[] = Array.isArray(payload?.ids)
      ? payload.ids.map((x: unknown) => String(x)).filter((x: string) => /^[0-9a-f-]{36}$/i.test(x))
      : []
    if (!all && ids.length === 0) return json({ error: 'ids 또는 all 이 필요합니다' }, 400)
    if (ids.length > MAX_IDS) return json({ error: `ids 는 ${MAX_IDS}개까지` }, 400)

    const supabase = createClient(
      Deno.env.get('SUPABASE_URL') ?? '',
      Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? '',
    )

    let q = supabase.from('business_licenses').select('id, biz_no').is('deleted_at', null)
    if (!all) q = q.in('id', ids)
    const { data: rows, error } = await q.limit(5000)
    if (error) throw error

    const targets = (rows ?? []).filter((r) => /^\d{10}$/.test(r.biz_no ?? ''))
    if (targets.length === 0) return json({ checked: 0, counts: {}, items: [] })

    const nts = await queryNts(key, [...new Set(targets.map((r) => r.biz_no))])
    const now = new Date().toISOString()
    const counts: Record<NtsStatus, number> = { active: 0, suspended: 0, closed: 0, unregistered: 0 }
    const items = []

    for (const r of targets) {
      const d = nts.get(r.biz_no)
      const status = toStatus(d)
      counts[status]++
      const patch = {
        nts_status: status,
        nts_tax_type: d?.tax_type?.trim() || null,
        nts_closed_on: status === 'closed' ? toDate(d?.end_dt) : null,
        nts_checked_at: now,
      }
      const { error: upErr } = await supabase.from('business_licenses').update(patch).eq('id', r.id)
      if (upErr) console.error('update failed', r.id, upErr.message)
      items.push({ id: r.id, ...patch })
    }

    return json({ checked: targets.length, counts, items })
  } catch (e) {
    console.error(e)
    return json({ error: String((e as Error)?.message ?? e) }, 500)
  }
})
