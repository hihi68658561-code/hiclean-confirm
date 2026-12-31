-- 직원 서명(확인서 출장기사 칸에 찍힘): 본인이 등록, 관리자는 다른 직원 것도 등록·삭제 가능
alter table public.staff add column if not exists sign text not null default '';
create or replace function public.set_staff_sign(p_user uuid, p_sign text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if p_user is distinct from auth.uid() and not public.is_admin() then raise exception '본인 서명만 등록할 수 있습니다'; end if;
  if p_sign is not null and p_sign <> '' and (p_sign not like 'data:image/png;base64,%' or length(p_sign) > 300000) then
    raise exception '서명 이미지가 올바르지 않습니다'; end if;
  update public.staff set sign = coalesce(p_sign, '') where user_id = p_user;
end $$;
revoke all on function public.set_staff_sign(uuid, text) from public, anon;
grant execute on function public.set_staff_sign(uuid, text) to authenticated;
