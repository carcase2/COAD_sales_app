-- 자동문의고수 전화 접수: 팔로업 저장·삭제를 한 트랜잭션으로.
-- 전에는 앱이 이력 insert → 본건 update 를 따로 보내서, 사이에 끊기면 이력만 남고
-- 다시 저장할 때 같은 내용이 한 차수 더 들어갔다. 차수도 앱이 세어 동시 저장 시 겹쳤다.
-- 로그인은 커스텀 users 테이블(anon 키)이라 누가 호출했는지는 DB 가 알 수 없다 — 권한은 앱에서 거른다.
-- 값은 jsonb_populate_record 로 칸 타입에 맞춘다 (날짜·시간 칸 타입을 여기서 가정하지 않는다).

create or replace function public.gosu_save_follow_up(
  p_call_id text,
  p_content text,
  p_result text,
  p_next_date text,
  p_created_by text,
  p_call_date text,
  p_call_time text
) returns integer
language plpgsql
as $$
declare
  v_stage integer;
  v_history_count integer;
  v_current integer;
  v_h public.gosu_call_history;
begin
  -- 같은 건을 두 사람이 동시에 저장해도 차수가 겹치지 않게 본건을 잠근다.
  select coalesce(call_stage, 0) into v_current
  from public.gosu_sales_calls
  where id::text = p_call_id
  for update;
  if not found then
    raise exception '접수 건을 찾을 수 없습니다.';
  end if;

  select count(*) into v_history_count
  from public.gosu_call_history
  where gosu_sales_call_id::text = p_call_id;

  v_stage := case
    when v_history_count > 0 then v_history_count + 1
    when v_current > 0 then v_current + 1
    else 1
  end;

  v_h := jsonb_populate_record(
    null::public.gosu_call_history,
    jsonb_build_object(
      'gosu_sales_call_id', p_call_id,
      'call_date', p_call_date,
      'call_time', p_call_time,
      'next_scheduled_date', nullif(btrim(coalesce(p_next_date, '')), '')
    )
  );

  insert into public.gosu_call_history (
    gosu_sales_call_id, call_date, call_time, call_stage,
    consultation_content, next_scheduled_date, follow_result, created_by
  ) values (
    v_h.gosu_sales_call_id, v_h.call_date, v_h.call_time, v_stage,
    btrim(p_content), v_h.next_scheduled_date, p_result, p_created_by
  );

  update public.gosu_sales_calls c
  set call_stage = v_stage,
      next_scheduled_date = (
        jsonb_populate_record(
          null::public.gosu_sales_calls,
          jsonb_build_object(
            'next_scheduled_date', nullif(btrim(coalesce(p_next_date, '')), '')
          )
        )
      ).next_scheduled_date,
      follow_up = p_result,
      follow_up_content = btrim(p_content)
  where c.id::text = p_call_id;

  return v_stage;
end;
$$;

-- 접수와 팔로업 이력을 함께 지운다 (이력만 지워지고 본건이 남는 일이 없게).
create or replace function public.gosu_delete_call(p_call_id text)
returns void
language plpgsql
as $$
begin
  delete from public.gosu_call_history where gosu_sales_call_id::text = p_call_id;
  delete from public.gosu_sales_calls where id::text = p_call_id;
end;
$$;

grant execute on function public.gosu_save_follow_up(text, text, text, text, text, text, text)
  to anon, authenticated;
grant execute on function public.gosu_delete_call(text) to anon, authenticated;
