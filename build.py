#!/usr/bin/env python3
"""Build reproducible manager and source archives without third-party dependencies."""
from hashlib import sha256
from pathlib import Path
from zipfile import ZipFile, ZipInfo, ZIP_DEFLATED
from argparse import ArgumentParser
import json
import re
import stat

root = Path(__file__).resolve().parent
parser = ArgumentParser()
parser.add_argument("--out", type=Path, default=root/"dist")
parser.add_argument("--release-url", help="HTTPS directory for the actual published ZIP and changelog")
args = parser.parse_args()
args.out.mkdir(parents=True, exist_ok=True)
prop = dict(line.split("=",1) for line in (root/"module.prop").read_text(encoding="utf8").splitlines() if "=" in line)
version = prop["version"]
if not re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+",version):
    raise ValueError("Invalid version")
name = f"dsh-keepalive-{version}"
module = ("module.prop service.sh control.sh customize.sh uninstall.sh lib/storage.sh "
          "lib/policy.sh lib/probe.sh lib/watch.sh webroot/index.html webroot/app.js webroot/style.css").split()
sources = module + "README.md CHANGELOG.md tests/android.sh tests/timing.sh tests/test.py tests/ui.py build.py".split()
for f in ("webroot/index.html","control.sh","README.md","CHANGELOG.md"):
    if version not in (root/f).read_text(encoding="utf8"):
        raise ValueError(f"Inconsistent version in {f}")


def archive(filename, files, prefix=""):
    target=args.out/filename
    with ZipFile(target,"w") as z:
        for item in sorted(files):
            info=ZipInfo(prefix+item)
            info.create_system=3
            mode=0o755 if item.endswith(".sh") or item=="build.py" else 0o644
            info.external_attr=(stat.S_IFREG | mode) << 16
            raw=(root/item).read_bytes().replace(b"\r\n",b"\n")
            z.writestr(info,raw,compress_type=ZIP_DEFLATED,compresslevel=9)
    with ZipFile(target) as z:
        assert z.testzip() is None and len(z.namelist())==len(files)
    print(sha256(target.read_bytes()).hexdigest(),filename)


archive(name+".zip",module)
archive(name+"-source.zip",sources,name+"/")
if args.release_url:
    base=args.release_url.rstrip("/")
    if not base.startswith("https://"):
        raise ValueError("Expected an HTTPS release directory")
    manifest=dict(version=version,versionCode=int(prop["versionCode"]),
                  zipUrl=f"{base}/{name}.zip",changelog=f"{base}/CHANGELOG.md")
    (args.out/"update.json").write_text(json.dumps(manifest,indent=2)+"\n",encoding="utf8")
