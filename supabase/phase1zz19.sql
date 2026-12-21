-- 일정표 참조 메모를 팀별로 나눔: team='sales'는 영업팀 일정표 전용, 비어 있으면(기존 메모 포함) 설치팀
alter table public.schedule_notes add column if not exists team text;
