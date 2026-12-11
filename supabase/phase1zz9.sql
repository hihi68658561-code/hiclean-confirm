-- 1단계-zz9: 자동 백업 — 엑셀 시트 내용을 DB에서 직접 만들기 (phase1zz8.sql 다음에 실행)
-- 함수(daily-backup)의 계산 한도(546 오류)를 넘지 않도록, 무거운 작업을 DB가 대신 합니다.
-- 이 SQL을 실행한 뒤 daily-backup 함수 코드도 새 버전으로 다시 배포하세요.

create or replace function public.bk_col(i int) returns text language plpgsql immutable as $$
declare s text := ''; m int;
begin
  while i > 0 loop m := (i - 1) % 26; s := chr(65 + m) || s; i := (i - m - 1) / 26; end loop;
  return s;
end $$;

create or replace function public.bk_cell(v jsonb, c int, r bigint) returns text language sql immutable as $$
  select case
    when v is null or jsonb_typeof(v) = 'null' then ''
    when jsonb_typeof(v) = 'number' then '<c r="' || public.bk_col(c) || r || '"><v>' || v::text || '</v></c>'
    when jsonb_typeof(v) = 'boolean' then '<c r="' || public.bk_col(c) || r || '" t="b"><v>' || case when v::text = 'true' then '1' else '0' end || '</v></c>'
    else '<c r="' || public.bk_col(c) || r || '" t="inlineStr"><is><t xml:space="preserve">' ||
      replace(replace(replace(replace(regexp_replace(
        case when length(x.s) > 32000 then left(x.s, 32000) || '…(엑셀 칸 길이 제한으로 잘림)' else x.s end,
        E'[\\x01-\\x08\\x0B\\x0C\\x0E-\\x1F]', '', 'g'), '&', '&amp;'), '<', '&lt;'), '>', '&gt;'), '"', '&quot;') ||
      '</t></is></c>'
  end
  from (select case when jsonb_typeof(v) = 'string' then v #>> '{}' else v::text end as s) x
$$;

-- 표 하나를 엑셀 시트(XML)로. 없는 표면 n = -1
create or replace function public.backup_sheet(p_table text) returns table(n int, xml text)
language plpgsql security definer set search_path = public, pg_temp as $$
declare cols text[]; hdr text; body text; cnt int;
begin
  select array_agg(column_name::text order by ordinal_position) into cols
  from information_schema.columns where table_schema = 'public' and table_name = p_table;
  if cols is null then n := -1; xml := ''; return next; return; end if;
  select '<row r="1">' || string_agg('<c r="' || public.bk_col(i::int) || '1" t="inlineStr"><is><t>' || nm || '</t></is></c>', '' order by i) || '</row>'
    into hdr from unnest(cols) with ordinality u(nm, i);
  execute format($q$
    select count(*)::int, coalesce(string_agg(x, '' order by rn), '') from (
      select rn, '<row r="' || (rn + 1) || '">' ||
        coalesce((select string_agg(public.bk_cell(j -> u.nm, u.i::int, rn + 1), '' order by u.i) from unnest($1) with ordinality u(nm, i)), '') || '</row>' as x
      from (select row_number() over () as rn, to_jsonb(t) as j from public.%I t) s
    ) z $q$, p_table) into cnt, body using cols;
  n := cnt;
  xml := '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetData>'
         || hdr || body || '</sheetData></worksheet>';
  return next;
end $$;
revoke execute on function public.backup_sheet(text) from public, anon, authenticated;
grant execute on function public.backup_sheet(text) to service_role;
