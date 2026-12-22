/* Hazel's miniature lakeside scene. All painting layers are already in the page.
   Visible scenes start silently unless reduced motion is preferred. Audio stays local. */
(() => {
  'use strict';
  const duration = 24;
  const clamp = (n, low=0, high=1) => Math.max(low, Math.min(high,n));
  const ease = (from, to, t) => {
    const a = clamp((t-from)/(to-from));
    return a*a*(3-2*a);
  };
  const clock = t => '00:'+String(Math.floor(t)).padStart(2,'0');
  const systemNight = matchMedia('(prefers-color-scheme: dark)');
  const still = matchMedia('(prefers-reduced-motion: reduce)');
  const players = new Map();
  const audioType = window.AudioContext || window.webkitAudioContext;

  // All motion is periodic. Rewinding restores the very same brushstrokes and wind.
  function lakeside(panel){
    const canvas=panel.querySelector('canvas'), c=canvas.getContext('2d');
    const tau=Math.PI*2, sin=Math.sin, cos=Math.cos, fract=x=>x-Math.floor(x);
    const fields=["wzvwzwyxtx0wy0sz8759-6BJLGKQNoKQPQTPUPPQRPNQNLXaaMPMPb4jsf5QOPcSvpyzxwxxzw0vywr6s479ExqMLPNOSQUUQTQRTHYHZOTyaardtVbQbb2DBLKHMZGchqkxxwwvyvwxuw071_3C-BtEPOOPQMVQWTObVuZZFxvzzvyvusccMync3--EIgRujnt2xx2xuzxvwxzzu78AF8NLQQRROOSsvUvTZaraa0bzxs0wyxqtzyrtz887-SoauTnwxwxw0xxxywz2z3_6-IOQRTbQIXVnSmavqvtbwyzxwyxcdddd0dvwwdyw1GNqPl0swzv0x2xvwwuwO7BAKPNQNRWXYZZcaoGvuwuwvywvxzdNFLBWeeUeTvz3evqwcJurOyxxyxwvxxvz35DqURTPWYYZagwbsvyvxxwvwwwxvvve6_EFSTekee0sevtyRjwx3z8wyumow0uy2H83MQUdZabuwuquvxwww0vwwzvttPmeffCATFHBquUfX2y7Uhiwoztqtvpux1uz1zFRWZapprywzyuw20xnxyywyfCr7QVxJ1JBDNCMTK5RvtRwgXUgntvwhW5eyieyw0wcrUhqyxwtywwwv1xwwzztw0176BN8v7www-IQstwKVdx3fVfkffffeeeMRapxxE0wtnjwzxxwwwwxvwwx1hzh2DCSOhF_7ANOmgwcpg1vnrlw0eTOVMddccVNQPRPPHwvvxuwxx1zxrwtvxywwiiCND-11z23h3LQjQtuzz_wvtu5RRRYLQbQQaOSOPPRKF20vyzyxwy2zyxvvtvzsx0j34KF9-iKJ-8gnitu5z11x0vzTROORPSPTPPOROQQc-D4qtwvvxvxwxwxwvvuxvNkJ167BLH5C6AWRXxstx10AJivSLQQRLQNTPPQSQLKzC463ytwvwxwxvwwyzVlvCCC2rvk7zBz026sNITYjuuywwuyQQTQSPQSPTNPPSMMGDA981yvrmxwvwwyw1w546xvvullykzskkkSIEOOjesxU3jyPOSSNRNXQPPQQQuIC--FA_530v1zwwuwypo3yn1m0mvl-FA4H3CzkvPkTev2zQE_QROWSPNNRROWQbJKN3C-4770yyv0xvQ5xZrpzLGLR5Axv239PLlUl0skwoxkolwvXQPQSQPPTQPGNSX1DD_EBD-_6yx72yy-7HKE-zyI49_2xxwqM_IQIPuuxtzkvzwyTWOQQQQPO-OnsJv2DE5DBCF-A_136zuvp17yyqz17w-svrqywvrHLPtvrvwyzyxwPNUTQgKSPRNI93JOIG7-_9-95142_236t0xw0q0u14yoxvxutxvmVYnpwtzC21xxPTQSKRLIG_HBEOGIJH9-46_-5499G9w9usxw-y35xvxv0mnqrswvlYgdz17NGvwuTRbRRHK7A9DFJHGHD--4BIC-3A9z3LF5vz26uyuy2y101xposwy0luvvvvRmm3wuOUOPQ6QEMLtQI16EK_69EC_C929zzzAww92xt4vzyrzuvvppyr00wwvuiv0z4muugRUKDCD_014J_DF7FF3CB7_JCABA-4CP5wLOPG9s7832I12qD0xwpwuwnnnnynzqNRQtLq46LH5FH80H5_DAv39G82_B06BABIG7uuDLC8A7E8qBqzylnxoowDyn91Pu90PPq_FB8KGFCBBCABB8-BBBB_8EC-A8C5_wL__-G9_EBA_99H8jvooA--o2-zFn","qqrvswzvwywy1u42y9ED9-4HLILcIQTOTOQQONQPSQPZbRSagaOJbbb7FbbQcTcUpewqrqttow0wtr3uuBE_AzK3JPORtOUPQSWXOVXYZZYadTldqZtbbb0c8A8PS6tkooxmzvvttuyzyr257QBB-_vNJQROTQVQWLMYGncZEzuybbwtspcUcrcc8BCKddQvnWroxty5wzvvutz1LM9EE1MO_PMROWTeuYlZZjra71vbyuu5wxxcvcmm5dyVzRrd2fpnzxuvqywxwv1y692F8LVQSTVRQXYcUZawpbv8yyzczxwMs0vdtduwqdu4dweeQllum-tvvuyqwvwz35DGKOONPUOQYcZgpdbbvvu0yyxwxduvddRdeH1epvxAe1pvVRtklwmvnvty1uux49CIOLRPWNcZabseqrcyxuxrxvwwxyyzxzz4yewOreeyzvffaSjyikkRCfmjopsx8JKMKRWYZgbtsvldndvxvwwwvwwe7eO2ffR39f6GfufBf2z8XhirimiXhRhZkaq6t9yQKZYrhdywzxvuyuxsxuyxxf5D_7Bvv0H9NffxNN9fxtwPgVgggoVgghUQhdfix5TNRReffwwwxyxwvgtxyxyg2goNggvzog2OzxgPgx1ggsggfWpcbTTReYeeQScS6J4rnonbwzG8vvywxvhurS5lhshEEh9y2_xg6xvggvu0fgYgeSeOeUOdcRTPSQSRMH9zvtpu147w3jvsvuiz2wi2irMh81ExFhhhhhzy2Ghh1wwzZMP3GTORanSPQQPQMF03yxssunn6zwwvuvzzw0jj5iIHi1S0NiIt1iiihthCw21tZbPbUPRRQPRROTRNPCD24sxwlovuxyuwvwlkzky6jtM74E84j18iiiviit7iCCiiRPSTMZUNPSPQQOOvH_A6z0xwxywxtvutxy3ul6RG4vv0-1AGj1xjEKjatwEyicvyTRVNUPQSUSOKSWRJHB79C1zxvXsxxwuz3n1ys5yw2lwukyok2k1k3-PUjZwjGC1jQOMxXRQTRRPPSWvIJAB8C-E-GC750wwxBbowrsnOWT1l7lE7H0zkkxOkkd0jxRvjPPQURPRJSSIPPLJGOCD-DA-0FO962tz00lpHoo7nE8Dymz7BIl8oVwxdkkokx4xuROQSROMMVQPfPKIBGFCCAA_EBOxBuztxr5qqppz841B0uwmmm3lRKltwlkk801ukWTPQTTSSQPOMvHz81DABB7EA8Bq1-vuzss6w9q2toy2uynnxmulmLlyurlxyxlwyVNUWOSRSNmNUtqIJ_87AAx4B-9zxD6C8utsrp03uDzzwoqnrnnnmimtusv2AlzulNSrSISYPAxy6JSNF-5DFD__CEE8G7CxAuv0xsyxwqqpy0oooxnsnwYSemmB38yulTTSyKnD8G_G8J37DAzAy4I5I5_BEBGF84x0usxturqqqzppOovyxfwszzxNUmmxvRSCrQxO9tL6HI649B67_AA3EE_17_-_Aw7xustszrr4TSyL_zo0wyuxsvn2nxmrwORR--O684w0J9GBzIBC-9_CD_C_1-JyC_2HIKF6KrMOAq345Jpvyt2uxnWnnnnnvRRQAz9-My9JIHH3E86D9-8764MJC05y5BLD7_JAFt_9-BrHqqqyllupqooznn1Rx_QIPO2HA7MCIE_ABBB-8_B_9BB__C7C9A7wuBB5-CH79-A_-FqrcprotABs25oFn"], alphabet='ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_';
    let seed=307, night=false, W=0, phase=0, lit=false;
    const random=()=>((seed=1664525*seed+1013904223>>>0)/4294967296);
    const rand=(min,max)=>min+(max-min)*random();
    const wave=(cycles,offset=0)=>sin(phase*cycles+offset);
    const moonX=454,moonY=243;
    // The two sets of directions come from the local gradients of the original paintings.
    const sky=[];
    for(let i=0;i<900;i++){
      const x=random()*1560,y=random()*650,dx=x-moonX,dy=y-moonY,r=Math.hypot(dx,dy);
      if(r<102||x>1230||(x>805&&y>150&&y<560))continue;
      const k=Math.floor(y/25)*64+Math.floor(x/25);
      const heading=fields.map(set=>{
        const a=alphabet.indexOf(set[k])*Math.PI/64;
        const vx=cos(a),vy=sin(a);
        return (-dy*vx+dx*vy)<0?[-vx,-vy]:[vx,vy];
      });
      sky.push({x,y,heading,offset:random(),tint:random(),speed:i%2?3:4,
        length:rand(7,36),weight:rand(.8,2.9),strength:rand(.1,.42),travel:rand(28,94)});
    }
    const haloes=Array.from({length:207},(_,i)=>({
      r:101+random()**2*140,a:random()*tau,direction:i%5?-1:1,len:rand(9,35),bright:random()
    }));
    const water=[];
    for(let i=0;i<820;i++){
      const y=676+random()*163,x=i<358?moonX+rand(-172,170):rand(3,1060);
      if(y>834-Math.abs(x-368)*.108)continue;
      water.push({x,y,heat:clamp(1-Math.abs(x-moonX)/185)**2,
        freq:7+(i%6),drift:rand(5,14),start:random()*tau,h:rand(.9,3.5),w:rand(3,32)});
    }
    const stars=[[94,42],[1319,40],[983,71],[1509,146],[1106,84],[54,402],[740,97],[596,527],[330,174],[66,574]];
    const tips=[[830,467],[883,345],[919,392],[934,294],[962,270],[958,480],[963,543],[1018,432],[1103,266],[1197,176],[1416,84],[1221,338],[1174,411],[1490,141],[1263,161],[1156,235]];
    const flakes=Array.from({length:26},(_,i)=>{
      const [x,y]=tips[Math.floor(random()*tips.length)];
      const d=random();
      return {x,y,depth:d,seed:rand(0,1),angle:rand(0,tau),size:6+d*d*23,
        drift:rand(345,875),cycles:2+i%3,spin:3+i%4};
    });
    const grass=[];
    for(let i=0;i<460;i++){
      const x=rand(0,1600),y=rand(827,1010)-Math.abs(x-400)*.09;
      if(y<828-Math.abs(x-360)*.11||(x>1080&&x<1420&&y<824))continue;
      grass.push({x,y,h:rand(17,93),tilt:rand(.2,.87),s:rand(.6,2),p:random()});
    }
    function light(){night=getComputedStyle(panel).getPropertyValue('--night').trim()==='1'}
    function resize(){
      if(!c)return;
      const w=Math.min(2000,Math.round(canvas.clientWidth*Math.min(2,devicePixelRatio||1)));
      if(w && W!==w){
        W=w;canvas.width=w;canvas.height=Math.round(w*9/16);lit=false;
        c.setTransform(w/1600,0,0,canvas.height/900,0,0);
        c.lineCap='round';
      }
    }
    function line(x,y,dx,dy,weight,shade,opacity){
      if(opacity<.027)return;
      c.strokeStyle=shade;c.lineWidth=weight;c.globalAlpha=clamp(opacity);
      c.beginPath();c.moveTo(x-dx/2,y-dy/2);c.lineTo(x+dx/2,y+dy/2);c.stroke();
    }
    function bloom(x,y,r,tint,strength){
      c.globalAlpha=clamp(strength);
      const fill=c.createRadialGradient(x,y,0,x,y,r);
      fill.addColorStop(0,tint);fill.addColorStop(1,'rgba(255,234,177,0)');
      c.fillStyle=fill;c.fillRect(x-r,y-r,r*2,r*2);
    }
    function sparkle(x,y,r,alpha){
      if(alpha<.085)return;
      bloom(x,y,r*3.1,'#ffdda0',alpha*.5);
      line(x,y,0,r*3.5,1.3,'#fffced',alpha);
      line(x,y,r*4.4,0,1.5,'#fffced',alpha);
      c.fillStyle='#fffef3';c.globalAlpha=alpha;
      c.beginPath();c.arc(x,y,r*.52,0,tau);c.fill();
    }
    function wind(u){
      const warm=night?'#ffca79':'#e59846', cool=night?'#8ed3f8':'#71a6b0';
      const bright=night?'#fff0aa':'#fffefd', dark=night?'#143474':'#ae9a82';
      for(const b of sky) {
        const progress=fract(b.offset+u*b.speed), swell=sin(Math.PI*progress)**2;
        if(swell<.13)continue;
        const [dx,dy]=b.heading[+night],travel=(progress-.5)*b.travel;
        const x=b.x+dx*travel,y=b.y+dy*travel;
        const len=b.length*(.52+.48*swell), color=b.tint<.07?warm:b.tint<.51?cool:b.tint<.82?bright:dark;
        line(x,y,dx*len,dy*len,b.weight,color,b.strength*swell*swell*(night?.86:.78));
        if (b.weight>1.94)line(x-dy*2,y+dx*2,dx*len*.68,dy*len*.68,.83,bright,swell*.25);
      }
      bloom(moonX,moonY,218,'#fff0bb',.16+.095*wave(3));
      bloom(moonX-19,moonY-26,91,night?'#fffef2':'#fffad4',.23+.11*wave(4,1));
      for(const b of haloes){
        const a=b.a+phase*b.direction, x=cos(a),y=sin(a);
        const strength=(.53+.45*wave(6,b.a*23))*clamp(1-(b.r-102)/165);
        line(moonX+x*b.r,moonY+.94*y*b.r-(b.r-100)*x*.14,-y*b.len,x*b.len,b.bright+1.25,b.bright>.38?bright:warm,strength*.91);
      }
      if(night)stars.forEach(([x,y],i)=>{
        const v=.5+.5*wave(4+i%4,i*17);
        sparkle(x,y,(i<3?5.4:2.9)+v*2.6,.09+.75*v*v);
      });
    }
    function lake(){
      const cold=night?'#89cbf1':'#669ca9',gold=night?'#ffd383':'#ffdc7c',ink=night?'#06122e':'#89785e';
      water.forEach((r,i)=>{
        const a=wave(r.freq,r.start),b=.5+.5*wave(9+i%4,r.start+r.x*.029);
        const x=r.x+r.drift*a,y=r.y+2*wave(8+i%4,r.x*.018+r.start*.33);
        const tint=i%3===1?ink:r.heat>.22?(i%2?'#fffce2':gold):(i%4?cold:'#fffdeb');
        const size=r.w*(.36+.8*b);
        line(x,y,size,a*.85,r.h,tint,(.34+.64*r.heat)*b*b);
        if(i%23===0 && r.heat>.25)sparkle(x,y,2+b*2,b*b*.8);
      });
      for(const blade of grass){
        const {x,y,h,tilt,s,p}=blade;
        const bend=wave(5,x*.008+p)*.15+wave(7,x*.009)*.044;
        const endX=x+h*(tilt+bend),endY=y-h*(1-.3*tilt);
        c.strokeStyle=night?(p>.64?'#dda74d':'#4c3626'):(p>.64?'#fff0ac':'#95804a');
        c.globalAlpha=.52;c.lineWidth=s;c.beginPath();c.moveTo(x,y);
        c.quadraticCurveTo(x+.18*tilt*h,y-h*.6,endX,endY);c.stroke();
        if(p>.81)line(endX+4,endY-4,8,-8,s*1.65,night?'#ffc66a':'#fff4c5',.69);
      }
    }

    // Irregular gusts, terminal velocity and a separate rolling axis for every leaf.
    function canopy(u){
      for(const leaf of flakes){
        const {x,y,angle,size,drift,cycles,spin,depth}=leaf;
        const a=fract(leaf.seed+u*cycles);
        const alpha=ease(0,.09,a)*(1-ease(.84,1,a))*(.6+.38*depth);
        const bend=wave(4,angle+x*.0013),rock=wave(spin,angle);
        const xx=x-drift*(.86*a+.14*a*a)+58*bend+20*rock;
        const yy=y+(920-y)*(a-.036*(1-Math.exp(-22*a)))+27*wave(spin+1,angle);
        const roll=wave(spin*2,angle);
        const lean=.55+rock*1.2+.44*bend+phase*(depth>.84?1:0);
        const width=size*(night?1.07:1.04);
        c.save();
        c.translate(xx,yy);c.rotate(lean);c.scale(width/22,width/22*(.18+.82*Math.abs(roll)));
        c.globalAlpha=alpha;
        c.fillStyle=night?(roll<0?'#ce7025':'#f09b2d'):(roll<0?'#e0844f':'#f4b98a');
        c.beginPath();
        c.moveTo(-11,1);
        if(night){
          c.bezierCurveTo(-7,-4,-2,-7,11,-1);
          c.bezierCurveTo(5,2,-1,9,-11,1);
        }else{
          c.bezierCurveTo(-3,-8,12,-9,9,-2);
          c.lineTo(7,-1);c.bezierCurveTo(12,5,4,10,-11,1);
        }
        c.fill();
        c.fillStyle=night?'#ffda74':'#fff9ef';
        c.beginPath();c.moveTo(-10,1);c.bezierCurveTo(-4,-7,4,-5,10,-1);
        c.quadraticCurveTo(0,-2,-10,1);c.fill();
        c.strokeStyle=night?'#91501e':'#b8582f';c.lineWidth=.9;
        c.beginPath();c.moveTo(night?-15:-11,1);c.quadraticCurveTo(-3,-.6,6,-1);c.stroke();c.restore();
      }
    }
    function birds(u){
      // A loose group skims the distant shore, with longer glides between wingbeats.
      if(night)return;
      const trip=fract(u+.23);
      const flock=[[0,0,1],[65,18,.84],[116,-12,.7]];
      flock.forEach(([lag,dy,scale],i)=>{
        const x=1275*trip-115-lag, y=514+dy+62*sin(trip*5.1)+13*wave(3,i*.75);
        if(x<0)return;
        const flap=ease(-.5,.5,wave(6,i*.6));
        const angle=.31+flap*.93*wave(63+i,1.8*i);
        c.save();c.translate(x,y);c.scale(scale,scale);
        c.rotate(.16*cos(trip*5.1));
        c.globalAlpha=.73*(1-ease(.74,1,trip));
        c.fillStyle='#594033';c.beginPath();c.moveTo(-5,0);
        c.quadraticCurveTo(-10,-3,-17,-18*angle);
        c.quadraticCurveTo(-5,-10*angle,1,0);
        c.quadraticCurveTo(6,-11*angle,16,-14*angle);
        c.quadraticCurveTo(9,-2,6,1);
        c.lineTo(10,2);c.lineTo(1,3.4);c.lineTo(-12,2.5);c.fill();c.restore();
      });
    }
    function render(t,draw){
      if(!c||!W)return;
      c.clearRect(0,0,1600,900);
      if(!draw&&!lit)return;
      lit=true;
      const u=t/duration;
      phase=u*tau;
      wind(u);lake();birds(u);canopy(u);
      c.globalAlpha=1;
    }
    light();
    return {light,resize,render};
  }


  // A quiet interval pattern, with a short attack and longer resonating partial.
  function soundtrack(){
    let ctx=null,bus=null,cue=0;
    const score=[[.3,50],[1.1,57],[2.25,64],[3.9,66],[5,62],[6.2,47],[7.5,54],[8.7,61],[10.1,66],[11.2,64],[12.6,43],[13.2,50],[14.65,59],[15.9,62],[17.35,69],[18.55,45],[19.3,57],[20.4,64],[21.5,50],[21.55,62]];
    function stop(){
      if(!bus)return;
      const output=bus;
      bus=null;
      output.gain.setTargetAtTime(0,ctx.currentTime,.012);
      setTimeout(()=>output.disconnect(),110);
    }
    function start(t){
      stop();
      if(!ctx)ctx=new audioType();
      if(ctx.state==='suspended')ctx.resume().catch(()=>{});
      bus=ctx.createGain();
      bus.gain.value=.18;
      bus.connect(ctx.destination);
      cue=score.findIndex(n=>n[0]>=t);
    }
    function play(t){
      if(!bus||cue<0)return;
      while(cue<score.length && score[cue][0]<=t){
        const [at,n]=score[cue++];
        if(t-at>.2)continue;
        const now=ctx.currentTime;
        for(const [multiple,volume,decay] of [[1,.44,2.3],[2.003,.075,1.2],[3.01,.021,.58]]){
          const wave=ctx.createOscillator(), gain=ctx.createGain();
          wave.frequency.value=440*2**((n-69)/12)*multiple;
          gain.gain.setValueAtTime(0,now);gain.gain.linearRampToValueAtTime(volume,now+.026);
          gain.gain.exponentialRampToValueAtTime(.0001,now+decay);
          wave.connect(gain);gain.connect(bus);wave.start(now);wave.stop(now+decay+.03);
        }
      }
    }
    return {start,stop,play,close(){stop();if(ctx)ctx.close().catch(()=>{});}};
  }


  function setup(panel){
    const el=selector=>panel.querySelector(selector);
    const ctl=el('.transport'), picture=el('.screen-play'), run=el('.run');
    const range=el('.scrubber'), sound=el('.sound'), speed=el('.tempo'), full=el('.full'), time=el('time');
    const zh=panel.dataset.locale==='zh', tr=(a,b)=>zh?b:a;
    const label=(btn,txt)=>{btn.title=txt;btn.setAttribute('aria-label',txt)};
    const events=new AbortController(),opts={signal:events.signal};
    const stage=lakeside(panel), audio=soundtrack();
    const rates=[1,1.5,2,.5];
    let cursor=0, rate=0, last=0, frame=0, rendered=-1, quiet=0;
    let playing=false, audible=false, fallback=false, seekResume=false;
    let requested=!still.matches, onScreen=false, drawn=false;
    let lastSecond=-1;
    function show(){
      panel.classList.remove('quiet');
      clearTimeout(quiet);
      if(playing&&panel.classList.contains('wide'))quiet=setTimeout(()=>panel.classList.add('quiet'),2200);
    }
    function labels(){
      const action=playing?tr('Pause','暂停'):cursor===duration?tr('Replay','重新播放'):tr('Play the lakeside preview','播放湖畔预览');
      label(run,action);label(picture,action);
      label(sound,audible?tr('Mute','静音'):tr('Unmute','取消静音'));
      label(speed,tr('Playback speed','播放速度')+' '+rates[rate]+'×');
      label(full,panel.classList.contains('wide')?tr('Exit fullscreen','退出全屏'):tr('Enter fullscreen','进入全屏'));
      panel.classList.toggle('is-running',playing);
      panel.classList.toggle('has-sound',audible);
      speed.textContent=rates[rate]+'×';
    }
    function paint(){
      range.value=cursor;
      range.style.setProperty('--played', (100*cursor/duration).toFixed(2)+'%');
      const stamp=clock(cursor);
      if(lastSecond!==Math.floor(cursor)){
        lastSecond=Math.floor(cursor);
        time.textContent=stamp;
        range.setAttribute('aria-valuetext',tr(stamp+' of 00:24',stamp+'，共 24 秒'));
      }
      stage.render(cursor,drawn);
    }
    function updateAudio(){
      if(!audible||!playing){audio.stop();return}
      try{audio.start(cursor)}catch{audible=false;sound.hidden=true}
    }
    function tick(now){
      if(!playing)return;
      cursor+=Math.max(0,now-last)/1000*rates[rate];
      last=now;
      if(cursor>=duration){
        if(still.matches){cursor=duration;requested=false;pause();return}
        cursor%=duration;updateAudio();
      }
      if(audible)audio.play(cursor);
      if(now-rendered>=31){paint();rendered=now}
      frame=requestAnimationFrame(tick);
    }
    function pause(){
      playing=false;cancelAnimationFrame(frame);audio.stop();paint();labels();show();
    }
    function begin(){
      if(cursor>=duration)cursor=0;
      playing=true;drawn=true;
      last=performance.now();
      cancelAnimationFrame(frame);
      stage.resize();stage.light();updateAudio();paint();labels();show();
      frame=requestAnimationFrame(tick);
    }
    function reconcile(){
      const permitted=requested&&!seekResume&&!document.hidden&&
        (onScreen||panel.classList.contains('wide'))&&panel.getClientRects().length>0;
      if(permitted&&!playing)begin();
      else if(!permitted&&playing)pause();
    }
    function toggle(){
      requested=!playing;
      if(requested)begin();else pause();
    }
    function seek(t){
      drawn=true;cursor=clamp(t,0,duration);
      last=performance.now();
      if(cursor>=duration&&playing){requested=false;pause();return}
      updateAudio();paint();labels();show();
    }
    function sizing(){
      stage.resize();stage.light();paint();
    }
    function fit(){
      panel.classList.toggle('wide',fallback||document.fullscreenElement===panel);
      labels();sizing();show();
    }
    async function fullscreen(){
      if(fallback){fallback=false;fit();return}
      if(document.fullscreenElement===panel){await document.exitFullscreen().catch(()=>{});return}
      if(document.fullscreenEnabled&&panel.requestFullscreen){
        try{await panel.requestFullscreen();return}catch{}
      }
      fallback=true;fit();full.focus({preventScroll:true});
    }
    function volume(){
      audible=!audible;
      updateAudio();labels();show();
    }
    picture.addEventListener('click',toggle);
    run.addEventListener('click',toggle);
    sound.hidden=!audioType;
    sound.addEventListener('click',volume);
    speed.addEventListener('click',()=>{rate=(rate+1)%rates.length;labels();show()});
    full.addEventListener('click',fullscreen);
    range.addEventListener('pointerdown',e=>{
      if(!e.isPrimary)return;
      seekResume=playing;
      if(playing)pause();
      try{range.setPointerCapture(e.pointerId)}catch{}
    });
    function resumeAfterDrag(){
      if(!seekResume)return;
      if(cursor>=duration)requested=false;
      seekResume=false;reconcile();
    }
    range.addEventListener('pointerup',resumeAfterDrag);
    range.addEventListener('pointercancel',resumeAfterDrag);
    range.addEventListener('lostpointercapture',resumeAfterDrag);
    range.addEventListener('input',()=>seek(Number(range.value)));
    panel.addEventListener('pointermove',()=>{if(panel.classList.contains('wide'))show()},{passive:true});
    panel.addEventListener('focusin',show);
    panel.addEventListener('keydown',e=>{
      if(e.altKey||e.ctrlKey||e.metaKey)return;
      show();
      const key=e.key.toLowerCase();
      if(fallback&&key==='tab'){
        if(e.shiftKey&&e.target===picture){e.preventDefault();full.focus()}
        else if(!e.shiftKey&&e.target===full){e.preventDefault();picture.focus()}
        return;
      }
      if(['arrowleft','arrowright','arrowup','arrowdown'].includes(key)){
        e.preventDefault();
        const step=e.target===range?1:5;
        seek(cursor+(['arrowleft','arrowdown'].includes(key)?-step:step));
      }else if(key==='home'||key==='end'){
        e.preventDefault();seek(key==='home'?0:duration);
      }else if(key==='k'||(key===' '&&e.target===range)){
        e.preventDefault();toggle();
      }else if(key==='m'&&!sound.hidden)volume();
      else if(key==='f')fullscreen();
    });
    document.addEventListener('keydown',e=>{if(fallback&&e.key==='Escape'){fallback=false;fit()}},opts);
    document.addEventListener('fullscreenchange',fit,opts);
    document.querySelector('#scheme')?.addEventListener('change',sizing,opts);
    systemNight.addEventListener('change',sizing,opts);
    still.addEventListener('change',()=>{
      requested=!still.matches;reconcile();sizing();
    },opts);
    function hide(){
      onScreen=false;
      seekResume=false;
      if(playing)pause();
      if(fallback){fallback=false;fit()}
    }
    document.addEventListener('visibilitychange',reconcile,opts);
    window.addEventListener('pageshow',()=>{
      const rect=panel.getBoundingClientRect();
      onScreen=rect.bottom>0&&rect.top<innerHeight&&rect.height>0;
      reconcile();
    },opts);
    window.addEventListener('pagehide',hide,opts);
    const sizes=new ResizeObserver(sizing);sizes.observe(panel);
    const visible=new IntersectionObserver(entries=>{
      const entry=entries[entries.length-1];
      onScreen=entry.isIntersecting&&entry.intersectionRatio>.02;
      reconcile();
    },{threshold:[0,.025]});
    visible.observe(panel);
    labels();sizing();ctl.hidden=false;
    return {hide,sizing,dispose(){
      clearTimeout(quiet);cancelAnimationFrame(frame);
      audio.close();events.abort();sizes.disconnect();visible.disconnect();
    }};
  }
  function mount(){
    for(const [panel,player] of players){
      if(!panel.isConnected){player.dispose();players.delete(panel)}
      else if(!panel.getClientRects().length)player.hide();
      else player.sizing();
    }
    document.querySelectorAll('.horizon[data-locale]').forEach(panel=>{
      if(!players.has(panel))players.set(panel,setup(panel));
    });
  }
  if(document.readyState==='loading')document.addEventListener('DOMContentLoaded',mount,{once:true});
  else mount();
  window.addEventListener('hashchange',mount);
})();
