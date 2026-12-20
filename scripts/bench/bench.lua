-- mpv 里的测量脚本：空闲启动 → loadfile → 首帧（playback-restart）→ 依次跳转，每次量「下命令 → 新位置的画面出来」
local o = { url = "", seeks = "360/+30/60", trace = false, resume = 0, resume_mode = "start" }
require("mp.options").read_options(o, "bench")
local t0, phase, res, seeks = nil, 0, {}, {}
for s in o.seeks:gmatch("[^/]+") do seeks[#seeks + 1] = s end
local function finish(tag) print("BENCH " .. table.concat(res, ",") .. (tag or "")); mp.command("quit") end
-- trace：每个时刻打出来（毫秒，mpv 自己的钟）；和本机代理的探针对时间靠「下了跳转命令，代理马上收到新请求」这一下
local function mark(what) if o.trace then print(string.format("MPVT %.1f %s", mp.get_time() * 1000, what)) end end
local function next_seek()
  phase = phase + 1
  if phase > #seeks then return finish() end
  local s = seeks[phase]
  t0 = mp.get_time()
  mark("seek " .. s)
  if s:sub(1, 1) == "+" then mp.commandv("seek", s:sub(2), "relative") else mp.commandv("seek", s, "absolute") end
end
-- 续播（resume > 0）：只量一个数——「下命令打开 → 上次看到的那个位置的画面出来」。
--   resume_mode = start：播放器自带的「从某一秒开始放」（App 就是这样打开的）；seek：打开、首帧出来后马上跳过去（对比用）
local stage = 0
mp.register_event("playback-restart", function()
  if not t0 then return end
  if o.resume > 0 then
    if o.resume_mode == "seek" and stage == 0 then stage = 1; mark("first"); mp.commandv("seek", tostring(o.resume), "absolute"); return end
    res[#res + 1] = string.format("%.3f", mp.get_time() - t0)
    mark("restart")
    t0 = nil
    return finish()
  end
  res[#res + 1] = string.format("%.3f", mp.get_time() - t0)
  mark("restart")
  t0 = nil
  mp.add_timeout(1.5, next_seek)
end)
mp.register_event("end-file", function(e) if e.reason == "error" then finish(",ERROR") end end)
mp.add_timeout(0.3, function()
  t0 = mp.get_time(); mark("load")
  if o.resume > 0 and o.resume_mode == "start" then mp.set_property("start", tostring(o.resume)) end
  mp.commandv("loadfile", o.url); mp.set_property_bool("pause", false)
end)
mp.add_timeout(120, function() finish(",TIMEOUT") end)
