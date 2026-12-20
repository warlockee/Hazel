// 返回给 App 的提示文字：服务端里一律写中文，出门前按对方的语言换成英文。
// 语言看请求头 Accept-Language（App 会带 zh / en；没带的当中文）。日志和命令行不走这里。

const EN = {
  "未授权": "Unauthorized",
  "连接码不正确": "Incorrect access code",
  "尝试次数过多，请 10 分钟后再试": "Too many failed attempts. Try again in 10 minutes.",
  "需要管理员权限": "Admin access required",
  "影片不存在": "Video not found",
  "无法读取视频信息": "Couldn't read the video's information",
  "无法读取视频时长": "Couldn't read the video's duration",
  "生成播放列表失败或超时": "Couldn't prepare the video for playback (failed or timed out)",
  "未实现的管理接口": "Unknown admin request",
  "设备编号不正确": "Invalid device ID",
  "报告太大": "Report too large",
  "报告不是 JSON": "Report is not JSON",
  "报告为空": "Report is empty",
  "请填写设备名": "Enter a device name",
  "设备名最长 30 个字，且不能含控制字符": "Device names can be up to 30 characters and can't contain control characters",
  "没有匹配的有效设备": "No matching active device",
  "不能撤销当前正在使用的这台设备": "You can't revoke the device you're using right now",
  "不能撤销最后一个管理员": "You can't revoke the last admin",
  "不能取消最后一个管理员": "You can't remove the last admin",
  "没有这台设备": "Device not found",
  "已取消": "Cancelled",
  "找不到视频文件": "Video file not found",
  "准备中…": "Preparing…",
  "排队中…": "Queued…",
  "正在提取音频…": "Extracting audio…",
  "正在识别语音…": "Transcribing speech…",
  "正在识别弱人声 / 呻吟…": "Transcribing faint voices…",
  "正在翻译成中文…": "Translating to Chinese…",
  "来自影片同目录的字幕文件": "From a subtitle file next to the video",
  "运行 nas-backend/setup-subtitles.sh 安装字幕组件": "Run nas-backend/setup-subtitles.sh to install the subtitle components",
  "未安装翻译组件，只能生成原文字幕": "Translation isn't installed, so only original-language subtitles can be generated",
  "未安装翻译组件，仅有原文字幕": "Translation isn't installed. Original-language subtitles only",
  "翻译失败，仅有原文字幕": "Translation failed. Original-language subtitles only",
  "部分台词没有翻译出来，显示原文": "Some lines couldn't be translated and are shown in the original language",
  "内存不足，已改用轻量翻译（质量较低）；关闭其它应用后点“重新生成”可用本地大模型翻译": "Low on memory, so a lighter translator was used (lower quality). Close other apps and tap “Regenerate” to use the full model",
  "没有识别到对白（片中可能只有音乐、环境声等非语言声音）": "No speech detected (the video may contain only music or ambient sound)",
  "语音识别模型": "speech recognition model",
};

const PATTERNS = [
  [/^未实现的接口: (.*)$/, (m) => `Unknown request: ${m[1]}`],
  [/^设备数量已达上限（(\d+)）$/, (m) => `Device limit reached (${m[1]})`],
  [/^缺少字幕组件：(.*)$/, (m) => `Missing subtitle components: ${m[1].split("、").map((x) => EN[x] || x).join(", ")}`],
  [/^(.+) 退出码 (\d+)[：:]\s?(.*)$/s, (m) => `${m[1]} exited with code ${m[2]}: ${m[3]}`],
];

// 没带、或者写的是 *（脚本和命令行工具常这样）都当中文；明确写了别的语言才给英文
export const langOf = (req) => {
  const first = String(req?.headers?.["accept-language"] || "").split(",")[0].trim();
  return !first || first.startsWith("*") || /^zh/i.test(first) ? "zh" : "en";
};

export function tr(text, lang) {
  if (lang === "zh" || typeof text !== "string") return text;
  if (EN[text]) return EN[text];
  for (const [re, fn] of PATTERNS) { const m = re.exec(text); if (m) return fn(m); }
  return text;
}

const KEYS = ["msg", "message", "note"];

/** 把一个响应对象里给人看的字段（msg / message / note / missing）换成对方的语言；其它字段原样 */
export function localize(obj, lang) {
  if (lang === "zh" || !obj || typeof obj !== "object" || Array.isArray(obj)) return obj;
  let out = obj;
  for (const k of KEYS) if (typeof obj[k] === "string" && tr(obj[k], lang) !== obj[k]) out = { ...out, [k]: tr(obj[k], lang) };
  if (Array.isArray(obj.missing)) out = { ...out, missing: obj.missing.map((x) => tr(x, lang)) };
  return out;
}
