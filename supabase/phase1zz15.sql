-- 1단계-zz15: 입금확인으로 들어간 계약 입금의 수단 '입금' → '현금', 결제방식이 비어 있으면 '현금' (여러 번 실행해도 괜찮음)
update public.payments set method = '현금' where method = '입금';

update public.contracts k set pay_method = '현금'
 where coalesce(k.pay_method,'') = ''
   and exists (select 1 from public.payments p where p.contract_id = k.id and p.method = '현금' and p.amount > 0)
   and not exists (select 1 from public.payments p where p.contract_id = k.id and p.method <> '현금');
