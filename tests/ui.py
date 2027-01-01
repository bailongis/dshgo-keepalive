"""Optional mobile Chromium smoke test. Uses a mock bridge, never runs root commands."""
from pathlib import Path
import json
import os
import shutil
import subprocess
import tempfile
from playwright.sync_api import sync_playwright
from test import SRC, fixture

with tempfile.TemporaryDirectory() as tmp, sync_playwright() as p:
    root=Path(tmp)
    mod,_=fixture(root)
    state=json.loads(subprocess.check_output(["sh",str(mod/"control.sh"),"status"],env=dict(os.environ,FAKE=tmp)))
    state.update(appPid=12345,health="online",backend="tawcroot",watchdog=1,next=280,age=20)
    state["config"]["AUTOCHECK"]=1
    browser=p.chromium.launch(executable_path=shutil.which("chromium"),args=["--no-sandbox"])
    page=browser.new_page(viewport={"width":390,"height":844})
    errors=[]
    page.on("pageerror",lambda e: errors.append(str(e)))
    page.add_init_script("window.state="+json.dumps(state)+""";
      window.ops=[];
      window.ksu={exec(cmd,opts,cb){
        const op=cmd.split('control.sh ')[1];
        if(op==='status') return window[cb](0,JSON.stringify(window.state),'');
        ops.push(op);
        if(op.startsWith('pause ')) state.paused=Number(op.split(' ')[1]);
        if(op==='apply') return window[cb](1,'','模拟写入失败');
        window[cb](0,'ok','');
      }};""")
    page.goto((SRC/"webroot/index.html").as_uri())
    assert page.locator("#badge").inner_text()=="运行正常"
    for width,theme in [(390,"light"),(320,"dark"),(480,"light")]:
        page.set_viewport_size({"width":width,"height":840})
        page.emulate_media(color_scheme=theme)
        assert page.evaluate("document.documentElement.scrollWidth<=innerWidth")
        if os.getenv("DSH_SHOTS"):
            page.screenshot(path=str(Path(os.environ["DSH_SHOTS"])/f"ui-{width}.png"))
    page.click("#check")
    assert page.evaluate("ops.length")==0
    page.click("#pause")
    page.click('[data-pause="900"]')
    assert page.locator("#pause").inner_text()=="恢复保活"
    page.click("#pause")
    page.fill("#PORT","65536")
    page.click("#savePORT")
    assert "65535" in page.inner_text("#message")
    page.fill("#PORT","3081")
    page.click("#savePORT")
    assert page.evaluate("ops.at(-1)")=="set PORT 3081"
    page.click("#apply")
    assert "模拟写入失败" in page.inner_text("#message")
    page.click("#force")
    page.click("#cancel")
    assert "force confirm" not in page.evaluate("ops")
    page.click("#force")
    page.click("#ok")
    assert page.evaluate("ops.at(-1)")=="force confirm"
    page.click("#restore")
    page.click("#cancel")
    assert "restore" not in page.evaluate("ops")
    assert not errors,errors
    browser.close()
    print("WebUI OK: 320/390/480px, light/dark, validation, error and confirmation flows")
