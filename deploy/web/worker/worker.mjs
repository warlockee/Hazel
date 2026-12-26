// hazel.direct / get.hazel.direct 的网页都由这个 Cloudflare Worker（hazel-direct-web）直接给出。
// 安装包、版本清单、安装脚本、iPhone 登记这些不在表里的地址，原样交给源站（deploy/web/nginx.conf）。
// pages / assets 由 build.mjs 从 deploy/web/site 生成。文本只存压缩过的一份，不收 gzip 的客户端现场解开。
import { pages, assets } from "./manifest.mjs";

const CSP = "default-src 'none'; script-src 'self'; style-src 'self' 'unsafe-inline'; img-src 'self' data: https://get.hazel.direct; font-src 'self'; connect-src 'self'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'";

function takesGzip(request) {
  const offered = request.cf?.clientAcceptEncoding ?? request.headers.get("accept-encoding") ?? "";
  return offered.toLowerCase().split(",").some((item) => {
    const [name, ...params] = item.trim().split(";");
    if (name.trim() !== "gzip") return false;
    const q = params.map((s) => s.trim()).find((s) => s.startsWith("q="));
    return !q || parseFloat(q.slice(2)) > 0;
  });
}

// 分享页和网页片库：视频从直连通道来，经本页的 Service Worker（同源）或 blob 交给播放器；只多连一个牵线服务
const CSP_S = CSP.replace("img-src 'self' data: https://get.hazel.direct", "img-src 'self' data: blob:").replace("connect-src 'self'", "connect-src 'self' https://signal.hazel.direct; media-src 'self' blob:; worker-src 'self'").replace("form-action 'none'", "form-action 'self'");

export default {
  fetch(request, env, ctx) {
    ctx.passThroughOnException();
    const url = new URL(request.url);
    // 分享页的牵线：转给牵线服务，省得对方的浏览器再单独连一次
    if (url.pathname === "/signal" && request.method === "POST" && pages.has(url.hostname)) return fetch("https://signal.hazel.direct/web" + url.search, { method: "POST", body: request.body, headers: { "content-type": "application/json", "x-hazel-client": request.headers.get("cf-connecting-ip") || "" } }); // 限流要按真正的来源算
    const f = pages.get(url.hostname)?.get(url.pathname) ?? (pages.has(url.hostname) ? assets.get(url.pathname) : undefined);
    if (!f || (request.method !== "GET" && request.method !== "HEAD")) return fetch(request);
    if (url.protocol === "http:") { url.protocol = "https:"; return Response.redirect(url.href, 302); }
    const headers = {
      "Content-Type": f.type,
      "Cache-Control": f.gzip ? "public, no-cache, no-transform" : "public, max-age=3600, no-transform",
      "Vary": "Accept-Encoding",
      "ETag": `W/"${f.tag}"`,
      "Content-Security-Policy": url.pathname === "/s" || url.pathname.startsWith("/s/") ? CSP_S : CSP,
      "X-Content-Type-Options": "nosniff",
      "X-Frame-Options": "DENY",
      "Referrer-Policy": "no-referrer",
      "Permissions-Policy": "camera=(), microphone=(), geolocation=()",
    };
    const known = (request.headers.get("if-none-match") || "").split(",").map((s) => s.trim().replace(/^W\//, ""));
    if (known.includes("*") || known.includes(`"${f.tag}"`)) return new Response(null, { status: 304, headers });
    const asIs = f.gzip && takesGzip(request);
    if (asIs) headers["Content-Encoding"] = "gzip";
    if (request.method === "HEAD") return new Response(null, { headers, encodeBody: "manual" });
    const body = f.gzip && !asIs ? new Response(f.data).body.pipeThrough(new DecompressionStream("gzip")) : f.data;
    return new Response(body, { headers, encodeBody: "manual" });
  },
};
