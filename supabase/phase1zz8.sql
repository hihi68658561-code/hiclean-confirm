-- 1단계-zz8: 매일 자동 백업 (phase1zz7.sql 다음에 실행)
-- 먼저 Edge Function 'daily-backup'을 배포(Verify JWT 끔)한 뒤 이 SQL을 실행하세요.
-- 매일 새벽 3시(한국 시간)에 전체 자료를 엑셀로 만들어 비공개 저장공간 'backups'에 30일치 보관합니다.

-- 1) 설정·연결 키 (직원 화면에서는 직접 못 읽고, 관리자만 함수로 봄)
create table if not exists public.backup_cfg (
  id int primary key default 1 check (id = 1),
  token text not null,
  last_at timestamptz, last_name text not null default '', last_rows int not null default 0
);
alter table public.backup_cfg enable row level security;
revoke all on public.backup_cfg from anon, authenticated;
insert into public.backup_cfg(id, token) values (1, replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', '')) on conflict (id) do nothing;

create or replace function public.backup_info(p_reset boolean default false) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare r public.backup_cfg;
begin
  if not public.is_admin() then raise exception '관리자만 볼 수 있습니다'; end if;
  if p_reset then update public.backup_cfg set token = replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', '') where id = 1; end if;
  select * into r from public.backup_cfg where id = 1;
  return jsonb_build_object('token', r.token, 'last_at', r.last_at, 'last_name', r.last_name, 'last_rows', r.last_rows);
end $$;
revoke execute on function public.backup_info(boolean) from public, anon;
grant execute on function public.backup_info(boolean) to authenticated;

-- 2) 백업 저장공간 (비공개, 파일 1개 최대 200MB). 내려받기·지우기는 관리자만, 만들기는 함수만
insert into storage.buckets (id, name, public, file_size_limit)
values ('backups', 'backups', false, 209715200)
on conflict (id) do update set public = false, file_size_limit = excluded.file_size_limit;
drop policy if exists backups_select on storage.objects;
drop policy if exists backups_delete on storage.objects;
create policy backups_select on storage.objects for select to authenticated using (bucket_id = 'backups' and public.is_admin());
create policy backups_delete on storage.objects for delete to authenticated using (bucket_id = 'backups' and public.is_admin());

-- 3) 매일 새벽 3시(한국) = 18시(UTC)에 함수 호출
create extension if not exists pg_cron;
create extension if not exists pg_net;
select cron.schedule(
  'hiclean-daily-backup',
  '0 18 * * *',
  $job$
  select net.http_post(
    url := 'https://ypmsxayelopfndjagdsw.supabase.co/functions/v1/daily-backup',
    headers := jsonb_build_object('Content-Type', 'application/json', 'x-backup-token', (select token from public.backup_cfg where id = 1)),
    body := '{"action":"run"}'::jsonb,
    timeout_milliseconds := 300000
  );
  $job$
);
