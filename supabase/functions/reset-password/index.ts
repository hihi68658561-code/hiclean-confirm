// 하이클린 업무관리 · 직원 비밀번호 초기화 (관리자 전용)
// Supabase > Edge Functions 에 이름 'reset-password' 로 배포합니다. ("Verify JWT"는 켜 둔 채로 두세요)
// 관리자가 로그인한 상태로 {user_id, password}를 보내면 그 직원의 비밀번호를 바꿉니다.
// 관리용 비밀 키는 Supabase가 함수에 자동으로 넣어 주는 값을 씁니다 (따로 넣을 것 없음).
import { createClient } from "jsr:@supabase/supabase-js@2";

const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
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
  if (req.method !== "POST") return json({ ok: true, v: 1 });
  try {
    const db = createClient(Deno.env.get("SUPABASE_URL")!, serviceKey(), { auth: { persistSession: false, autoRefreshToken: false } });
    const jwt = (req.headers.get("Authorization") || "").replace(/^Bearer\s+/i, "");
    const { data: u } = await db.auth.getUser(jwt);
    if (!u?.user) return json({ error: "로그인이 필요합니다" }, 401);
    const { data: me } = await db.from("staff").select("role,active").eq("user_id", u.user.id).maybeSingle();
    if (!me?.active || me.role !== "admin") return json({ error: "관리자만 할 수 있습니다" }, 403);
    const { user_id, password } = await req.json().catch(() => ({}));
    if (!user_id || typeof password !== "string") return json({ error: "직원과 새 비밀번호를 넣어 주세요" }, 400);
    if (password.length < 8) return json({ error: "비밀번호는 8자 이상이어야 합니다" }, 400);
    if (user_id === u.user.id) return json({ error: "내 비밀번호는 ‘비밀번호 변경’에서 바꾸세요" }, 400);
    const { data: st } = await db.from("staff").select("user_id,name").eq("user_id", user_id).maybeSingle();
    if (!st) return json({ error: "직원 목록에 없는 계정입니다" }, 404);
    const { error } = await db.auth.admin.updateUserById(user_id, { password });
    if (error) return json({ error: "바꾸지 못했습니다: " + error.message }, 400);
    return json({ ok: true, name: st.name });
  } catch (e) {
    return json({ error: "오류: " + ((e as Error)?.message || String(e)) }, 500);
  }
});
