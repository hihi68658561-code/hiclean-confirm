-- 1단계-zz7: 공지사항 > 자료실 (파일 올리고 내려받기) — phase1zz6.sql 다음에 실행
create table if not exists public.library_files (
  id          uuid primary key default gen_random_uuid(),
  title       text not null default '',
  category    text not null default '',
  memo        text not null default '',
  path        text not null,                 -- 저장공간(library) 안의 위치
  file_name   text not null default '',      -- 원래 파일 이름 (내려받을 때 이 이름)
  size        bigint not null default 0,
  mime        text not null default '',
  by_name     text not null default '',
  created_by  uuid default auth.uid(),
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now()
);
create index if not exists library_files_created_idx on public.library_files(created_at desc);
drop trigger if exists library_files_touch on public.library_files;
create trigger library_files_touch before update on public.library_files for each row execute function public.touch_updated();
alter table public.library_files enable row level security;
drop policy if exists lib_select on public.library_files;
drop policy if exists lib_write on public.library_files;
-- 보기·내려받기: 모든 직원 / 올리기·고치기·지우기: 사무실·관리자
create policy lib_select on public.library_files for select to authenticated using ((select public.is_staff()));
create policy lib_write on public.library_files for all to authenticated using ((select public.is_office())) with check ((select public.is_office()));
revoke all on public.library_files from anon;
grant select, insert, update, delete on public.library_files to authenticated;

-- 자료실 저장공간 (비공개, 파일 1개 최대 50MB, 종류 제한 없음)
insert into storage.buckets (id, name, public, file_size_limit)
values ('library', 'library', false, 52428800)
on conflict (id) do update set public = false, file_size_limit = excluded.file_size_limit;
drop policy if exists library_select on storage.objects;
drop policy if exists library_insert on storage.objects;
drop policy if exists library_delete on storage.objects;
create policy library_select on storage.objects for select to authenticated using (bucket_id = 'library' and public.is_staff());
create policy library_insert on storage.objects for insert to authenticated with check (bucket_id = 'library' and public.is_office());
create policy library_delete on storage.objects for delete to authenticated using (bucket_id = 'library' and public.is_office());
