-- 1단계-zz14: 직원별 메뉴·기능 권한 (phase1zz13.sql 다음에 실행 · 여러 번 실행해도 괜찮음)
-- 역할(관리자·사무실·영업·기사)이 허락한 범위 안에서, 직원마다 메뉴와 기능 버튼을 끌 수 있습니다.
-- 저장 값: {"메뉴·기능 키": false, ...}  (끈 것만 저장)

alter table public.staff add column if not exists perms jsonb not null default '{}';

create or replace function public.set_staff_perms(p_user uuid, p_perms jsonb) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.is_admin() then raise exception '관리자만 바꿀 수 있습니다'; end if;
  if jsonb_typeof(coalesce(p_perms,'{}'::jsonb)) <> 'object' then raise exception '권한 값이 올바르지 않습니다'; end if;
  update public.staff set perms = coalesce(p_perms,'{}'::jsonb) where user_id = p_user;
end $$;
revoke execute on function public.set_staff_perms(uuid, jsonb) from public, anon;
grant execute on function public.set_staff_perms(uuid, jsonb) to authenticated;
