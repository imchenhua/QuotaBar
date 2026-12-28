"""安装已校验的应用，保留旧版本和本地账号数据。"""
from pathlib import Path
import datetime, json, shutil, subprocess, plistlib
root=Path(__file__).resolve().parents[1]
home=Path.home()
source=root/'build/QuotaBar.app'
info=plistlib.loads((source/'Contents/Info.plist').read_bytes())
version=info['CFBundleShortVersionString']
if info['CFBundleIdentifier'] != 'dev.rebon.quotabar':
    raise SystemExit('应用标识不匹配，取消安装。')
subprocess.run(['codesign','--verify','--deep','--strict',str(source)],check=True)
expected=str(home/'Applications/QuotaBar.app/Contents/MacOS/QuotaBar')
for line in subprocess.run(['ps','-axww','-o','comm='],capture_output=True,text=True,check=True).stdout.splitlines():
    if line.strip()==expected: raise SystemExit('QuotaBar is still running; install stopped.')
stage=home/'Applications/QuotaBar-stage.app'
if stage.exists(): raise SystemExit('Staging directory already exists; inspect it first.')
shutil.copytree(source,stage,symlinks=True)
subprocess.run(['codesign','--verify','--deep','--strict',str(stage)],check=True)
target=home/'Applications/QuotaBar.app'
backup_root=root/'releases.noindex'
backup=backup_root/datetime.datetime.now().strftime('%Y%m%d-%H%M%S')
backup.mkdir(parents=True)
previous=backup/'QuotaBar.app'
if target.exists(): target.rename(previous)
try:
    stage.rename(target)
except OSError:
    if previous.exists(): previous.rename(target)
    raise
(root/'last-install.json').write_text(json.dumps({'version':version,'backup':str(backup),
    'autoStartRestored':False},indent=2))
print(f'已安装 QuotaBar {version}，备份：{backup}')
