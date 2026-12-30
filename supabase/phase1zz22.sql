-- 작업 상태에 '배정대기' 추가 (접수 → 배정대기 → 배정)
alter table public.jobs drop constraint if exists jobs_status_check;
alter table public.jobs add constraint jobs_status_check check (status = any (array['접수','배정대기','배정','보류','입고수리','완료','취소']));
