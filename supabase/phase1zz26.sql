-- A/S 기사 계정: 본인 배정 건 + 아직 안 끝난 작업(접수·배정대기·배정·보류·입고수리)의 고객 정보도 보이게
create or replace function public.my_customer_ids() returns setof uuid
language sql stable security definer set search_path = public as $$
  select x.id from public.customers x
   where (select public.is_staff()) and (x.owner = (select auth.uid()) or x.collector = (select auth.uid()))
  union
  select j.customer_id from public.jobs j
   where (select public.is_staff()) and (select auth.uid()) = any(j.techs)
  union
  select j.customer_id from public.jobs j
   where (select public.is_staff()) and (select public.my_role()) = 'tech'
     and j.customer_id is not null and j.status in ('접수','배정대기','배정','보류','입고수리')
$$;
