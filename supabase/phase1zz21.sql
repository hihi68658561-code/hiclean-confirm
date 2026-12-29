-- DB관리 판매구분 칸 (구매·무료체험·무상증정·무상임대·경품·양도). 고객과 연결된 건은 앱이 계약 구분을 보여줌
alter table public.leads add column if not exists sale_type text not null default '';
