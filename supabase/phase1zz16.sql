-- 1단계-zz16: 수정 이력 (누가 · 언제 · 무엇을 바꿨는지). 여러 번 실행해도 괜찮음
-- 저장 · 수정 · 삭제될 때 서버가 자동으로 한 줄씩 남깁니다. 보관: 영구

create table if not exists public.change_logs (
  id        bigserial primary key,
  at        timestamptz not null default now(),
  tbl       text not null,
  row_id    text not null,
  act       text not null check (act in ('신규','수정','삭제')),
  user_id   uuid,
  user_name text not null default '',
  ref_tbl   text,
  ref_id    text,
  changes   jsonb not null default '{}'::jsonb
);
create index if not exists change_logs_row on public.change_logs (tbl, row_id, at desc);
create index if not exists change_logs_ref on public.change_logs (ref_tbl, ref_id, at desc);
create index if not exists change_logs_at  on public.change_logs (at desc);
alter table public.change_logs enable row level security;

-- 관리자 · 사무실(추가 역할 포함)
create or replace function public.hist_office() returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce((select active and (role in ('admin','office') or 'office' = any(extra_roles))
                     from public.staff where user_id = auth.uid()), false);
$$;

drop policy if exists change_logs_sel on public.change_logs;
create policy change_logs_sel on public.change_logs for select to authenticated using (public.hist_office());
-- 직접 쓰기 · 고치기 · 지우기는 막음 (트리거만 씀)
revoke all on public.change_logs from anon;
revoke insert, update, delete on public.change_logs from authenticated;
grant select on public.change_logs to authenticated;

create or replace function public.log_change() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  o jsonb; n jsonb; d jsonb := '{}'::jsonb; k text;
  skip text[] := array['id','updated_at','created_at','created_by','search_text','import_raw','raw','dedup_key'];
  rid text; rt text; ri text; uname text;
begin
  begin
    if tg_op in ('UPDATE','DELETE') then o := to_jsonb(old); end if;
    if tg_op in ('UPDATE','INSERT') then n := to_jsonb(new); end if;
    rid := coalesce(n->>'id', o->>'id');
    -- 딸린 건: 계약 입금 → 계약, A/S 입금 → 작업, 싱크대 → 계약
    if tg_table_name = 'payments' then rt := 'contracts'; ri := coalesce(n->>'contract_id', o->>'contract_id');
    elsif tg_table_name = 'job_payments' then rt := 'jobs'; ri := coalesce(n->>'job_id', o->>'job_id');
    elsif tg_table_name = 'sink_orders' then rt := 'contracts'; ri := coalesce(n->>'contract_id', o->>'contract_id');
    end if;
    if tg_op = 'UPDATE' then
      for k in select jsonb_object_keys(n) loop
        if k = any(skip) then continue; end if;
        if (o->k) is distinct from (n->k) then d := d || jsonb_build_object(k, jsonb_build_array(o->k, n->k)); end if;
      end loop;
      if d = '{}'::jsonb then return null; end if;
    elsif tg_op = 'INSERT' then
      d := n - skip;
      d := (select coalesce(jsonb_object_agg(key, value), '{}'::jsonb) from jsonb_each(d)
             where value <> 'null'::jsonb and value <> '""'::jsonb and value <> '[]'::jsonb and value <> '{}'::jsonb and value <> 'false'::jsonb);
    else
      d := o - skip;
    end if;
    select name into uname from public.staff where user_id = auth.uid();
    insert into public.change_logs (tbl, row_id, act, user_id, user_name, ref_tbl, ref_id, changes)
    values (tg_table_name, rid, case tg_op when 'INSERT' then '신규' when 'UPDATE' then '수정' else '삭제' end,
            auth.uid(), coalesce(uname, case when auth.uid() is null then '자동' else '' end), rt, ri, d);
  exception when others then
    -- 이력 기록이 실패해도 원래 저장은 그대로 진행
    raise warning 'log_change: %', sqlerrm;
  end;
  return null;
end $$;

do $$
declare t text;
begin
  foreach t in array array['customers','contracts','payments','jobs','job_payments','leads','sink_orders','stock_units','wash_moves','bank_deposits'] loop
    if to_regclass('public.'||t) is not null then
      execute format('drop trigger if exists zz_log_change on public.%I', t);
      execute format('create trigger zz_log_change after insert or update or delete on public.%I for each row execute function public.log_change()', t);
    end if;
  end loop;
end $$;

-- [이력] 팝업: 최종이력은 누구나, 전체 이력은 관리자 · 사무실만
create or replace function public.row_history(p_tbl text, p_id text) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare last_ jsonb; first_ jsonb; rows_ jsonb;
begin
  if auth.uid() is null or not exists (select 1 from public.staff where user_id = auth.uid() and active) then
    raise exception '권한이 없습니다';
  end if;
  select jsonb_build_object('at', at, 'user_name', user_name, 'act', act) into last_
    from public.change_logs where (tbl = p_tbl and row_id = p_id) or (ref_tbl = p_tbl and ref_id = p_id)
    order by at desc, id desc limit 1;
  select jsonb_build_object('at', at, 'user_name', user_name) into first_
    from public.change_logs where tbl = p_tbl and row_id = p_id and act = '신규' order by at, id limit 1;
  if public.hist_office() then
    select coalesce(jsonb_agg(x order by x.at desc, x.id desc), '[]'::jsonb) into rows_ from (
      select id, at, tbl, row_id, act, user_name, changes from public.change_logs
       where (tbl = p_tbl and row_id = p_id) or (ref_tbl = p_tbl and ref_id = p_id)
       order by at desc, id desc limit 500) x;
  end if;
  return jsonb_build_object('last', last_, 'first', first_, 'rows', rows_, 'full', public.hist_office());
end $$;
revoke execute on function public.row_history(text, text) from public, anon;
grant execute on function public.row_history(text, text) to authenticated;

-- 설정: 쌓인 건수 · 용량 (관리자)
create or replace function public.change_log_stats() returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.is_admin() then raise exception '관리자만 볼 수 있습니다'; end if;
  return jsonb_build_object('n', (select count(*) from public.change_logs),
                            'bytes', pg_total_relation_size('public.change_logs'),
                            'since', (select min(at) from public.change_logs));
end $$;
revoke execute on function public.change_log_stats() from public, anon;
grant execute on function public.change_log_stats() to authenticated;
