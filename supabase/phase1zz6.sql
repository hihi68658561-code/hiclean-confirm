-- 1단계-zz6: 놓친 입금 문자를 입금확인 화면에서 붙여넣어 등록 (phase1zz5.sql 다음에 실행)
-- 사무실·관리자만. 휴대폰 자동 등록과 같은 규칙(ingest_deposit)으로 읽고, 같은 문자는 한 번만 저장
create or replace function public.ingest_deposit_office(p_text text) returns text
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if not public.is_office() then raise exception '사무실·관리자만 쓸 수 있습니다'; end if;
  return public.ingest_deposit((select token from public.deposit_cfg where id = 1), p_text);
end $$;
revoke execute on function public.ingest_deposit_office(text) from public, anon;
grant execute on function public.ingest_deposit_office(text) to authenticated;
