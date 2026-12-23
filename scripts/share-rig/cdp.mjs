// 用 Chrome 的调试口开页面、跑脚本
export async function browser(port, host = "127.0.0.1") {
  let v; for (let i = 0; i < 80; i++) { try { v = await (await fetch(`http://${host}:${port}/json/version`)).json(); break; } catch { await sleep(150); } }
  if (!v) throw new Error("浏览器没起来 " + port);
  const ws = new WebSocket(v.webSocketDebuggerUrl.replace(/\/\/[^/]+/, `//${host}:${port}`)); await new Promise((r, n) => { ws.onopen = r; ws.onerror = n; });
  let id = 0; const wait = new Map();
  ws.onmessage = (e) => { const m = JSON.parse(e.data); if (m.id && wait.has(m.id)) { const [r, n] = wait.get(m.id); wait.delete(m.id); m.error ? n(new Error(m.error.message)) : r(m.result); } };
  const send = (method, params = {}, sessionId) => new Promise((r, n) => { wait.set(++id, [r, n]); ws.send(JSON.stringify({ id, method, params, sessionId })); });
  return {
    async page(url, before = "", then = "") { // before：网页自己的脚本之前先跑的一段
      const { browserContextId } = await send("Target.createBrowserContext"); // 每次都是全新的访客
      const { targetId } = await send("Target.createTarget", { url: "about:blank", browserContextId, width: 1280, height: 800 });
      const { sessionId } = await send("Target.attachToTarget", { targetId, flatten: true });
      await send("Page.enable", {}, sessionId); if (before) await send("Page.addScriptToEvaluateOnNewDocument", { source: before }, sessionId); await send("Page.navigate", { url: then || url }, sessionId);
      return {
        async eval(x) { const r = await send("Runtime.evaluate", { expression: x, awaitPromise: true, returnByValue: true, userGesture: true }, sessionId); if (r.exceptionDetails) throw new Error(r.exceptionDetails.exception?.description || r.exceptionDetails.text); return r.result.value; },
        async until(x, ms = 20000) { const t = Date.now(); while (Date.now() - t < ms) { try { const r = await this.eval(x); if (r) return r; } catch {} await sleep(50); } return null; },
        async shot() { return Buffer.from((await send("Page.captureScreenshot", { format: "png" }, sessionId)).data, "base64"); },
        go: (u) => send("Page.navigate", { url: u }, sessionId),
        view: async (width, height, mobile, tone) => { await send("Emulation.setDeviceMetricsOverride", { width, height, deviceScaleFactor: mobile ? 2 : 1, mobile }, sessionId); await send("Emulation.setEmulatedMedia", { features: [{ name: "prefers-color-scheme", value: tone }] }, sessionId); },
        async full() { const { cssContentSize: c } = await send("Page.getLayoutMetrics", {}, sessionId); return Buffer.from((await send("Page.captureScreenshot", { format: "png", captureBeyondViewport: true, clip: { x: 0, y: 0, width: c.width, height: Math.min(c.height, 2600), scale: 1 } }, sessionId)).data, "base64"); },
        async tap(sel) { // 真的鼠标点一下：唤起别的程序，浏览器只认真的点击
          await send("Page.bringToFront", {}, sessionId); await sleep(300); const [x, y] = await this.eval(`(()=>{const e=document.querySelector(${JSON.stringify(sel)});e.scrollIntoView({block:"center"});const r=e.getBoundingClientRect();return [r.x+r.width/2,r.y+r.height/2]})()`);
          for (const type of ["mousePressed", "mouseReleased"]) await send("Input.dispatchMouseEvent", { type, x, y, button: "left", clickCount: 1 }, sessionId);
        },
        close: () => send("Target.disposeBrowserContext", { browserContextId }),
      };
    }, close: () => ws.close(),
  };
}
export const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
export const med = (a) => { const b = [...a].sort((x, y) => x - y); return b.length ? b[Math.floor(b.length / 2)] : NaN; };
export const pct = (a, p) => { const b = [...a].sort((x, y) => x - y); return b.length ? b[Math.min(b.length - 1, Math.floor(b.length * p))] : NaN; };
