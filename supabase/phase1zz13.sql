-- 1단계-zz13: 철거 범위 · 싱크대 철거회수 (phase1zz12.sql 다음에 실행 · 여러 번 실행해도 괜찮음)

-- 1) 철거 작업: 범위(제품+싱크대 / 제품만 / 추가설치만) · 추가설치 건 · 회수할 싱크대와 처리(재사용·폐기)
alter table public.jobs add column if not exists remove_scope text not null default '';
alter table public.jobs add column if not exists remove_ref uuid;
alter table public.jobs add column if not exists remove_sinks jsonb not null default '{}';

-- 2) 싱크대 발주: 철거회수 기록 (원래 발주는 출고완료 그대로 두고 회수일·처리를 남김)
alter table public.sink_orders add column if not exists return_date date;
alter table public.sink_orders add column if not exists return_mode text not null default '';   -- 재사용 / 폐기
alter table public.sink_orders add column if not exists return_from uuid;                        -- 철거회수로 생긴 재고 줄 → 원래 발주
