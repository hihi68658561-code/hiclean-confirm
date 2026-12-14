// 하이클린 업무관리 · 앱 푸시 보내기
// Supabase > Edge Functions 에 이름 'send-push' 로 배포합니다. (배포할 때 "Verify JWT"는 끕니다)
// Secrets 에 넣을 것 (설정 > 알림 > 「푸시 키 만들기」에서 만든 값):
//   VAPID_PUBLIC_KEY, VAPID_PRIVATE_KEY, VAPID_SUBJECT
// 하는 일
//  - GET  ?action=key : 화면이 알림 받기를 등록할 때 쓰는 공개 키를 돌려줌 (비밀 아님)
//  - POST {id}        : 알림 한 건을 그 사람의 모든 기기로 보냄 (DB가 x-push-token 과 함께 호출)
//                       더 이상 없는 기기(404·410)는 목록에서 지움
import { createClient } from "jsr:@supabase/supabase-js@2";
import webpush from "npm:web-push@3.6.7";

const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type, x-push-token",
  "Access-Control-Allow-Methods": "GET, POST, OPTIONS",
};
const json = (b: unknown, status = 200) => new Response(JSON.stringify(b), { status, headers: { ...CORS, "Content-Type": "application/json" } });

function serviceKey(): string {
  const k = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (k) return k;
  try { const o = JSON.parse(Deno.env.get("SUPABASE_SECRET_KEYS") || "{}"); const v = Object.values(o)[0]; if (typeof v === "string") return v; } catch { /* */ }
  return "";
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });
  const PUB = Deno.env.get("VAPID_PUBLIC_KEY") || "", PRIV = Deno.env.get("VAPID_PRIVATE_KEY") || "", SUBJ = Deno.env.get("VAPID_SUBJECT") || "mailto:admin@hiclean365.com";
  const url = new URL(req.url);
  if (req.method === "GET") {
    if (url.searchParams.get("action") === "key") return json({ ok: !!(PUB && PRIV), key: PUB });
    return json({ ok: true, v: 1 });
  }
  try {
    if (!PUB || !PRIV) return json({ error: "VAPID 키가 Secrets에 없습니다" }, 500);
    const db = createClient(Deno.env.get("SUPABASE_URL")!, serviceKey(), { auth: { persistSession: false, autoRefreshToken: false } });
    const tk = req.headers.get("x-push-token") || "";
    const { data: cfg } = await db.from("push_cfg").select("token").eq("id", 1).maybeSingle();
    if (!tk || !cfg?.token || tk !== cfg.token) return json({ error: "권한이 없습니다" }, 401);
    const { id } = await req.json().catch(() => ({ id: "" }));
    if (!id) return json({ error: "id 없음" }, 400);
    const { data: n } = await db.from("notifications").select("*").eq("id", id).maybeSingle();
    if (!n) return json({ error: "알림 없음" }, 404);
    const { data: subs } = await db.from("push_subs").select("*").eq("user_id", n.user_id);
    const { count } = await db.from("notifications").select("id", { count: "exact", head: true }).eq("user_id", n.user_id).is("read_at", null);
    webpush.setVapidDetails(SUBJ, PUB, PRIV);
    const payload = JSON.stringify({ title: n.title, body: n.body, tag: n.ref_type && n.ref_id ? n.ref_type + ":" + n.ref_id : n.id, url: "./?n=" + n.id, badge: count || 0 });
    let ok = 0, gone = 0, fail = 0;
    for (const s of subs || []) {
      try {
        await webpush.sendNotification({ endpoint: s.endpoint, keys: { p256dh: s.p256dh, auth: s.auth } }, payload, { TTL: 60 * 60 * 24, urgency: "high" });
        ok++;
      } catch (e) {
        const sc = (e as { statusCode?: number })?.statusCode;
        if (sc === 404 || sc === 410) { await db.from("push_subs").delete().eq("endpoint", s.endpoint); gone++; } else fail++;
      }
    }
    return json({ ok: true, sent: ok, gone, fail });
  } catch (e) {
    return json({ error: "푸시 오류: " + ((e as Error)?.message || String(e)) }, 500);
  }
});
