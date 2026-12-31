-- 비활성 직원은 로그인 자체를 막음 (auth.users.banned_until), 다시 활성화하면 풀림
create or replace function public.staff_ban_sync() returns trigger
language plpgsql security definer set search_path = public, auth as $$
begin
  if new.user_id is null then return new; end if;
  if tg_op = 'INSERT' or new.active is distinct from old.active then
    if new.active then
      update auth.users set banned_until = null where id = new.user_id;
    else
      update auth.users set banned_until = 'infinity' where id = new.user_id;
      delete from auth.sessions where user_id = new.user_id;
    end if;
  end if;
  return new;
end $$;
revoke all on function public.staff_ban_sync() from public, anon, authenticated;
drop trigger if exists staff_ban_sync on public.staff;
create trigger staff_ban_sync after insert or update of active on public.staff
  for each row execute function public.staff_ban_sync();
update auth.users u set banned_until = 'infinity' from public.staff s where s.user_id = u.id and not s.active;
delete from auth.sessions a using public.staff s where s.user_id = a.user_id and not s.active;
