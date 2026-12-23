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
  "主人关闭了分享": "The owner has turned off sharing",
  "有效期不对": "Invalid duration",
  "没有这条分享": "Share not found",
  "请求不完整": "Incomplete request",
  "请求太大": "Request too large",
  "主人暂时不接受申请": "The owner isn't accepting requests right now",
  "请认真写一句理由，主人要靠它认出你": "Write a real message. It's how the owner will recognize you",
  "你已经有一份申请在等主人处理": "You already have a request waiting for the owner",
  "你的申请已经通过了": "Your request has already been approved",
  "没有等待处理的申请": "There's no open request",
  "等主人回复后才能再说": "You can write again after the owner replies",
  "写点什么再发": "Write something first",
  "没有这份申请": "Request not found",
  "这份申请已经处理过了": "This request has already been decided",
  "三轮已经用完，请批准或拒绝": "All three rounds are used. Approve or decline",
  "等对方回复后再说": "Wait for their reply first",
  "带宽上限不对": "Invalid bandwidth limit",
  "这条链接只能看分享的那一部": "This link only opens the shared film",
  "这个分享已经到期": "This share has expired",
  "这台服务器没有开远程访问，不能分享": "Remote access is off on this server, so sharing isn't available",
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
  [/^同时有效的分享最多 (\d+) 条，先停掉几条$/, (m) => `You can have up to ${m[1]} active shares. Stop a few first`],
  [/^请填写你的名字，最长 (\d+) 个字$/, (m) => `Enter your name (up to ${m[1]} characters)`],
  [/^请写明理由，至少 (\d+) 个字：你是谁，想看什么$/, (m) => `Say who you are and what you'd like to watch (at least ${m[1]} characters)`],
  [/^最长 (\d+) 个字$/, (m) => `Up to ${m[1]} characters`],
  [/^这次没有通过，(\d+) 天后才能再申请$/, (m) => `This request wasn't approved. You can ask again in ${m[1]} days`],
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
