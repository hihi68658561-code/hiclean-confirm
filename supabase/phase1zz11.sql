-- 1단계-zz11: 알림함 + 앱 푸시 (phase1zz10.sql 다음에 실행)
-- 먼저 Edge Function 'send-push'를 배포(Verify JWT 끔)하고, Secrets에 VAPID 키 3개를 넣은 뒤 이 SQL을 실행하세요.
--
-- 알림이 생기는 경우
--  [기사]  새로 배정됨 / 방문일·시간 바뀜 / 작업 취소됨
--  [영업]  DB(상담)가 새로 배정됨
--  [사무실·관리자]  (사무실이 아닌 사람이 한 일만)
--          신규접수 · 완료 처리 · 취소 처리 · 처리 내용 작성 · 신규 계약 · 입금 입력 · 사진 올림
-- 자기가 한 일은 자기에게 알리지 않습니다.
-- 알림을 만들다 오류가 나도 원래 저장(접수·완료 등)은 그대로 됩니다.

-- 1) 알림함
create table if not exists public.notifications (
  id         uuid primary key default gen_random_uuid(),
  user_id    uuid not null references public.staff(user_id) on delete cascade,
  kind       text not null default '',
  title      text not null default '',
  body       text not null default '',
  ref_type   text not null default '',   -- job / lead / contract / customer
  ref_id     text not null default '',
  actor      uuid,
  created_at timestamptz not null default now(),
  read_at    timestamptz
);
create index if not exists notifications_user_idx on public.notifications (user_id, created_at desc);
alter table public.notifications enable row level security;
drop policy if exists nt_sel on public.notifications;
drop policy if exists nt_upd on public.notifications;
drop policy if exists nt_del on public.notifications;
create policy nt_sel on public.notifications for select to authenticated using (user_id = auth.uid());
create policy nt_upd on public.notifications for update to authenticated using (user_id = auth.uid()) with check (user_id = auth.uid());
create policy nt_del on public.notifications for delete to authenticated using (user_id = auth.uid());
grant select, update, delete on public.notifications to authenticated;

-- 2) 기기별 푸시 받기 등록
create table if not exists public.push_subs (
  endpoint   text primary key,
  user_id    uuid not null references public.staff(user_id) on delete cascade,
  p256dh     text not null,
  auth       text not null,
  ua         text not null default '',
  created_at timestamptz not null default now()
);
alter table public.push_subs enable row level security;
drop policy if exists ps_all on public.push_subs;
create policy ps_all on public.push_subs for all to authenticated using (user_id = auth.uid()) with check (user_id = auth.uid());
grant select, insert, update, delete on public.push_subs to authenticated;

-- 3) 함수 호출용 키 (화면에서는 못 읽음)
create table if not exists public.push_cfg (
  id int primary key default 1 check (id = 1),
  token text not null
);
alter table public.push_cfg enable row level security;
revoke all on public.push_cfg from anon, authenticated;
insert into public.push_cfg(id, token) values (1, replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', '')) on conflict (id) do nothing;

-- 4) 도우미
create or replace function public.nt_name(u uuid) returns text language sql stable security definer set search_path = public as $$
  select coalesce((select nullif(name,'') from public.staff where user_id = u), '');
$$;
create or replace function public.nt_is_office(u uuid) returns boolean language sql stable security definer set search_path = public as $$
  select coalesce((select active and (role in ('admin','office') or 'office' = any(extra_roles)) from public.staff where user_id = u), false);
$$;
create or replace function public.nt_kind(k text) returns text language sql immutable as $$
  select case k when 'install' then '설치' when 'as' then 'A/S' when 'remove' then '철거' when 'addon' then '추가설치' when 'move' then '이전설치' else '작업' end;
$$;
create or replace function public.nt_when(d date, t text) returns text language sql immutable as $$
  select case when d is null then '방문일 미정' else to_char(d, 'YY/MM/DD') || coalesce(nullif(' ' || t, ' '), '') end;
$$;
-- 한 사람에게 알림 한 건
create or replace function public.nt_add(u uuid, k text, ti text, bo text, rt text, ri text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if u is null or u = auth.uid() then return; end if;
  if not exists (select 1 from public.staff where user_id = u and active) then return; end if;
  insert into public.notifications(user_id, kind, title, body, ref_type, ref_id, actor) values (u, k, ti, bo, rt, ri, auth.uid());
end $$;
-- 사무실·관리자 전원에게 (하는 사람이 사무실이면 보내지 않음)
create or replace function public.nt_office(k text, ti text, bo text, rt text, ri text) returns void
language plpgsql security definer set search_path = public as $$
declare r record;
begin
  if auth.uid() is null or public.nt_is_office(auth.uid()) then return; end if;
  for r in select user_id from public.staff where active and (role in ('admin','office') or 'office' = any(extra_roles)) loop
    perform public.nt_add(r.user_id, k, ti, bo, rt, ri);
  end loop;
end $$;
revoke execute on function public.nt_add(uuid,text,text,text,text,text) from public, anon, authenticated;
revoke execute on function public.nt_office(text,text,text,text,text) from public, anon, authenticated;

-- 5) 작업(설치·A/S 등)
create or replace function public.nt_jobs() returns trigger
language plpgsql security definer set search_path = public as $$
declare u uuid; nm text := coalesce(nullif(new.customer_name,''), '(업체명 없음)'); kl text := public.nt_kind(new.kind); who text := public.nt_name(auth.uid());
        oldt uuid[] := case when tg_op = 'UPDATE' then old.techs else '{}'::uuid[] end;
begin
  -- 기사: 새 배정
  foreach u in array coalesce(new.techs, '{}') loop
    if not (u = any(oldt)) and new.status not in ('완료','취소') then
      perform public.nt_add(u, 'assign', '새 배정 · ' || kl, nm || ' · ' || public.nt_when(new.visit_date, new.visit_time), 'job', new.id::text);
    end if;
  end loop;
  if tg_op = 'INSERT' then
    perform public.nt_office('new_job', '신규접수 · ' || kl, nm || case when who <> '' then ' (' || who || ')' else '' end, 'job', new.id::text);
    return new;
  end if;
  -- 기사: 일정 변경 (이미 배정돼 있던 사람만)
  if (new.visit_date is distinct from old.visit_date or new.visit_time is distinct from old.visit_time) and new.status not in ('완료','취소') then
    foreach u in array coalesce(new.techs, '{}') loop
      if u = any(oldt) then perform public.nt_add(u, 'resched', '일정 변경 · ' || kl, nm || ' · ' || public.nt_when(new.visit_date, new.visit_time), 'job', new.id::text); end if;
    end loop;
  end if;
  -- 취소
  if new.status = '취소' and old.status is distinct from '취소' then
    foreach u in array coalesce(old.techs, '{}') loop
      perform public.nt_add(u, 'cancel', '작업 취소 · ' || kl, nm, 'job', new.id::text);
    end loop;
    perform public.nt_office('cancel', '취소 처리 · ' || kl, nm || case when who <> '' then ' (' || who || ')' else '' end, 'job', new.id::text);
  -- 완료
  elsif new.status = '완료' and old.status is distinct from '완료' then
    perform public.nt_office('done', '완료 · ' || kl, nm || case when who <> '' then ' (' || who || ')' else '' end
      || case when coalesce(new.result,'') <> '' then E'\n' || left(new.result, 80) else '' end, 'job', new.id::text);
  -- 처리 내용 작성·수정
  elsif coalesce(new.result,'') <> '' and new.result is distinct from old.result then
    perform public.nt_office('result', '처리 내용 · ' || kl, nm || case when who <> '' then ' (' || who || ')' else '' end || E'\n' || left(new.result, 80), 'job', new.id::text);
  end if;
  return new;
exception when others then
  raise warning '알림 만들기 실패: %', sqlerrm;
  return new;
end $$;
drop trigger if exists nt_jobs_t on public.jobs;
create trigger nt_jobs_t after insert or update on public.jobs for each row execute function public.nt_jobs();

-- 6) 상담(DB) 배정 → 영업
create or replace function public.nt_leads() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.sales is not null and (tg_op = 'INSERT' or new.sales is distinct from old.sales) then
    perform public.nt_add(new.sales, 'lead', '새 DB 배정', coalesce(nullif(new.biz_name,''), '(업장명 없음)') || case when new.address <> '' then ' · ' || left(new.address, 30) else '' end, 'lead', new.id::text);
  end if;
  return new;
exception when others then
  raise warning '알림 만들기 실패: %', sqlerrm;
  return new;
end $$;
drop trigger if exists nt_leads_t on public.leads;
create trigger nt_leads_t after insert or update of sales on public.leads for each row execute function public.nt_leads();

-- 7) 신규 계약
create or replace function public.nt_contracts() returns trigger
language plpgsql security definer set search_path = public as $$
declare who text := public.nt_name(auth.uid());
begin
  perform public.nt_office('contract', '신규 계약', coalesce((select name from public.customers where id = new.customer_id), '') || case when who <> '' then ' (' || who || ')' else '' end, 'contract', new.id::text);
  return new;
exception when others then
  raise warning '알림 만들기 실패: %', sqlerrm;
  return new;
end $$;
drop trigger if exists nt_contracts_t on public.contracts;
create trigger nt_contracts_t after insert on public.contracts for each row execute function public.nt_contracts();

-- 8) 입금 입력 (계약 입금 · 작업 입금)
create or replace function public.nt_pay() returns trigger
language plpgsql security definer set search_path = public as $$
declare who text := public.nt_name(auth.uid()); nm text; rt text; ri text;
begin
  if tg_table_name = 'payments' then
    select c.name into nm from public.contracts k join public.customers c on c.id = k.customer_id where k.id = new.contract_id; rt := 'contract'; ri := new.contract_id::text;
  else
    select coalesce(nullif(j.customer_name,''), '') into nm from public.jobs j where j.id = new.job_id; rt := 'job'; ri := new.job_id::text;
  end if;
  perform public.nt_office('pay', '입금 입력', coalesce(nm,'') || ' · ' || to_char(new.amount, 'FM999,999,999,990') || '원' || case when who <> '' then ' (' || who || ')' else '' end, rt, ri);
  return new;
exception when others then
  raise warning '알림 만들기 실패: %', sqlerrm;
  return new;
end $$;
drop trigger if exists nt_pay_t on public.payments;
create trigger nt_pay_t after insert on public.payments for each row execute function public.nt_pay();
drop trigger if exists nt_jpay_t on public.job_payments;
create trigger nt_jpay_t after insert on public.job_payments for each row execute function public.nt_pay();

-- 9) 사진 올림 (같은 고객은 10분에 한 번만)
create or replace function public.nt_files() returns trigger
language plpgsql security definer set search_path = public as $$
declare who text := public.nt_name(auth.uid()); nm text;
begin
  if auth.uid() is null or public.nt_is_office(auth.uid()) then return new; end if;
  if exists (select 1 from public.notifications where kind = 'photo' and ref_id = new.customer_id::text and actor = auth.uid() and created_at > now() - interval '10 minutes') then return new; end if;
  select name into nm from public.customers where id = new.customer_id;
  perform public.nt_office('photo', '사진 올림 · ' || new.kind, coalesce(nm,'') || case when who <> '' then ' (' || who || ')' else '' end,
    case when new.job_id is not null then 'job' else 'customer' end, coalesce(new.job_id::text, new.customer_id::text));
  return new;
exception when others then
  raise warning '알림 만들기 실패: %', sqlerrm;
  return new;
end $$;
drop trigger if exists nt_files_t on public.customer_files;
create trigger nt_files_t after insert on public.customer_files for each row execute function public.nt_files();

-- 10) 알림이 생기면 푸시 보내기 (send-push 함수 호출)
create extension if not exists pg_net;
create or replace function public.nt_push() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if exists (select 1 from public.push_subs where user_id = new.user_id) then
    perform net.http_post(
      url := 'https://ypmsxayelopfndjagdsw.supabase.co/functions/v1/send-push',
      headers := jsonb_build_object('Content-Type', 'application/json', 'x-push-token', (select token from public.push_cfg where id = 1)),
      body := jsonb_build_object('id', new.id),
      timeout_milliseconds := 20000);
  end if;
  return new;
exception when others then
  raise warning '알림 만들기 실패: %', sqlerrm;
  return new;
end $$;
drop trigger if exists nt_push_t on public.notifications;
create trigger nt_push_t after insert on public.notifications for each row execute function public.nt_push();

-- 11) 시험 알림 (나에게)
create or replace function public.notify_test() returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.is_staff() then raise exception '직원만 쓸 수 있습니다'; end if;
  insert into public.notifications(user_id, kind, title, body) values (auth.uid(), 'test', '시험 알림', '이 기기에서 알림을 받을 수 있습니다.');
end $$;
grant execute on function public.notify_test() to authenticated;

-- 12) 90일 지난 알림 정리 (매일 새벽 4시)
create extension if not exists pg_cron;
select cron.schedule('hiclean-notif-clean', '0 19 * * *', $$delete from public.notifications where created_at < now() - interval '90 days'$$);
