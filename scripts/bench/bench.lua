-- mpv 里的测量脚本：空闲启动 → loadfile → 首帧（playback-restart）→ 依次跳转，每次量「下命令 → 新位置的画面出来」
local o = { url = "", seeks = "360/+30/60" }
require("mp.options").read_options(o, "bench")
local t0, phase, res, seeks = nil, 0, {}, {}
for s in o.seeks:gmatch("[^/]+") do seeks[#seeks + 1] = s end
local function finish(tag) print("BENCH " .. table.concat(res, ",") .. (tag or "")); mp.command("quit") end
local function next_seek()
  phase = phase + 1
  if phase > #seeks then return finish() end
  local s = seeks[phase]
  t0 = mp.get_time()
  if s:sub(1, 1) == "+" then mp.commandv("seek", s:sub(2), "relative") else mp.commandv("seek", s, "absolute") end
end
mp.register_event("playback-restart", function()
  if not t0 then return end
  res[#res + 1] = string.format("%.3f", mp.get_time() - t0)
  t0 = nil
  mp.add_timeout(1.5, next_seek)
end)
mp.register_event("end-file", function(e) if e.reason == "error" then finish(",ERROR") end end)
mp.add_timeout(0.3, function() t0 = mp.get_time(); mp.commandv("loadfile", o.url); mp.set_property_bool("pause", false) end)
mp.add_timeout(120, function() finish(",TIMEOUT") end)
