// 远程访问：启动并看管 hazel-net（Go 写的网络组件，源码在 /net），把它的状态提供给服务端其余部分。
//
// hazel-net 让配对过的设备在任何网络下直接连到这台服务器（打洞；影片数据不经过任何第三方），
// 连进来的请求转给本机的 Hazel 服务。设备凭连接码配对，吊销连接码即失效（它只读 codes.json）。
// 镜像里没有这个程序、或设了 HAZEL_REMOTE=off 时，一切照旧，只是没有远程直连。
import fs from "node:fs";
import path from "node:path";
import crypto from "node:crypto";
import { spawn } from "node:child_process";
import { fileURLToPath } from "node:url";
import { normCode } from "./codes-lib.mjs";

const FP_RE = /^[a-z2-7]{52}$/;
export const validFp = (s) => FP_RE.test(String(s || ""));

/** 设备“知道连接码”的证明，和 net/core/authz.go 的 PairProof 一致。已登录的设备向服务器要一份，就不用再输码。 */
export const pairProof = (code, serverFp, deviceFp) =>
  crypto.createHmac("sha256", normCode(code)).update(`hazel-pair/1\n${serverFp}\n${deviceFp}`).digest("hex").slice(0, 40);

const isLanV4 = (ip) => /^(10\.|192\.168\.|172\.(1[6-9]|2\d|3[01])\.|100\.(6[4-9]|[7-9]\d|1[01]\d|12[0-7])\.)/.test(ip) && ip.split(".").every((n) => /^\d{1,3}$/.test(n) && +n < 256);

/**
 * @returns {{ status(): object|null, hints(): string[], noteLan(ip: string): void, stop(): void }}
 *   status() 为 null = 没有启用远程访问
 */
export function startNet({ dataDir, codesFile, upstream, env = process.env, log = console.log }) {
  const off = { status: () => null, hints: () => [], noteLan() {}, stop() {}, webFile: "" };
  const here = path.dirname(fileURLToPath(import.meta.url));
  const bin = env.HAZEL_NET_BIN || path.join(here, process.platform === "win32" ? "hazel-net.exe" : "hazel-net");
  if (/^(off|0|false|no)$/i.test(env.HAZEL_REMOTE || "") || !dataDir || !codesFile || !fs.existsSync(bin)) return off;
  const port = Number(env.HAZEL_NET_PORT) || 17681;
  const dir = path.join(dataDir, "net");
  fs.mkdirSync(dir, { recursive: true, mode: 0o700 });
  const lanFile = path.join(dir, "lan.json");
  const webFile = path.join(dir, "web.json");   // 分享链接的密钥，由 shares.mjs 写
  let lan = [];
  try { lan = JSON.parse(fs.readFileSync(lanFile, "utf8")).filter(isLanV4).slice(0, 4); } catch {}

  let st = null, child = null, stopped = false, delay = 2000, timer = null;
  const args = ["--dir", dir, "--codes", codesFile, "--upstream", upstream, "--port", String(port), "--lan", lanFile, "--web", webFile, "--child"];
  for (const [k, flag] of [["HAZEL_NET_BROKER", "--broker"], ["HAZEL_NET_BROKER_FP", "--broker-fp"], ["HAZEL_NET_STUN", "--stun"]]) if (env[k] !== undefined) args.push(flag, env[k]);
  if (/^(off|0|false|no)$/i.test(env.HAZEL_NET_MAP || "")) args.push("--no-map");

  const start = () => {
    if (stopped) return;
    const t0 = Date.now();
    child = spawn(bin, args, { stdio: ["pipe", "pipe", "inherit"] });
    let buf = "";
    child.stdout.on("data", (d) => {
      buf += d;
      for (let i; (i = buf.indexOf("\n")) >= 0; buf = buf.slice(i + 1)) {
        try {
          const s = JSON.parse(buf.slice(0, i));
          if (!st) log(`[net] 远程访问已启用，服务器指纹 ${s.fp.slice(0, 6)}…（端口 ${s.port}，UDP + TCP）`);
          st = s;
        } catch {}
      }
    });
    child.on("error", (e) => log(`[net] 启动失败：${e.message}`));
    child.on("exit", (code) => {
      child = null;
      if (st) st = { ...st, online: false };
      if (stopped) return;
      if (Date.now() - t0 > 60_000) delay = 2000;   // 跑了一阵才退出：从头计
      log(`[net] 远程访问组件退出（${code}），${delay / 1000} 秒后重启`);
      timer = setTimeout(start, delay); timer.unref();
      delay = Math.min(delay * 2, 60_000);
    });
  };
  start();

  return {
    webFile,
    status: () => st,
    /** 写进邀请链接的地址提示：设备在同一局域网时凭它直接找到服务器，不依赖牵线服务 */
    hints: () => lan.slice(0, 3).map((ip) => `${ip}:${port}`),
    /** 有设备在局域网里用这个 IP 访问到了服务器：记下来（容器里看不到宿主机的地址，只能这样知道） */
    noteLan(ip) {
      if (!isLanV4(ip) || lan[0] === ip) return;
      lan = [ip, ...lan.filter((x) => x !== ip)].slice(0, 4);
      try { fs.writeFileSync(lanFile + ".tmp", JSON.stringify(lan)); fs.renameSync(lanFile + ".tmp", lanFile); } catch {}
    },
    stop() { stopped = true; clearTimeout(timer); child?.kill("SIGTERM"); },
  };
}
