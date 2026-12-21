-- 1단계-zz18: 영업 일정 ↔ DB관리 상담 연결 (DB 상담 창의 '방문일정'). 여러 번 실행해도 괜찮음
alter table public.sales_events add column if not exists lead_id uuid references public.leads(id) on delete set null;
create index if not exists sales_events_lead on public.sales_events (lead_id);
