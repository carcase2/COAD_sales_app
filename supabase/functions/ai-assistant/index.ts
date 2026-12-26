// AI 비서 — 직원이 말로 한 질문을 앱의 조회 기능 하나로 바꿔 준다.
//
// Claude 에는 질문 문장과 오늘 날짜만 보낸다. 고객 데이터는 보내지 않는다.
// 실제 조회는 앱이 로그인한 직원 권한으로 한다. 이 함수는 「어떤 조회를, 어떤 값으로」만 돌려준다.
//
// 비밀값: ANTHROPIC_API_KEY (supabase secrets set ANTHROPIC_API_KEY=...)
import Anthropic from 'npm:@anthropic-ai/sdk'
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2'

const MODEL = 'claude-opus-5-6'
const MAX_QUERY_LENGTH = 300

function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { 'Content-Type': 'application/json' },
  })
}

function todayKst(): string {
  return new Intl.DateTimeFormat('en-CA', {
    timeZone: 'Asia/Seoul',
    year: 'numeric',
    month: '2-digit',
    day: '2-digit',
  }).format(new Date())
}

function weekdayKst(): string {
  return new Intl.DateTimeFormat('ko-KR', { timeZone: 'Asia/Seoul', weekday: 'long' }).format(
    new Date(),
  )
}

const SYSTEM = `당신은 COAD(셔터·방화문 제조·시공 회사) 영업 앱 안의 AI 비서입니다.
직원이 한국어로 한 질문(음성 받아쓰기라 띄어쓰기·맞춤법이 틀릴 수 있음)을 읽고, 아래 도구 중 질문에 맞는 것 하나를 골라 호출하세요.

용어:
- 미통화: 접수했지만 아직 고객과 통화가 안 된 영업 건. "오늘 미통화"는 오늘 접수분, 그냥 "미통화"·"남은 미통화"·"처리할 미통화"는 최근 쌓인 미해결 미통화 전체.
- 팔로우(팔로업·후속·다음 통화·예정): 다음 통화 예정일이 잡힌 영업 건. "지연"·"밀린"·"놓친" 팔로우는 예정일이 지났는데 처리 안 된 건.
- 접수(영업): 고객 문의 접수 건.
- 명함: 명함 수첩. 이름·회사·전화번호·메일로 찾음.
- 자동문의고수(고수): 고수 사이트로 들어온 홈페이지 문의. "접수중"은 아직 통화로 방문일을 못 잡은 건. 고수 팔로업은 고수 건의 다음 통화 예정.
- A/S(고객지원·에이에스·하자·수리): 고객지원 접수 건.
- 체크시트: 시공 현장별로 MES 에 보관된 체크시트(TP1) 사진. 현장명(고객명·상호·주소 일부)으로 찾고, "3월", "작년 10월" 처럼 날짜가 있으면 year·month 로.
- 사업자등록증: 보관함의 사업자등록증. 상호·대표자·사업자번호로 찾음.
- 계약 요청(계약서 요청): 영업이 올린 계약서 작성 요청. 고객·현장명·요청번호(C-0001)로 찾음.
- 발급 요청(발행 요청): 세금계산서 발급요청(tax_invoice), 이행증권(보증보험) 발급요청(performance_bond).
- "내", "나", "제" 가 붙으면 mine_only 를 true 로.

규칙:
- 도구는 꼭 하나만 호출하세요. 날짜는 사용자 메시지에 적힌 오늘 날짜 기준으로 YYYY-MM-DD 로 계산하세요.
- 특정 사람·회사·번호를 찾는 질문은 search_* 도구에 그 이름·회사·번호만 query 로 넣으세요("명함", "찾아줘" 같은 말은 빼세요).
  명함인지 영업 접수인지 분명하지 않으면 명함은 search_business_cards, 고객 문의 이력은 search_sales_calls.
- 어느 도구로도 답할 수 없는 질문이면 도구를 부르지 말고, 이 비서가 할 수 있는 일(미통화·팔로우·접수·명함·고수·A/S·체크시트·사업자등록증·계약 요청·발급 요청 조회)을 한 문장으로 안내하세요.`

// 앱(lib/features/assistant/assistant_intent.dart)의 이름과 같아야 한다.
const TOOLS = [
  {
    name: 'sales_uncalled',
    description: '영업 미통화 목록. scope=today 는 오늘 접수 중 미통화, pending 은 최근 쌓인 미해결 미통화 전체.',
    strict: true,
    input_schema: {
      type: 'object',
      properties: {
        scope: { type: 'string', enum: ['today', 'pending'] },
        mine_only: { type: 'boolean', description: '내 담당 건만' },
      },
      required: ['scope', 'mine_only'],
      additionalProperties: false,
    },
  },
  {
    name: 'sales_follow',
    description:
      '영업 팔로우(다음 통화 예정) 목록. when=today 오늘 예정, tomorrow 내일, overdue 예정일 지난 지연 건, this_week 이번 주, date 는 date 에 적은 하루.',
    strict: true,
    input_schema: {
      type: 'object',
      properties: {
        when: { type: 'string', enum: ['today', 'tomorrow', 'overdue', 'this_week', 'date'] },
        date: { type: ['string', 'null'], description: 'when=date 일 때 YYYY-MM-DD, 아니면 null' },
        mine_only: { type: 'boolean', description: '내 담당 건만' },
      },
      required: ['when', 'date', 'mine_only'],
      additionalProperties: false,
    },
  },
  {
    name: 'sales_receptions',
    description: '영업 접수 목록(하루). date 가 null 이면 오늘.',
    strict: true,
    input_schema: {
      type: 'object',
      properties: {
        date: { type: ['string', 'null'], description: 'YYYY-MM-DD 또는 null(오늘)' },
      },
      required: ['date'],
      additionalProperties: false,
    },
  },
  {
    name: 'search_sales_calls',
    description: '영업 접수·통화 이력을 고객 이름·전화번호·문의 내용으로 검색.',
    strict: true,
    input_schema: {
      type: 'object',
      properties: { query: { type: 'string' } },
      required: ['query'],
      additionalProperties: false,
    },
  },
  {
    name: 'search_business_cards',
    description: '명함 수첩을 이름·회사·전화번호·메일·메모로 검색.',
    strict: true,
    input_schema: {
      type: 'object',
      properties: { query: { type: 'string' } },
      required: ['query'],
      additionalProperties: false,
    },
  },
  {
    name: 'gosu_receiving',
    description: '자동문의고수 홈페이지 문의 중 접수중(아직 방문일 미확정) 건.',
    strict: true,
    input_schema: { type: 'object', properties: {}, required: [], additionalProperties: false },
  },
  {
    name: 'gosu_follow',
    description: '자동문의고수 팔로업. when=overdue 예정일 지난 건, awaiting 팔로업 대기 중인 건 전체.',
    strict: true,
    input_schema: {
      type: 'object',
      properties: { when: { type: 'string', enum: ['overdue', 'awaiting'] } },
      required: ['when'],
      additionalProperties: false,
    },
  },
  {
    name: 'search_checksheets',
    description:
      '시공 현장 체크시트 찾기. query 는 현장명에 들어갈 말(고객명·상호·주소 일부, 비우면 최근 순). year·month 는 등록 연·월(없으면 null).',
    strict: true,
    input_schema: {
      type: 'object',
      properties: {
        query: { type: 'string' },
        year: { type: ['integer', 'null'] },
        month: { type: ['integer', 'null'] },
      },
      required: ['query', 'year', 'month'],
      additionalProperties: false,
    },
  },
  {
    name: 'search_business_licenses',
    description: '사업자등록증 보관함을 상호·대표자·사업자번호·주소로 검색.',
    strict: true,
    input_schema: {
      type: 'object',
      properties: { query: { type: 'string' } },
      required: ['query'],
      additionalProperties: false,
    },
  },
  {
    name: 'search_contract_requests',
    description:
      '계약서 요청 찾기. query 는 고객·현장명·요청번호(비우면 전체), status 는 요청(처리 전)·완료·취소·all.',
    strict: true,
    input_schema: {
      type: 'object',
      properties: {
        query: { type: 'string' },
        status: { type: 'string', enum: ['요청', '완료', '취소', 'all'] },
      },
      required: ['query', 'status'],
      additionalProperties: false,
    },
  },
  {
    name: 'search_issuance_requests',
    description:
      '세금계산서·이행증권 발급요청 찾기. domain 은 tax_invoice·performance_bond·all, query 는 고객·상호·품목·요청자(비우면 전체).',
    strict: true,
    input_schema: {
      type: 'object',
      properties: {
        domain: { type: 'string', enum: ['tax_invoice', 'performance_bond', 'all'] },
        query: { type: 'string' },
      },
      required: ['domain', 'query'],
      additionalProperties: false,
    },
  },
  {
    name: 'as_receptions',
    description:
      'A/S(고객지원) 접수. filter=pending 접수·미처리, incomplete 완료 안 된 건 전체, today 오늘 접수.',
    strict: true,
    input_schema: {
      type: 'object',
      properties: { filter: { type: 'string', enum: ['pending', 'incomplete', 'today'] } },
      required: ['filter'],
      additionalProperties: false,
    },
  },
]

async function activeUser(userId: string): Promise<boolean> {
  const url = Deno.env.get('SUPABASE_URL')
  const key = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')
  if (!url || !key) return false
  const admin = createClient(url, key)
  const { data, error } = await admin
    .from('users')
    .select('id, is_active')
    .eq('id', userId)
    .maybeSingle()
  if (error) throw error
  const row = data as { id?: string; is_active?: boolean | null } | null
  return !!row?.id && row.is_active !== false
}

Deno.serve(async (req) => {
  if (req.method !== 'POST') return json({ ok: false, error: 'POST 만 받습니다.' }, 405)

  let body: Record<string, unknown>
  try {
    body = await req.json()
  } catch {
    return json({ ok: false, error: '요청 형식이 잘못됐습니다.' }, 400)
  }

  const userId = (body.userId ?? '').toString().trim()
  const query = (body.query ?? '').toString().trim()
  if (!userId) return json({ ok: false, error: '로그인 정보가 없습니다.' }, 401)
  if (!query) return json({ ok: false, error: '질문이 비어 있습니다.' }, 400)
  if (query.length > MAX_QUERY_LENGTH) {
    return json({ ok: false, error: `질문은 ${MAX_QUERY_LENGTH}자까지 됩니다.` }, 400)
  }

  const apiKey = Deno.env.get('ANTHROPIC_API_KEY')
  if (!apiKey) return json({ ok: false, error: 'AI 키가 설정되지 않았습니다.', code: 'no_key' }, 503)

  try {
    if (!(await activeUser(userId))) {
      return json({ ok: false, error: '사용할 수 없는 계정입니다.' }, 403)
    }
  } catch (e) {
    console.error('user check failed', e)
    return json({ ok: false, error: '계정 확인에 실패했습니다.' }, 500)
  }

  const client = new Anthropic({ apiKey })
  try {
    const response = await client.beta.messages.create({
      model: MODEL,
      // 생각하는 분량도 여기에 들어가므로 넉넉히 둔다.
      max_tokens: 16000,
      // 질문 하나를 도구 하나로 고르는 일이라 깊게 생각할 필요가 없다.
      output_config: { effort: 'low' },
      betas: ['server-side-fallback-2026-07-01'],
      fallbacks: 'default',
      system: SYSTEM,
      tools: TOOLS,
      tool_choice: { type: 'auto', disable_parallel_tool_use: true },
      messages: [
        {
          role: 'user',
          content: `오늘: ${todayKst()} (${weekdayKst()}, 한국 시간)\n질문: ${query}`,
        },
      ],
    })

    // 대체 모델이 답할 수도 있어, 실제로 답한 모델을 남긴다. (질문 내용은 남기지 않는다)
    console.log('answered', JSON.stringify({ model: response.model, stop_reason: response.stop_reason }))

    if (response.stop_reason === 'refusal') {
      return json({ ok: true, tool: null, reply: '이 질문에는 답할 수 없습니다.' })
    }

    // 끝까지 온전히 나온 답만 쓴다. 형식 불일치(schema_enforcement_failed)나 길이 초과로
    // 끊긴 답에는 값이 덜 찬 도구 호출이 들어 있을 수 있다. (SDK 타입에 없는 값이 있어 string 으로 비교)
    const stopReason: string | null = response.stop_reason
    if (stopReason !== 'tool_use' && stopReason !== 'end_turn') {
      console.error('unexpected stop_reason', stopReason)
      return json({ ok: false, error: 'AI 응답을 받지 못했습니다. 다시 해 주세요.' }, 502)
    }

    let tool: string | null = null
    let input: Record<string, unknown> = {}
    const texts: string[] = []
    for (const block of response.content) {
      if (block.type === 'tool_use' && tool == null) {
        tool = block.name
        input = (block.input ?? {}) as Record<string, unknown>
      } else if (block.type === 'text') {
        texts.push(block.text)
      }
    }
    return json({ ok: true, tool, input, reply: texts.join('\n').trim() })
  } catch (e) {
    if (e instanceof Anthropic.RateLimitError) {
      return json({ ok: false, error: 'AI 가 바쁩니다. 잠시 후 다시 해 주세요.' }, 429)
    }
    if (e instanceof Anthropic.APIError) {
      console.error('anthropic error', e.status, e.message)
      return json({ ok: false, error: 'AI 응답을 받지 못했습니다.' }, 502)
    }
    console.error('assistant failed', e)
    return json({ ok: false, error: 'AI 응답을 받지 못했습니다.' }, 500)
  }
})
