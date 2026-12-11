// 하이클린 업무관리 · 매일 자동 백업
// Supabase > Edge Functions 에 이름 'daily-backup' 으로 배포합니다. (배포할 때 "Verify JWT"는 끕니다)
// 하는 일
//  - 매일 새벽(pg_cron이 호출): 전체 자료를 엑셀 파일 하나로 만들어 비공개 저장공간 'backups'의 daily/ 에 넣고, 30일 지난 파일은 지움
//  - 사무실 PC(작업 스케줄러)가 호출: 가장 최근 백업 파일을 그대로 내려줌
//  - 관리자가 프로그램에서 '지금 백업': 로그인한 관리자만
// 호출 확인: 헤더 x-backup-token 이 DB(backup_cfg)의 값과 같거나, 로그인한 관리자여야 함
// 비밀 키는 Supabase가 함수에 자동으로 넣어 주는 값을 씀 (따로 넣을 것 없음)
import { createClient } from "jsr:@supabase/supabase-js@2";
import { zipSync, strToU8 } from "https://esm.sh/fflate@0.8.2";

// 가벼운 엑셀(xlsx) 만들기 — 함수 CPU 제한(2초) 안에 들도록 직접 작성
const esc=(s: string)=>s.replace(/[&<>"]/g,c=>(({"&":"&amp;","<":"&lt;",">":"&gt;",'"':"&quot;"} as Record<string,string>)[c])).replace(/[\x00-\x08\x0B\x0C\x0E-\x1F]/g,"");
function colName(i: number){let s="";i++;while(i){const m=(i-1)%26;s=String.fromCharCode(65+m)+s;i=(i-m-1)/26}return s}
function sheetXml(aoa: unknown[][]){const out=['<?xml version="1.0" encoding="UTF-8" standalone="yes"?><worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetData>'];
 for(let r=0;r<aoa.length;r++){const row=aoa[r] as unknown[];let x='<row r="'+(r+1)+'">';
  for(let c=0;c<row.length;c++){const v=row[c] as unknown;if(v===""||v==null)continue;const ref=colName(c)+(r+1);
   if(typeof v==="number"&&isFinite(v))x+='<c r="'+ref+'"><v>'+v+'</v></c>';else if(typeof v==="boolean")x+='<c r="'+ref+'" t="b"><v>'+(v?1:0)+'</v></c>';
   else x+='<c r="'+ref+'" t="inlineStr"><is><t xml:space="preserve">'+esc(String(v))+'</t></is></c>'}
  out.push(x+'</row>')}
 out.push('</sheetData></worksheet>');return out.join("")}
function buildXlsx(sheets: [string, unknown[][]][]){const f: Record<string, Uint8Array>={};const n=sheets.length;
 f["[Content_Types].xml"]=strToU8('<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>'+sheets.map((_,i)=>'<Override PartName="/xl/worksheets/sheet'+(i+1)+'.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>').join("")+'</Types>');
 f["_rels/.rels"]=strToU8('<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/></Relationships>');
 f["xl/workbook.xml"]=strToU8('<?xml version="1.0" encoding="UTF-8" standalone="yes"?><workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets>'+sheets.map((s,i)=>'<sheet name="'+esc(s[0])+'" sheetId="'+(i+1)+'" r:id="rId'+(i+1)+'"/>').join("")+'</sheets></workbook>');
 f["xl/_rels/workbook.xml.rels"]=strToU8('<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'+sheets.map((_,i)=>'<Relationship Id="rId'+(i+1)+'" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet'+(i+1)+'.xml"/>').join("")+'</Relationships>');
 sheets.forEach((s,i)=>{f["xl/worksheets/sheet"+(i+1)+".xml"]=strToU8(sheetXml(s[1]))});
 return zipSync(f,{level:1})}


const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type, x-backup-token",
  "Access-Control-Allow-Methods": "GET, POST, OPTIONS",
};
const json = (b: unknown, status = 200) => new Response(JSON.stringify(b), { status, headers: { ...CORS, "Content-Type": "application/json" } });

const TABLES: [string, string][] = [["customers","고객"],["contracts","계약"],["payments","계약 입금"],["jobs","작업(설치·AS)"],["job_payments","AS 입금"],["leads","상담(DB)"],["customer_files","고객 파일 목록"],["customer_grades","고객 등급"],
  ["sink_orders","싱크대 발주"],["sink_prices","싱크대 발주 금액"],["sink_price_list","싱크대 단가표"],["stock_units","제품 재고"],["stock_targets","재고 목표"],["stock_settings","재고 설정"],["wash_moves","수압식 이동"],
  ["schedule_notes","일정 메모"],["notices","공지"],["sms_logs","문자 기록"],["sms_templates","문자 문구"],["recv_cases","채권"],["recv_logs","채권 기록"],["bank_deposits","입금 문자"],["library_files","자료실 목록"],["staff","직원"],["settings","설정"]];
const KEEP_DAYS = 30;

function serviceKey(): string {
  const k = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (k) return k;
  try { const o = JSON.parse(Deno.env.get("SUPABASE_SECRET_KEYS") || "{}"); const v = Object.values(o)[0]; if (typeof v === "string") return v; } catch { /* */ }
  return "";
}
const kstDay = (d = new Date()) => new Date(d.getTime() + 9 * 3600e3).toISOString().slice(0, 10);

Deno.serve(async (req) => {
  try { return await handle(req); } catch (e) { return json({ error: "백업 중 오류: " + ((e as Error)?.message || String(e)) }, 500); }
});

async function handle(req: Request): Promise<Response> {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });
  const URL_ = Deno.env.get("SUPABASE_URL")!, KEY = serviceKey();
  if (!KEY) return json({ error: "함수에 관리용 키가 없습니다 (Supabase 설정 확인)" }, 500);
  const db = createClient(URL_, KEY, { auth: { persistSession: false, autoRefreshToken: false } });

  // 누가 불렀는지 확인
  const tk = req.headers.get("x-backup-token") || new URL(req.url).searchParams.get("token") || "";
  let who = "";
  if (tk) {
    const { data } = await db.from("backup_cfg").select("token").eq("id", 1).maybeSingle();
    if (data?.token && data.token === tk) who = "자동";
  }
  if (!who) {
    const jwt = (req.headers.get("Authorization") || "").replace(/^Bearer\s+/i, "");
    if (jwt && jwt.split(".").length === 3) {
      const { data: u } = await db.auth.getUser(jwt);
      if (u?.user) { const { data: st } = await db.from("staff").select("name,role,active").eq("user_id", u.user.id).maybeSingle(); if (st?.active && st.role === "admin") who = st.name || "관리자"; }
    }
  }
  if (!who) return json({ error: "권한이 없습니다" }, 401);

  const url = new URL(req.url);
  let action = url.searchParams.get("action") || "";
  if (req.method === "POST") { try { const b = await req.json(); action = b?.action || action; } catch { /* 본문 없음 */ } }
  action = action || "run";

  // 가장 최근 백업 파일 내려주기 (사무실 PC용)
  if (action === "latest") {
    const { data: ls, error } = await db.storage.from("backups").list("daily", { limit: 100, sortBy: { column: "name", order: "desc" } });
    if (error) return json({ error: error.message }, 500);
    const f = (ls || []).filter((x) => x.name.endsWith(".xlsx")).sort((a, b) => b.name.localeCompare(a.name))[0];
    if (!f) return json({ error: "아직 백업 파일이 없습니다" }, 404);
    const { data: blob, error: e2 } = await db.storage.from("backups").download("daily/" + f.name);
    if (e2 || !blob) return json({ error: e2?.message || "내려받지 못했습니다" }, 500);
    return new Response(blob, { headers: { ...CORS, "Content-Type": "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet", "Content-Disposition": `attachment; filename="${f.name}"`, "X-Backup-Name": f.name } });
  }

  // 백업 만들기
  const day = kstDay();
  const sum: unknown[][] = [["하이클린 업무관리 전체 백업 (매일 자동)"], ["만든 시각", new Date().toLocaleString("ko-KR", { timeZone: "Asia/Seoul" })], ["만든 사람", who], [], ["시트", "표 이름", "건수", "비고"]];
  const cell = (v: unknown) => { if (v == null) return ""; if (typeof v === "object") v = JSON.stringify(v); if (typeof v === "string" && v.length > 32000) v = v.slice(0, 32000) + "…(엑셀 칸 길이 제한으로 잘림)"; return v; };
  let total = 0; const sheets: [string, unknown[][]][] = [];
  for (const [t, label] of TABLES) {
    let rows: Record<string, unknown>[] = [], from = 0, err = "";
    for (;;) { const { data, error } = await db.from(t).select("*").range(from, from + 999); if (error) { err = error.message; break; } rows = rows.concat(data || []); if (!data || data.length < 1000) break; from += 1000; }
    if (err && !rows.length) { sum.push([label, t, "", /does not exist|find the table|schema cache/.test(err) ? "이 표는 아직 없음" : "읽지 못함: " + err]); continue; }
    const cols = [...new Set(rows.flatMap((r) => Object.keys(r)))];
    sheets.push([label.replace(/[\\/?*\[\]:]/g, " ").slice(0, 31), rows.length ? [cols, ...rows.map((r) => cols.map((c) => cell(r[c])))] : [["(자료 없음)"]]]);
    sum.push([label, t, rows.length, err ? "일부만 읽음: " + err : ""]); total += rows.length;
  }
  sum.push([], ["합계", "", total], [], ["※ 사진·확인서 파일 자체는 들어 있지 않습니다 (설정 > 사진 백업으로 따로 받으세요)."]);
  const buf = buildXlsx([["안내", sum], ...sheets]);
  const name = `hiclean_backup_${day}.xlsx`;
  const { error: upErr } = await db.storage.from("backups").upload("daily/" + name, buf, { contentType: "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet", upsert: true });
  if (upErr) return json({ error: "저장하지 못했습니다: " + upErr.message }, 500);

  // 오래된 파일 지우기
  const lim = kstDay(new Date(Date.now() - KEEP_DAYS * 86400e3));
  const { data: ls } = await db.storage.from("backups").list("daily", { limit: 1000 });
  const old = (ls || []).map((x) => x.name).filter((n) => { const m = n.match(/(\d{4}-\d{2}-\d{2})/); return m && m[1] < lim; });
  if (old.length) await db.storage.from("backups").remove(old.map((n) => "daily/" + n));
  await db.from("backup_cfg").update({ last_at: new Date().toISOString(), last_name: name, last_rows: total }).eq("id", 1);
  return json({ ok: true, name, rows: total, size: buf.byteLength, removed: old.length });
}
