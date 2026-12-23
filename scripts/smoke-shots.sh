#!/bin/zsh
# Screenshots of the app on demo data across days, personas and pages, tiled into contact sheets.
# Usage: scripts/smoke-shots.sh <simulator udid> <output folder>
# The app must already be built for the Simulator (DerivedData/Build/Products/Debug-iphonesimulator/battery.app).
set -e
S=$1; O=$2; mkdir -p $O
app=DerivedData/Build/Products/Debug-iphonesimulator/battery.app
bundle_id=$(plutil -extract CFBundleIdentifier raw "$app/Info.plist")
xcrun simctl install "$S" "$app"
shot() { # name, then launch arguments
  local name=$1; shift
  xcrun simctl terminate "$S" "$bundle_id" >/dev/null 2>&1 || true
  xcrun simctl launch "$S" "$bundle_id" -DemoData "$@" >/dev/null
  sleep 4.5
  xcrun simctl io $S screenshot $O/$name.png >/dev/null 2>&1
}
for d in 0 1 2 3 4 5 6 8 10 13 20 40; do shot today-day$(printf %02d $d) -Section today -DaysBack $d; done
for p in ringOnly twoSleepSources unstagedSleep daySleeper firstWeek phoneOnly; do shot today-$p -Section today -Persona $p; done
for page in battery stress sleep steps heart weight; do
  for d in 0 3 13; do shot $page-day$(printf %02d $d) -Section $page -DaysBack $d; done
  for p in ringOnly phoneOnly firstWeek; do shot $page-$p -Section $page -Persona $p; done
done
# Blood pressure opens from the heart page, so it is reached as a pushed page.
for d in 0 3 13; do shot pressure-day$(printf %02d $d) -Route pressure -DaysBack $d; done
for p in ringOnly phoneOnly firstWeek; do shot pressure-$p -Route pressure -Persona $p; done
for s in day month year; do shot pressure-$s -Route pressure -PressureSpan $s; done
python3 - $O <<'PY'
import sys, glob, os
from PIL import Image
O = sys.argv[1]
def sheet(names, out, cols, crop=0.62, sc=0.3):
    ims = [Image.open(f'{O}/{n}.png') for n in names]
    w, h = ims[0].size; tw, th = int(w*sc), int(h*crop*sc)
    rows = (len(ims)+cols-1)//cols
    s = Image.new('RGB', (tw*cols, th*rows), 'white')
    for i, im in enumerate(ims):
        s.paste(im.crop((0, 0, w, int(h*crop))).resize((tw, th)), ((i%cols)*tw, (i//cols)*th))
    s.save(f'{O}/{out}.jpg', quality=85)
days = [f'today-day{d:02d}' for d in (0,1,2,3,4,5,6,8,10,13,20,40)]
sheet(days[:6], 'sheet-today-days-1', 6, crop=0.95)
sheet(days[6:], 'sheet-today-days-2', 6, crop=0.95)
sheet([f'today-{p}' for p in ('ringOnly','twoSleepSources','unstagedSleep','daySleeper','firstWeek','phoneOnly')], 'sheet-today-personas', 6, crop=0.95)
for page in ('battery','stress','sleep','steps','heart','pressure','weight'):
    sheet([f'{page}-{k}' for k in ('day00','day03','day13','ringOnly','phoneOnly','firstWeek')], f'sheet-{page}', 6, crop=0.95)
PY
