-- 1단계-zz10: 고객 사진 종류에 '업장사진' 추가 (phase1zz9.sql 다음에 실행)
alter table public.customer_files drop constraint if exists customer_files_kind_check;
alter table public.customer_files add constraint customer_files_kind_check
  check (kind in ('계약서','확인서','설치사진','철거사진','A/S사진','사업자등록증','업장사진','채권','기타'));
