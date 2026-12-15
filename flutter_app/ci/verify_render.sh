#!/usr/bin/env bash
# Launch Btmus on the emulator and prove it renders (not the white page).
set -u
mkdir -p verify
APK=$(find . -name 'btmu-3.0.5-android.apk' | head -1)
echo "APK=$APK"
adb wait-for-device
adb install -r "$APK" | tee verify/install.txt
adb logcat -c || true
adb shell am start -W -n com.ahmed.btmu/.MainActivity | tee verify/start.txt
sleep 20
adb shell dumpsys activity activities > verify/activities.txt || true
adb shell dumpsys window windows > verify/windows.txt || true
adb exec-out screencap -p > verify/screenshot.png || true
adb shell uiautomator dump /sdcard/window_dump.xml || true
adb pull /sdcard/window_dump.xml verify/window_dump.xml || true
adb logcat -d > verify/logcat.txt || true
python3 - << 'PY'
import pathlib, sys
from PIL import Image
from collections import Counter
ok=True
def check(name, cond, detail=""):
    global ok
    print(f"{'PASS' if cond else 'FAIL'}: {name} {detail}")
    ok = ok and cond
act = pathlib.Path('verify/activities.txt').read_text(errors='ignore')
win = pathlib.Path('verify/windows.txt').read_text(errors='ignore')
check('foreground', 'com.ahmed.btmu' in act and ('topResumedActivity' in act or 'mResumedActivity' in act or 'com.ahmed.btmu' in win))
# more precise line
for line in act.splitlines():
    if 'esumed' in line and 'btmu' in line: print('resumed:', line.strip())
im = Image.open('verify/screenshot.png').convert('RGB')
w,h = im.size
body = im.crop((0,int(h*0.08),w,h))
px = list(body.getdata()); n=len(px)
white = sum(1 for r,g,b in px if r>240 and g>240 and b>240)/n
dark = sum(1 for r,g,b in px if r<80 and g<80 and b<100)/n
uniq = len(Counter(px))
print(f'screenshot {im.size} white={white:.3f} dark={dark:.3f} unique={uniq}')
check('not white page', white < 0.50, f'white={white:.3f}')
check('real UI colors', uniq > 200 and dark > 0.20, f'unique={uniq} dark={dark:.3f}')
dump = pathlib.Path('verify/window_dump.xml').read_text(errors='ignore') if pathlib.Path('verify/window_dump.xml').exists() else ''
print('ui dump bytes', len(dump))
print(dump[:1500])
log = pathlib.Path('verify/logcat.txt').read_text(errors='ignore')
fatal = [l for l in log.splitlines() if 'FATAL EXCEPTION' in l]
btmu_errors = [l for l in log.splitlines() if 'com.ahmed.btmu' in l and ('AndroidRuntime' in l or 'FATAL' in l)]
print('fatal lines', fatal[:5]); print('btmu runtime', btmu_errors[:10])
check('no fatal for btmu', not btmu_errors)
startup = [l for l in log.splitlines() if 'Btmus startup' in l]
print('startup guard logs:', startup)
sys.exit(0 if ok else 1)
PY
