-- 문자 보낸 기록: 사무실은 전부, 영업·A/S 기사는 본인이 보낸 것만
drop policy if exists sms_select on public.sms_logs;
create policy sms_select on public.sms_logs for select to authenticated
  using ((select is_office()) or created_by = (select auth.uid()));
