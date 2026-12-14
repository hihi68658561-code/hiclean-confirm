// 하이클린 업무관리 · 앱 설치용 서비스 워커
// 화면이나 자료를 저장(캐시)하지 않습니다. 항상 최신 화면과 자료를 서버에서 받아 옵니다.
// (브라우저 임시 저장도 건너뛰어 업데이트가 바로 보이게 함)
// 인터넷이 끊겼을 때만 안내 화면을 보여 줍니다.
self.addEventListener("install", () => self.skipWaiting());
self.addEventListener("activate", (e) => e.waitUntil(self.clients.claim()));
self.addEventListener("fetch", (e) => {
  if (e.request.mode !== "navigate") return;
  e.respondWith(
    fetch(e.request, { cache: "no-store" }).catch(() =>
      new Response(
        '<!doctype html><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>하이클린 업무관리</title>' +
          '<body style="font-family:sans-serif;display:grid;place-items:center;min-height:90vh;text-align:center;color:#333">' +
          '<div><h2>인터넷에 연결되어 있지 않습니다</h2><p>연결을 확인한 뒤 다시 시도해 주세요.</p>' +
          '<button onclick="location.reload()" style="padding:10px 24px;font-size:16px;border:0;border-radius:8px;background:#1f5fae;color:#fff">다시 시도</button></div></body>',
        { headers: { "Content-Type": "text/html; charset=utf-8" } }
      )
    )
  );
});

// ── 앱 푸시 알림 ──
// 알림이 오면 화면에 띄우고, 누르면 프로그램을 열어 해당 건을 보여 줍니다.
self.addEventListener("push", (e) => {
  let d = {};
  try { d = e.data ? e.data.json() : {}; } catch (_) { d = { title: "하이클린 업무관리", body: e.data ? e.data.text() : "" }; }
  const title = d.title || "하이클린 업무관리";
  e.waitUntil((async () => {
    if (self.navigator && self.navigator.setAppBadge && d.badge) { try { await self.navigator.setAppBadge(d.badge); } catch (_) {} }
    await self.registration.showNotification(title, { body: d.body || "", tag: d.tag || undefined, renotify: !!d.tag, icon: "icon-192.png", badge: "icon-192.png", data: { url: d.url || "./" } });
    const cs = await self.clients.matchAll({ type: "window", includeUncontrolled: true });
    cs.forEach((c) => c.postMessage({ hcPush: 1 }));
  })());
});
self.addEventListener("notificationclick", (e) => {
  e.notification.close();
  const url = new URL((e.notification.data && e.notification.data.url) || "./", self.registration.scope).href;
  e.waitUntil((async () => {
    const cs = await self.clients.matchAll({ type: "window", includeUncontrolled: true });
    for (const c of cs) {
      if (c.url.startsWith(self.registration.scope)) { try { await c.focus(); } catch (_) {} c.postMessage({ hcOpen: url }); return; }
    }
    await self.clients.openWindow(url);
  })());
});
