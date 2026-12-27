import { createClient } from 'npm:@supabase/supabase-js@2'

const CACHE_MS = 5 * 60 * 1000
const activeUntil = new Map<string, number>()

/// 쓸 수 있는 직원 계정인지. 주소 검색처럼 연달아 부르는 기능이 있어 확인된 계정은 5분간 기억한다.
export async function isActiveUser(userId: string): Promise<boolean> {
  const until = activeUntil.get(userId)
  if (until && until > Date.now()) return true
  activeUntil.delete(userId)

  const url = Deno.env.get('SUPABASE_URL')
  const key = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')
  if (!url || !key) throw new Error('SUPABASE_URL / SUPABASE_SERVICE_ROLE_KEY 없음')

  const { data, error } = await createClient(url, key)
    .from('users')
    .select('id, is_active')
    .eq('id', userId)
    .maybeSingle()
  if (error) throw error
  const row = data as { id?: string; is_active?: boolean | null } | null
  const ok = !!row?.id && row.is_active !== false
  if (ok) activeUntil.set(userId, Date.now() + CACHE_MS)
  return ok
}
