(() => {
  "use strict";

  const MOD = "/data/adb/modules/dsh_keepalive";
  const PKG = "io.github.ccch1mneyyy.dsh_app";
  const CTRL = "sh " + MOD + "/control.sh";
  const $ = (id) => document.getElementById(id);
  const STRATEGY_LABEL = { auto: "自动", proot: "PRoot", tawcroot: "tawcroot", direct: "直接引擎" };
  const BACKEND_LABEL = { none: "未检测到", auto: "自动（端口）", proot: "PRoot", tawcroot: "tawcroot", direct: "直接引擎（端口）" };
  let state = {};

  function toast(msg) {
    try { if (window.ksu && ksu.toast) ksu.toast(String(msg)); } catch (_) {}
  }

  // KernelSU WebUI bridge: ksu.exec(command, optionsJson, callbackName)
  function exec(cmd) {
    return new Promise((resolve) => {
      if (!window.ksu || typeof ksu.exec !== "function") {
        resolve({ errno: -1, stdout: "", stderr: "KernelSU WebUI 桥不可用；请从 SukiSU 模块页打开" });
        return;
      }
      const cb = "dsh_cb_" + Math.random().toString(36).slice(2);
      let done = false;
      const finish = (r) => {
        if (done) return;
        done = true;
        delete window[cb];
        resolve(r);
      };
      window[cb] = (errno, stdout, stderr) => finish({ errno: Number(errno), stdout: stdout || "", stderr: stderr || "" });
      try {
        ksu.exec(cmd, "{}", cb);
      } catch (e) {
        finish({ errno: -1, stdout: "", stderr: String(e) });
      }
      setTimeout(() => finish({ errno: -1, stdout: "", stderr: "命令超时" }), 20000);
    });
  }

  async function load() {
    const res = await exec(CTRL + " status");
    if (res.errno !== 0) {
      $("badge").textContent = "读取失败";
      $("badge").className = "badge bad";
      $("meta").textContent = (res.stderr || res.stdout || "status failed").trim();
      return;
    }
    try {
      state = JSON.parse(res.stdout.trim());
    } catch (e) {
      $("badge").textContent = "解析失败";
      $("badge").className = "badge bad";
      $("meta").textContent = res.stdout.trim();
      return;
    }
    render();
  }

  function render() {
    const s = state;
    const appOk = !!s.app;
    const engOk = !!s.engine;
    const backend = s.backend || "none";
    const strategy = s.strategy || "auto";
    const match = s.strategyMatch !== 0;

    const badge = $("badge");
    badge.className = "badge";
    if (!appOk) {
      badge.textContent = "App 未运行";
      badge.classList.add("bad");
    } else if (!engOk) {
      badge.textContent = "引擎未运行";
      badge.classList.add("warn");
    } else if (!match) {
      badge.textContent = "策略不匹配";
      badge.classList.add("warn");
    } else {
      badge.textContent = "运行正常";
      badge.classList.add("ok");
    }

    $("app").textContent = appOk ? "运行中" : "未运行";
    $("engine").textContent = engOk ? "运行中" : "未运行";
    $("watchdog").textContent = s.watchdog ? "运行中" : "未运行";
    $("backend").textContent = BACKEND_LABEL[backend] || backend;

    document.querySelectorAll('input[name="strategy"]').forEach((el) => {
      const on = el.value === strategy;
      el.checked = on;
      const option = el.closest(".option");
      if (option) option.classList.toggle("selected", on);
    });

    const hint = $("strategyHint");
    if (backend === "none") {
      hint.textContent = "未检测到运行中的容器";
    } else if (match) {
      hint.textContent = "检测到 " + (BACKEND_LABEL[backend] || backend);
    } else {
      hint.textContent = "检测到 " + (BACKEND_LABEL[backend] || backend) + "，与所选策略不一致";
    }

    $("phantom").checked = !!s.phantom;
    $("doze").checked = !!s.doze;
    $("battery").checked = !!s.battery;
    $("swipe").checked = !!s.swipe;
    $("autocheck").checked = !!s.autocheck;
    $("appRelaunch").checked = !!s.appRelaunch;
    $("engineRestart").checked = !!s.engineRestart;
    $("interval").value = s.interval || 300;
    $("showAdvanced").checked = !!s.showAdvanced;
    $("port").value = s.port || 3080;
    $("grace").value = s.grace || 180;
    $("failThreshold").value = s.failThreshold || 2;
    $("portView").textContent = String(s.port || 3080);
    $("failView").textContent = (s.failCount || 0) + " / " + (s.failThreshold || 2);

    $("phantomSetting").textContent = s.phantomSetting || "—";
    $("maxPhantom").textContent = s.maxPhantom || "—";
    $("bucket").textContent = s.bucket || "—";
    $("meta").textContent = "策略 " + (STRATEGY_LABEL[strategy] || strategy) +
      " · Doze " + (s.dozeListed ? "已加入" : "未加入") +
      " · bucket " + (s.bucket || "?") +
      " · phantom " + (s.phantomSetting || "?");

    const locked = !!(s.swipe && s.battery && s.doze && s.appRelaunch);
    const lock = $("lock");
    lock.textContent = locked ? "已锁定" : "锁定";
    lock.classList.toggle("on", locked);

    $("advanced").classList.toggle("hidden", !s.showAdvanced);
  }

  async function setKey(key, value) {
    const res = await exec(CTRL + " set " + key + " " + value);
    if (res.errno !== 0) toast((res.stderr || res.stdout || "设置失败").trim());
    await load();
  }

  async function setLocked() {
    const locked = !!(state.swipe && state.battery && state.doze && state.appRelaunch);
    if (locked) {
      await setKey("swipe", 0);
      toast("已关闭防清理锁定");
    } else {
      await setKey("swipe", 1);
      await setKey("battery", 1);
      await setKey("doze", 1);
      await setKey("phantom", 1);
      await setKey("app_relaunch", 1);
      toast("已锁定：Doze、省电无限制、phantom、前台放行与 App 拉起");
    }
  }

  $("lock").addEventListener("click", setLocked);

  document.querySelectorAll('input[name="strategy"]').forEach((el) => {
    el.addEventListener("change", async (e) => {
      if (!e.target.checked) return;
      const value = e.target.value;
      await setKey("strategy", value);
      toast("运行策略：" + (STRATEGY_LABEL[value] || value));
    });
  });

  [["phantom", "phantom"], ["doze", "doze"], ["battery", "battery"],
   ["swipe", "swipe"], ["autocheck", "autocheck"],
   ["appRelaunch", "app_relaunch"], ["engineRestart", "engine_restart"]].forEach(([id, key]) => {
    $(id).addEventListener("change", (e) => setKey(key, e.target.checked ? 1 : 0));
  });

  $("showAdvanced").addEventListener("change", (e) => {
    state.showAdvanced = e.target.checked ? 1 : 0;
    render();
    setKey("show_advanced", e.target.checked ? 1 : 0);
  });

  $("saveInterval").addEventListener("click", async () => {
    let v = parseInt($("interval").value, 10);
    if (!Number.isFinite(v)) v = 300;
    v = Math.max(30, Math.min(3600, v));
    $("interval").value = v;
    await setKey("interval", v);
    toast("检查间隔已设为 " + v + " 秒");
  });

  $("savePort").addEventListener("click", async () => {
    let v = parseInt($("port").value, 10);
    if (!Number.isFinite(v)) v = 3080;
    v = Math.max(1, Math.min(65535, v));
    $("port").value = v;
    await setKey("port", v);
    toast("引擎端口已设为 " + v);
  });

  $("saveGrace").addEventListener("click", async () => {
    let v = parseInt($("grace").value, 10);
    if (!Number.isFinite(v)) v = 180;
    v = Math.max(30, Math.min(3600, v));
    $("grace").value = v;
    await setKey("grace", v);
    toast("启动宽限已设为 " + v + " 秒");
  });

  $("saveFailThreshold").addEventListener("click", async () => {
    let v = parseInt($("failThreshold").value, 10);
    if (!Number.isFinite(v)) v = 2;
    v = Math.max(1, Math.min(10, v));
    $("failThreshold").value = v;
    await setKey("fail_threshold", v);
    toast("连续失败次数已设为 " + v);
  });

  $("apply").addEventListener("click", async () => {
    const res = await exec(CTRL + " apply");
    toast(res.errno === 0 ? "已应用全部设置" : (res.stderr || "应用失败").trim());
    await load();
  });

  $("check").addEventListener("click", async () => {
    const res = await exec(CTRL + " check");
    const out = (res.stdout || res.stderr || "").trim();
    toast(out || "检查完成");
    await load();
  });

  $("launch").addEventListener("click", async () => {
    const res = await exec(CTRL + " launch");
    toast(res.errno === 0 ? "已尝试启动 DSH" : (res.stderr || "启动失败").trim());
    setTimeout(load, 1200);
  });

  $("sys").addEventListener("click", () => {
    exec("am start -a android.settings.APPLICATION_DETAILS_SETTINGS -d package:" + PKG);
    toast("已打开系统应用设置");
  });

  $("showLog").addEventListener("click", async () => {
    const box = $("logBox");
    if (!box.classList.contains("hidden")) {
      box.classList.add("hidden");
      $("showLog").textContent = "查看最近日志";
      return;
    }
    const res = await exec(CTRL + " log");
    box.textContent = (res.stdout || res.stderr || "暂无日志").trim();
    box.classList.remove("hidden");
    $("showLog").textContent = "收起日志";
  });

  if (document.readyState === "loading") {
    document.addEventListener("DOMContentLoaded", load);
  } else {
    load();
  }
})();
