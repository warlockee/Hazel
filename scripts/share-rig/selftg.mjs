// Safari 那头跑 self.js 的 tg=1，这头用 Chrome 当另一个人：进来、暂停、继续、跳转，再看 Safari 动手时这边跟不跟
//   node selftg.mjs <链接> <Chrome 调试口>
import { browser, sleep } from "./cdp.mjs"; const B = await browser(+process.argv[3]), p = await B.page(process.argv[2]);
const S = "({ct:+hz.player.v.currentTime.toFixed(2),paused:hz.player.v.paused,drift:Math.round((hz.tg.drift||0)*1000),hid:document.hidden,did:hz.tg.st.did,me:hz.tg.st.me,peers:hz.tg.st.peers,kind:hz.player.kind,rate:+hz.player.v.playbackRate.toFixed(3)})", say = async (x) => console.log("CH", x, JSON.stringify(await p.eval(S)));
if (!(await p.until("hz.tg?.st?.peers>0&&hz.player.v.currentTime>0.3", 60000))) { console.log("没等到"); await p.close(); process.exit(1); }
await p.eval("hz.tg.join();0"); await p.until("hz.tg.st.peers>1", 5000); await sleep(9000); await say("一起放了 9 秒"); await p.eval("hz.player.v.pause();0"); await sleep(2500); await say("我暂停了"); await p.eval("hz.player.v.play();0"); await sleep(3000); await p.eval("hz.player.v.currentTime=80;0"); await sleep(4000); await say("我跳到 80");
await p.until("hz.player.v.paused", 15000); await say("Safari 暂停"); await p.until("!hz.player.v.paused", 9000); await say("Safari 继续"); await p.until("hz.player.v.currentTime>130", 12000); await sleep(3000); await say("Safari 跳到 150"); await p.close(); process.exit(0); // 不关的话，跑几轮以后 Chrome 里堆一摞还在放的页面，把这头拖慢
