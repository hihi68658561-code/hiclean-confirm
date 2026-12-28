-- DB관리 진행상태 개편 (2026-12-28)
-- 새 상태: 방문전·방문완료·설치대기·미수·종결(판매)·보류/취소·철거 (미배정은 영업담당이 없으면 앱이 자동 표시)
-- 고객과 연결된 건은 앱이 계약 진행단계로 자동 표시하므로 저장값은 '설치대기'로 맞춤
begin;
update leads set status='종결(판매)' where customer_id is null and status in ('종결','오더') and replace(biz_name,' ','')='와플과커피';
update leads set status='보류/취소' where customer_id is null and status='오더' and replace(biz_name,' ','') like '큰엄마%';
update leads set status='보류/취소' where customer_id is null and status='종결';
update leads set status='방문전'   where customer_id is null and status='관리';
update leads set status='방문완료' where customer_id is null and status='방문';
update leads set status='설치대기' where customer_id is null and status='오더';
update leads set status='방문전'   where customer_id is null and coalesce(status,'')='' and (sales is not null or coalesce(sales_name,'')<>'');
update leads set status='설치대기' where customer_id is not null;
commit;
