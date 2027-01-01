"""Run copied production scripts against isolated files and fake Android services."""
import json
import os
from pathlib import Path
import subprocess
import tempfile
import time
import unittest

SRC = Path(__file__).resolve().parents[1]


def fixture(root):
    mod = root / "module"
    private = root / "data"
    for d in (mod / "lib", private, root / "bin", root / "proc/12345", root / "proc/13456"):
        d.mkdir(parents=True)
    for path in [*SRC.glob("*.sh"), *(SRC / "lib").glob("*.sh")]:
        txt = path.read_text().replace("/data/adb/modules/dsh_keepalive", str(mod))
        txt = txt.replace("/data/adb/dsh_keepalive", str(private))
        txt = txt.replace("/system/bin/sh", "/bin/sh").replace("export PATH=", f"export PATH={root}/bin:")
        txt = txt.replace("/proc/net/tcp", str(root / "tcp"))
        txt = txt.replace("/proc/$1/status", str(root / "proc/$1/status"))
        txt = txt.replace("/proc/$proc/cmdline", str(root / "proc/$proc/cmdline"))
        (mod / path.relative_to(SRC)).write_text(txt)
    for tool in "am cmd ps pidof settings device_config curl dumpsys getprop".split():
        (root / "bin" / tool).symlink_to(SRC / "tests/android.sh")
    for pid in ("12345", "13456"):
        (root / f"proc/{pid}/status").write_text("Uid: 10123 10123 10123 10123\n")
    (root / "proc/12345/cmdline").write_bytes(b"io.github.ccch1mneyyy.dsh_app\0")
    (private / "config.conf").write_text("AUTOCHECK=0\n")
    (root / "tcp").write_text("sl local_address rem_address st\n")
    return mod, private


class TestModule(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.root = Path(self.tmp.name)
        self.mod, self.data = fixture(self.root)
        self.env = dict(os.environ, FAKE=str(self.root), PATH=str(self.root / "bin")+":"+os.environ["PATH"])
        self.ctrl = ["/bin/sh", str(self.mod / "control.sh")]

    def tearDown(self):
        if (self.data / "watch.pid").exists():
            self.runctl("restore", ok=None)
            for _ in range(50):
                if not (self.data / "watch.pid").exists():
                    break
                time.sleep(.04)
        self.tmp.cleanup()

    def runctl(self, *args, ok=True):
        r = subprocess.run(self.ctrl + list(args), text=True, capture_output=True,
                           env=self.env, timeout=22, cwd=self.root)
        if ok is not None:
            self.assertEqual(r.returncode == 0, ok, (args, r.stdout, r.stderr))
        return r.stdout

    def status(self):
        return json.loads(self.runctl("status"))

    def sock(self, uid=10123, port=3080):
        (self.root / "tcp").write_text("sl local_address rem_address st\n"
            f"0: 0100007F:{port:04X} 00000000:0000 0A 0:0 0:0 0 {uid} 0 0\n")

    def test_port_uid_http(self):
        self.assertEqual(self.status()["health"], "missing")
        self.sock(10567)
        self.assertEqual(self.status()["health"], "conflict")
        self.sock()
        s = self.status()
        self.assertEqual((s["health"],s["backend"]), ("online","direct"))
        (self.root / "code").write_text("503")
        self.assertEqual(self.status()["health"], "unresponsive")
        (self.root / "tcp").unlink()
        self.assertEqual(self.status()["health"], "unknown")

    def test_dynamic(self):
        (self.root / "extra").write_text("10123 13456 node\n10123 13457 libtawcroot.so\n")
        (self.root / "proc/13456/cmdline").write_bytes(b"node\0/bin/dsh\0web\0--port\0" + b"4500\0")
        self.sock(port=4500)
        s = self.status()
        self.assertEqual((s["health"],s["actualPort"],s["backend"]),("online",4500,"tawcroot"))

    def test_dynamic_binjs_and_ipv6(self):
        (self.root / "proc/13455").mkdir()
        (self.root / "extra").write_text(
            "10123 13455 node\n10123 13456 node\n")
        (self.root / "proc/13455/cmdline").write_bytes(
            b"node\0/opt/dsh-go/billion-context/server.mjs\0--port\0" + b"18788\0")
        (self.root / "proc/13456/cmdline").write_bytes(
            b"node\0/opt/dsh/node_modules/@deepseek-ai/dsh/lib/bin.js\0web\0"
            b"--patch\0v\0--host\0" + b"127.0.0.1\0--port\0" + b"4501\0")
        self.sock(port=4501)
        s = self.status()
        self.assertEqual((s["health"],s["actualPort"],s["backend"]),("online",4501,"direct"))
        (self.root / "extra").write_text("")
        (self.root / "tcp").write_text("sl local_address rem_address st\n")
        (self.root / "tcp6").write_text(
            "sl local_address rem_address st\n"
            "0: 00000000000000000000000001000000:0C08 "
            "00000000000000000000000000000000:0000 0A 0:0 0:0 0 10123 0 0\n")
        (self.root / "curl_ipv6_only").touch()
        s = self.status()
        self.assertEqual((s["health"],s["actualPort"]),("online",3080))

    def test_multiple_engine_ports_ambiguous(self):
        (self.root / "proc/13455").mkdir()
        (self.root / "extra").write_text(
            "10123 13455 node\n10123 13456 node\n")
        for pid, port in ((13455, 4502), (13456, 4503)):
            (self.root / f"proc/{pid}/cmdline").write_bytes(
                b"node\0/opt/dsh/node_modules/@deepseek-ai/dsh/lib/bin.js\0web\0"
                b"--port\0" + str(port).encode() + b"\0")
        self.assertEqual(self.status()["health"], "unknown")
        self.runctl("set", "PORT", "4503")
        self.sock(port=4503)
        s = self.status()
        self.assertEqual((s["health"], s["actualPort"]), ("online", 4503))

    def test_empty_doze_and_ps_fallback(self):
        (self.root / "doze_empty").touch()
        s = self.status()
        self.assertEqual(s["whitelist"], "0")
        (self.root / "no_pidof").touch()
        self.sock()
        s = self.status()
        self.assertEqual((s["appPid"],s["health"]), (12345, "online"))

    def test_status_json_when_system_reads_fail(self):
        (self.root / "no_sys").touch()
        s = self.status()
        self.assertEqual((s["limit"], s["bucket"]), ("unknown", "unknown"))

    def test_http_tool_failure_is_unverified(self):
        self.sock()
        for marker in ("curl_126", "curl_127"):
            (self.root / marker).touch()
            s = self.status()
            self.assertEqual(s["health"], "unverified")
            (self.root / marker).unlink()

    def test_partial_tcp_table_is_unknown(self):
        self.sock()
        with open(self.root / "tcp", "a") as f:
            f.write("0: 0100007F:0C08 truncated\n")
        self.assertEqual(self.status()["health"], "unknown")

    def test_pid_error_and_ps_availability(self):
        self.sock()
        (self.root / "pid_error").touch()
        s = self.status()
        self.assertEqual((s["appPid"], s["health"]), (12345, "online"))
        (self.root / "no_ps").touch()
        self.assertEqual(self.status()["health"], "unknown")

    def test_unreadable_engine_cmdline_is_unknown(self):
        (self.root / "extra").write_text("10123 13456 node\n")
        self.assertEqual(self.status()["health"], "unknown")

    def test_settings(self):
        self.runctl("set","show_advanced","0")
        self.runctl("set","interval","120")
        self.assertFalse((self.root / "writes").exists())
        self.runctl("set","phantom","1")
        self.runctl("apply")
        self.assertEqual((self.root / "monitor").read_text().strip(),"false")
        (self.root / "limit").write_text("127")
        self.runctl("restore")
        for k,v in dict(monitor="null",limit="127",bucket="30",doze="0",
                        RUN_ANY_IN_BACKGROUND="default",START_FOREGROUND="default").items():
            self.assertEqual((self.root / k).read_text().strip(),v)
        self.assertFalse(list((self.data / "original").iterdir()))

    def test_errors(self):
        (self.root / "fail").touch()
        self.runctl("apply",ok=False)
        self.assertEqual(self.status()["warning"],1)
        (self.root / "fail").unlink()
        self.runctl("apply")
        self.assertEqual(self.status()["warning"],0)
        self.runctl("set","PORT","65536",ok=False)
        self.runctl("set","SHOW_ADVANCED","no",ok=False)

    def test_readonly_and_pause(self):
        self.runctl("set","ENGINE_RESTART","1")
        self.runctl("set","FAIL_THRESHOLD","1")
        self.runctl("set","GRACE","3600")
        self.assertEqual(json.loads(self.runctl("check"))["reason"],"grace")
        (self.root / "absent").touch()
        self.runctl("check")
        self.assertFalse((self.root / "actions").exists())
        for t in ("900","3600","boot"):
            self.runctl("pause",t)
            self.assertEqual(self.status()["reason"],"paused")
        self.runctl("pause","0")
        self.assertEqual(self.status()["paused"],0)

    def test_force_limits(self):
        self.runctl("force",ok=False)
        self.runctl("force","confirm")
        self.runctl("force","confirm",ok=False)
        self.assertEqual((self.root / "actions").read_text(),"stop\nstart\n")
        self.assertGreater(self.status()["left"],0)

    def test_config(self):
        (self.data / "config.conf").write_text("AUTOCHECK=0\nPORT=0008\nbad=$(touch unexpected)\n")
        self.assertEqual(self.status()["config"]["PORT"],3080)
        self.assertFalse((self.root / "unexpected").exists())
        (self.data / "keepalive.log").write_bytes(b"x"*262144)
        self.runctl("set","grace","90")
        self.assertTrue((self.data / "keepalive.log.1").exists())

    def test_preset(self):
        self.runctl("set","DOZE","0")
        self.runctl("set","APP_RELAUNCH","0")
        before=self.status()["config"]
        self.runctl("preset")
        self.assertEqual(self.status()["locked"],1)
        self.runctl("set","BATTERY","0",ok=False)
        self.runctl("preset")
        self.assertEqual(self.status()["config"],before)

    def test_watch(self):
        self.sock()
        fake = self.data / "watch.pid"
        pid=os.getpid()
        stamp=Path(f"/proc/{pid}/stat").read_text().split()[21]
        boot=Path("/proc/sys/kernel/random/boot_id").read_text().strip()
        fake.write_text(f"{pid} {stamp} {boot}\n")
        self.assertEqual(self.status()["watchdog"],0)
        self.runctl("set","AUTOCHECK","1")
        for _ in range(60):
            if fake.exists() and not fake.read_text().startswith(str(pid)+" "):
                break
            time.sleep(.05)
        self.assertEqual(self.status()["watchdog"],1)
        identity=fake.read_text()
        self.runctl("watch")
        self.assertEqual(fake.read_text(),identity)
        self.runctl("pause","900")
        for _ in range(60):
            if "REASON=paused" in (self.data / "watch.state").read_text():
                break
            time.sleep(.05)
        self.assertEqual(self.status()["last"],"paused")
        self.runctl("set","AUTOCHECK","0")
        for _ in range(60):
            if not fake.exists():
                break
            time.sleep(.05)
        self.assertFalse(fake.exists())

    def test_boot_uninstall(self):
        for file in ("service.sh","uninstall.sh"):
            subprocess.run(["/bin/sh",str(self.mod / file)],env=self.env,check=True,timeout=8)
            if file=="service.sh":
                self.assertEqual((self.root / "bucket").read_text().strip(),"10")
        self.assertEqual((self.root / "bucket").read_text().strip(),"30")
        self.assertFalse(self.data.exists())

    def test_upgrade(self):
        (self.data / "config.conf").unlink()
        (self.mod / "config.conf").write_text("AUTOCHECK=0\nPORT=5100\nGRACE=240\nPHANTOM=1\n")
        command = 'abort() { exit 1; }; set_perm_recursive() { :; }; set_perm() { :; }; ui_print() { :; }; . "$MODPATH/customize.sh"'
        env=dict(self.env,MODPATH=str(self.mod))
        subprocess.run(["sh","-c",command],env=env,check=True)
        s=self.status()
        self.assertEqual((s["migrated"],s["config"]["PORT"],s["config"]["PHANTOM"]),(1,5100,1))
        self.runctl("set","port","4300")
        subprocess.run(["sh","-c",command],env=env,check=True)
        self.assertEqual(self.status()["config"]["PORT"],4300)

    def test_restore_retry(self):
        self.runctl("apply")
        (self.root / "fail").touch()
        self.runctl("uninstall",ok=False)
        self.assertTrue((self.data / "original/bucket").is_file())
        (self.root / "fail").unlink()
        self.runctl("restore")
        self.assertEqual((self.root / "bucket").read_text().strip(),"30")

    def test_timing(self):
        subprocess.run(["/bin/sh",str(SRC / "tests/timing.sh"),str(self.mod)],
                       env=self.env,check=True,timeout=6,cwd=self.root)


if __name__ == "__main__":
    unittest.main(verbosity=2)
