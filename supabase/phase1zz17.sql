-- 1단계-zz17: 영업팀 일정표 (영업 방문 · 결제 · 기타 약속). 여러 번 실행해도 괜찮음
-- 영업 계정은 본인 일정만 보고 · 쓰고, 관리자 · 사무실(추가 역할 포함)은 전체

create table if not exists public.sales_events (
  id          uuid primary key default gen_random_uuid(),
  day         date not null,
  user_id     uuid not null,
  kind        text not null default '방문',
  time_text   text not null default '',
  biz_name    text not null default '',
  address     text not null default '',
  customer_id uuid references public.customers(id) on delete set null,
  result      text not null default '',
  memo        text not null default '',
  created_by  uuid default auth.uid(),
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now()
);
create index if not exists sales_events_day on public.sales_events (day);
create index if not exists sales_events_user on public.sales_events (user_id, day);
alter table public.sales_events enable row level security;

drop policy if exists sev_sel on public.sales_events;
drop policy if exists sev_ins on public.sales_events;
drop policy if exists sev_upd on public.sales_events;
drop policy if exists sev_del on public.sales_events;
create policy sev_sel on public.sales_events for select to authenticated using (public.hist_office() or user_id = auth.uid());
create policy sev_ins on public.sales_events for insert to authenticated with check (public.hist_office() or user_id = auth.uid());
create policy sev_upd on public.sales_events for update to authenticated using (public.hist_office() or user_id = auth.uid()) with check (public.hist_office() or user_id = auth.uid());
create policy sev_del on public.sales_events for delete to authenticated using (public.hist_office() or user_id = auth.uid());
revoke all on public.sales_events from anon;
grant select, insert, update, delete on public.sales_events to authenticated;

-- 수정 이력에도 기록
drop trigger if exists zz_log_change on public.sales_events;
create trigger zz_log_change after insert or update or delete on public.sales_events for each row execute function public.log_change();
