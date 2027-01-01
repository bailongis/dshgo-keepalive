(() => {
  "use strict";
  const $ = id => document.getElementById(id);
  const ctrl = "sh /data/adb/modules/dsh_keepalive/control.sh ";
  const pkg = "io.github.ccch1mneyyy.dsh_app";
  const switches = [
    ["automatic","AUTOCHECK","自动巡检","关闭后停止巡检进程"],
    ["automatic","APP_RELAUNCH","应用消失后拉起","可能将 DSH Go 带到前台"],
    ["automatic","ENGINE_RESTART","引擎掉线自动重启","强停整个应用，可能中断任务。默认关闭"],
    ["system","DOZE","Doze 白名单","只调整 DSH Go 的用户白名单"],
    ["system","BATTERY","后台运行放行","后台 AppOps 和活跃待机分组"],
    ["system","SWIPE","前台服务放行","调整 START_FOREGROUND 权限"],
    ["system","PHANTOM","放宽 phantom 限制","全局生效，会影响其他应用。默认关闭"],
    ["more","SHOW_ADVANCED","高级设置","检测策略、重启限制与日志"],
    ["tuning","HTTP_CHECK","本机 HTTP 检查","无凭据访问回环地址，最多约 4 秒"]
  ];
  const fields = [
    ["PORT","备用端口",1,65535,"优先使用识别出的 DSH Web 端口"],
    ["INTERVAL","正常间隔",30,3600,"秒"],
    ["GRACE","启动宽限",30,3600,"秒"],
    ["FAIL_THRESHOLD","失败阈值",1,10,"次"],
    ["RESTART_COOLDOWN","恢复冷却",60,86400,"秒"],
    ["MAX_RESTARTS","恢复上限",1,10,"次，含应用拉起与确认重启"],
    ["RESTART_WINDOW","统计窗口",300,86400,"秒"]
  ];
  const health = {online:"响应正常", listening:"已监听", absent:"应用未运行", unknown:"无法判断",
    unverified:"缺少探测工具", unresponsive:"响应异常", conflict:"端口冲突", missing:"未监听"};
  const reasons = {healthy:"检测正常",limited:"恢复限流中", grace:"启动宽限中", waiting:"等待连续失败确认",
    observe:"仅观察，自动重启已关",never_seen:"本进程尚未确认过引擎在线", mismatch:"后端与策略不匹配",
    paused:"巡检已暂停", eligible:"等待巡检复核", launched:"已拉起应用", launch_failed:"拉起失败",stop_failed:"停止失败",
    changed:"状态已变化，取消操作", user_locked:"等待主用户解锁", idle:"尚未巡检", recovering:"正在恢复",storage_error:"状态保存失败", ...health};
  const presets = ["DOZE","SWIPE","BATTERY","AUTOCHECK","APP_RELAUNCH"];
  let data, busy=false, serial=0;
  function text(id,v) { $(id).textContent=v; }
  function message(v,err=false) {
    text("message",v);
    $("message").hidden=!v;
    $("message").classList.toggle("danger",err);
  }
  function exec(command) {
    return new Promise((resolve,reject)=>{
      if (!window.ksu || typeof window.ksu.exec!=="function") {
        reject(new Error("请从 KernelSU 或 SukiSU 模块页打开 WebUI")); return;
      }
      const cb="dshResult"+(++serial);
      const timer=setTimeout(()=>{
        delete window[cb]; reject(new Error("命令超时，请先刷新核对结果"));
      },45000);
      window[cb]=(code,out,err)=>{
        clearTimeout(timer); delete window[cb];
        if (Number(code)!==0) reject(new Error((err||out||"命令失败").trim()));
        else resolve((out||"").trim());
      };
      try { window.ksu.exec(command,"{}",cb); } catch(e) {
        clearTimeout(timer); delete window[cb]; reject(e);
      }
    });
  }
  function confirmAction(title,body) {
    return new Promise(resolve=>{
      text("ask",title); text("why",body);
      const box=$("confirm");
      box.returnValue="";
      box.onclose=()=>resolve(box.returnValue==="yes");
      $("cancel").onclick=()=>box.close();
      $("ok").onclick=()=>box.close("yes");
      box.showModal();
    });
  }
  const seconds=n=>n>=3600?Math.floor(n/3600)+" 小时 "+Math.floor(n%3600/60)+" 分钟":
    n>=60?Math.floor(n/60)+" 分 "+n%60+" 秒":n+" 秒";
  function render(s) {
    data=s;
    const c=s.config;
    text("app",s.appPid?"PID "+s.appPid:s.health==="absent"?"未运行":"未确认");
    text("engine",health[s.health]||"未知");
    text("watch",!c.AUTOCHECK?"已关闭":!s.watchdog?"未运行":s.stale?"心跳超时":s.paused?"已暂停":"运行中");
    const ok=["online","listening"].includes(s.health) && s.match;
    const problem=c.AUTOCHECK && (!s.watchdog||s.stale);
    text("badge",problem?"巡检异常":s.paused?"已暂停":!c.AUTOCHECK?"仅查看":ok?"运行正常":"需要关注");
    $("badge").className="badge "+(problem?"bad":ok&&!s.paused&&c.AUTOCHECK?"ok":"warn");
    text("backend",({direct:"直接引擎（推测）",proot:"PRoot",tawcroot:"tawcroot",unknown:"未确认"})[s.backend]+" · "+s.actualPort);
    text("decision",(reasons[s.reason]||"未知")+" · 连续失败 "+s.failures+" / "+c.FAIL_THRESHOLD);
    text("timing",s.paused===-1?"重启设备后恢复":s.paused?seconds(s.paused)+" 后恢复":
      s.watchdog?"上次心跳 "+seconds(s.age)+" 前 · 下次巡检约 "+seconds(s.next)+" 后":"巡检服务未运行");
    $("warning").hidden=!s.warning;
    $("migration").hidden=!s.migrated;
    $("preset").classList.toggle("on",!!s.locked);
    text("preset",s.locked?"撤销保护":"一键保护");
    text("pause",s.paused?"恢复保活":"暂停保活");
    $("pauses").hidden=true;
    for (const [,key] of switches) {
      $(key).checked=!!c[key];
      $(key).disabled=!!s.locked&&presets.includes(key);
    }
    for (const [key] of fields) {
      if (!$(key).dataset.dirty) $(key).value=c[key];
    }
    $("strategy").value=c.STRATEGY;
    $("advanced").hidden=!c.SHOW_ADVANCED;
    $("details").textContent="";
    for (const [label,val] of [
      ["当前进程已观测",seconds(s.uptime)],["上次巡检",reasons[s.last]||s.last],
      ["窗口内恢复尝试",s.count+" / "+c.MAX_RESTARTS],["本次开机尝试",s.total+" 次"],
      ["限流剩余",seconds(s.left)],["phantom 监控",s.monitor],["phantom 上限",s.limit],
      ["Doze 用户白名单",({"1":"已加入","0":"未加入"})[s.whitelist]||"未确认"],["待机分组",s.bucket]
    ]) {
      const row=document.createElement("div"); row.className="kv";
      row.append(document.createElement("span"),document.createElement("b"));
      row.firstChild.textContent=label; row.lastChild.textContent=val;
      $("details").append(row);
    }
  }
  async function run(action="",success="") {
    if (busy) return;
    busy=true;
    const main=document.querySelector("main");
    main.inert=true;
    main.setAttribute("aria-busy","true");
    message(action?"正在执行…":"正在检查…");
    let error="";
    try {
      if (action==="sys") await exec("am start --user 0 -a android.settings.APPLICATION_DETAILS_SETTINGS -d package:"+pkg);
      else if (action==="log") {
        text("logBox",await exec(ctrl+"log")||"暂无记录");
        $("logBox").hidden=false; text("log","收起日志");
      } else if (action) await exec(ctrl+action);
    } catch(e) { error=e.message; }
    try { render(JSON.parse(await exec(ctrl+"status"))); }
    catch(e) {
      text("badge","读取失败");
      if (!error) error=e.message;
      else if (!error.includes(e.message)) error+=" · "+e.message;
    } finally {
      main.inert=false; main.removeAttribute("aria-busy"); busy=false;
      message(error||success,!!error);
    }
  }
  // Markup below is assembled only from constant descriptors.
  for (const [group,key,label,hint] of switches) {
    $(group).insertAdjacentHTML("beforeend",'<div class="row"><label class="row-text" for="'+key+'"><b>'+label+'</b><small>'+hint+'</small></label><label class="switch"><input type="checkbox" id="'+key+'"><i></i></label></div>');
    $(key).onchange=async()=>{
      const on=$(key).checked;
      if (on&&["ENGINE_RESTART","PHANTOM"].includes(key)&&!await confirmAction(label,hint+"。确认启用？")) {
        $(key).checked=false; return;
      }
      run("set "+key+" "+Number(on),"已保存");
    };
  }
  for (const [key,label,min,max,hint] of fields) {
    $("tuning").insertAdjacentHTML("beforeend",'<div class="row"><label class="row-text" for="'+key+'"><b>'+label+'</b><small>'+min+'–'+max+' '+hint+'</small></label><div class="inline"><input type="number" inputmode="numeric" id="'+key+'" min="'+min+'" max="'+max+'"><button class="mini" id="save'+key+'">保存</button></div></div>');
    $(key).oninput=()=>$(key).dataset.dirty="1";
    $("save"+key).onclick=()=>{
      const n=Number($(key).value);
      if (!Number.isInteger(n)||n<min||n>max) return message("请输入 "+min+" 到 "+max+" 之间的整数",true);
      delete $(key).dataset.dirty;
      run("set "+key+" "+n,"已保存"+label);
    };
  }
  $("strategy").onchange=()=>{
    const v=$("strategy").value;
    if (["auto","proot","tawcroot","direct"].includes(v)) run("set STRATEGY "+v,"策略已更新");
  };
  $("check").onclick=()=>run("","已刷新，本次检查不会触发重启");
  $("preset").onclick=()=>run("preset","保护配置已更新");
  $("pause").onclick=()=>data?.paused?run("pause 0","已取消暂停"):$("pauses").hidden=!$("pauses").hidden;
  for (const b of document.querySelectorAll("[data-pause]")) b.onclick=()=>{
    if (["900","3600","boot"].includes(b.dataset.pause)) run("pause "+b.dataset.pause,"已暂停自动恢复");
  };
  $("launch").onclick=()=>run("launch","已检测到应用进程");
  $("apply").onclick=()=>run("apply","已核对系统设置");
  $("sys").onclick=()=>run("sys");
  $("log").onclick=()=>{
    if ($("logBox").hidden) run("log");
    else { $("logBox").hidden=true; text("log","查看日志"); }
  };
  $("force").onclick=async()=>{
    if (await confirmAction("强制重启 DSH Go？","将强停整个应用，可能中断任务。此次忽略暂停、启动宽限和失败阈值，仍受恢复限流保护。")) run("force confirm","应用已重新拉起，请等待引擎启动");
  };
  $("restore").onclick=async()=>{
    if (await confirmAction("停用保活并还原？","关闭巡检、恢复和系统开关，仅还原有备份且当前仍为模块写入值的项目。")) run("restore","已停用，未接管的设置保持原样");
  };
  document.addEventListener("visibilitychange",()=>{ if (!document.hidden&&!$("confirm").open) run(); });
  run();
})();
