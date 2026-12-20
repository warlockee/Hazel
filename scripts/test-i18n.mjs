// 服务端给 App 的提示文字按语言换：node scripts/test-i18n.mjs
import assert from "node:assert/strict";
import { langOf, localize, tr } from "../nas-backend/i18n.mjs";

const req = (v) => ({ headers: v === undefined ? {} : { "accept-language": v } });
assert.equal(langOf(req()), "zh", "没带语言头当中文");
assert.equal(langOf(req("*")), "zh", "写 * 的（脚本）当中文");
assert.equal(langOf(req("zh-CN,zh;q=0.9,en;q=0.8")), "zh");
assert.equal(langOf(req("en")), "en");
assert.equal(langOf(req("en-US,en;q=0.9,zh;q=0.8")), "en", "看排第一的语言");
assert.equal(langOf(req("ja")), "en", "中文以外一律英文");

assert.equal(tr("连接码不正确", "zh"), "连接码不正确");
assert.equal(tr("连接码不正确", "en"), "Incorrect access code");
assert.equal(tr("设备数量已达上限（50）", "en"), "Device limit reached (50)");
assert.equal(tr("缺少字幕组件：语音识别模型、ffmpeg", "en"), "Missing subtitle components: speech recognition model, ffmpeg");
assert.equal(tr("没见过的一句话", "en"), "没见过的一句话", "没有对应英文的原样返回");

const out = { status: 0, msg: "未授权", code: "unauthorized" };
assert.deepEqual(localize(out, "en"), { status: 0, msg: "Unauthorized", code: "unauthorized" });
assert.equal(localize(out, "zh"), out, "中文不动");
assert.deepEqual(localize({ state: "running", message: "正在识别语音…", progress: 0.2 }, "en"), { state: "running", message: "Transcribing speech…", progress: 0.2 });
assert.deepEqual(localize({ asr: false, missing: ["语音识别模型"], note: "运行 nas-backend/setup-subtitles.sh 安装字幕组件" }, "en").missing, ["speech recognition model"]);
assert.deepEqual(localize({ status: 1, data: { msg: "未授权" } }, "en"), { status: 1, data: { msg: "未授权" } }, "只换最外层，不动数据");
console.log("i18n ok");
