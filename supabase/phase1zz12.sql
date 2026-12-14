-- 1단계-zz12: A/S 입고수리 (phase1zz11.sql 다음에 실행 · 여러 번 실행해도 괜찮음)
-- 회수 → 입고수리(수리 중) → 재설치 방문일 지정(배정) → 완료  를 한 건으로 관리합니다.

-- 1) 상태 '입고수리' 추가
alter table public.jobs drop constraint if exists jobs_status_check;
alter table public.jobs add constraint jobs_status_check check (status in ('접수','배정','보류','입고수리','완료','취소'));

-- 2) 회수일 · 회수 방문 시간 · 회수 간 기사 (일정표의 회수한 날에 ‘입고수리’로 남김)
alter table public.jobs add column if not exists pickup_date date;
alter table public.jobs add column if not exists pickup_time text not null default '';
alter table public.jobs add column if not exists pickup_end text not null default '';
alter table public.jobs add column if not exists pickup_techs uuid[] not null default '{}';

-- 3) 알림: 입고수리(회수) → 사무실, 재설치 배정·일정 → 기사 (phase1zz11.sql을 실행한 경우에만)
create or replace function public.nt_jobs() returns trigger
language plpgsql security definer set search_path = public as $$
declare u uuid; nm text := coalesce(nullif(new.customer_name,''), '(업체명 없음)'); kl text := public.nt_kind(new.kind); who text := public.nt_name(auth.uid());
        oldt uuid[] := case when tg_op = 'UPDATE' then old.techs else '{}'::uuid[] end;
begin
  -- 기사: 새 배정
  foreach u in array coalesce(new.techs, '{}') loop
    if not (u = any(oldt)) and new.status not in ('완료','취소') then
      perform public.nt_add(u, 'assign', case when new.pickup_date is not null then '재설치 배정 · ' else '새 배정 · ' end || kl, nm || ' · ' || public.nt_when(new.visit_date, new.visit_time), 'job', new.id::text);
    end if;
  end loop;
  if tg_op = 'INSERT' then
    perform public.nt_office('new_job', '신규접수 · ' || kl, nm || case when who <> '' then ' (' || who || ')' else '' end, 'job', new.id::text);
    return new;
  end if;
  -- 기사: 일정 변경 (이미 배정돼 있던 사람만)
  if (new.visit_date is distinct from old.visit_date or new.visit_time is distinct from old.visit_time) and new.status not in ('완료','취소') then
    foreach u in array coalesce(new.techs, '{}') loop
      if u = any(oldt) then perform public.nt_add(u, 'resched', case when new.pickup_date is not null then '재설치 일정 · ' else '일정 변경 · ' end || kl, nm || ' · ' || public.nt_when(new.visit_date, new.visit_time), 'job', new.id::text); end if;
    end loop;
  end if;
  -- 취소
  if new.status = '취소' and old.status is distinct from '취소' then
    foreach u in array coalesce(old.techs, '{}') loop
      perform public.nt_add(u, 'cancel', '작업 취소 · ' || kl, nm, 'job', new.id::text);
    end loop;
    perform public.nt_office('cancel', '취소 처리 · ' || kl, nm || case when who <> '' then ' (' || who || ')' else '' end, 'job', new.id::text);
  -- 입고수리 (회수)
  elsif new.status = '입고수리' and old.status is distinct from '입고수리' then
    perform public.nt_office('pickup', '입고수리 (회수) · ' || kl, nm || case when who <> '' then ' (' || who || ')' else '' end
      || case when coalesce(new.result,'') <> '' then E'\n' || left(new.result, 80) else '' end, 'job', new.id::text);
  -- 완료
  elsif new.status = '완료' and old.status is distinct from '완료' then
    perform public.nt_office('done', '완료 · ' || kl, nm || case when who <> '' then ' (' || who || ')' else '' end
      || case when coalesce(new.result,'') <> '' then E'\n' || left(new.result, 80) else '' end, 'job', new.id::text);
  -- 처리 내용 작성·수정
  elsif coalesce(new.result,'') <> '' and new.result is distinct from old.result then
    perform public.nt_office('result', '처리 내용 · ' || kl, nm || case when who <> '' then ' (' || who || ')' else '' end || E'\n' || left(new.result, 80), 'job', new.id::text);
  end if;
  return new;
exception when others then
  raise warning '알림 만들기 실패: %', sqlerrm;
  return new;
end $$;
drop trigger if exists nt_jobs_t on public.jobs;
create trigger nt_jobs_t after insert or update on public.jobs for each row execute function public.nt_jobs();

