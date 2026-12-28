#!/usr/bin/env bash
set -euo pipefail
APP=com.thanoon.injaz
OUT=store/play
mkdir -p "$OUT"
adb shell wm size 1080x1920
adb shell wm density 420
adb shell cmd uimode night no
adb shell settings put system font_scale 1.0
adb install -r build/app/outputs/flutter-apk/app-debug.apk
adb shell am start -W -n "$APP/.MainActivity"
sleep 8
adb shell am force-stop "$APP"
# Inject only synthetic records into the disposable, debuggable emulator app.
day=$(adb shell date +%Y-%m-%d | tr -d '\r')
python3 - "$day" > /tmp/injaz_demo.json <<'PY'
import json,sys
day=sys.argv[1]
stamp=day+'T07:00:00Z'
def task(id,title,desc,status,priority,tag,due,subtasks=None):
    return dict(id=id,title=title,description=desc,status=status,priority=priority,tag=tag,
      date_assigned=day,due_time=due,subtasks=subtasks or [],completed_at=stamp if status=='completed' else None,
      created_at=stamp,updated_at=stamp,deleted=False,dirty=True)
def idea(id,title,desc,pinned):
    return dict(id=id,title=title,description=desc,images=[],voice='',pinned=pinned,created_at=stamp,
      updated_at=stamp,deleted=False,dirty=True)
print(json.dumps(dict(owner=None,offline_chosen=True,name='',bio='',tasks=[
  task('demo-task-1','Prepare the weekly plan','Organize this week in one place','pending','high','Planning','09:00',
    [dict(id='step1',title='Review priorities',done=True),dict(id='step2',title='Plan the next steps',done=False)]),
  task('demo-task-2','Finish project review','Check notes before the meeting','in_progress','medium','Work','13:00'),
  task('demo-task-3','Read 10 pages','Daily reading goal','completed','low','Personal','07:30')],
  ideas=[idea('demo-idea-1','Weekend project','A small tool to keep useful ideas and next steps together.',True),
         idea('demo-idea-2','A better routine','Make time for learning and reflection.',False)])))
PY
adb shell "run-as $APP mkdir -p app_flutter/profiles/guest/media"
adb shell "run-as $APP sh -c 'cat > app_flutter/profiles/guest/injaz_data.json'" < /tmp/injaz_demo.json
adb shell "run-as $APP test -s app_flutter/profiles/guest/injaz_data.json"
adb shell am start -W -n "$APP/.MainActivity"
sleep 6
adb shell uiautomator dump /sdcard/injaz-home.xml >/dev/null
adb pull /sdcard/injaz-home.xml /tmp/injaz-home.xml >/dev/null
# The Flutter tree should contain the actual seeded task and current screen.
grep -q 'Prepare the weekly plan' /tmp/injaz-home.xml
adb exec-out screencap -p > "$OUT/01-home.png"
# Open the actual more menu, then tap the All ideas semantic label.
adb shell input tap 1000 150
sleep 2
adb shell uiautomator dump /sdcard/injaz-menu.xml >/dev/null
adb pull /sdcard/injaz-menu.xml /tmp/injaz-menu.xml >/dev/null
python3 - /tmp/injaz-menu.xml <<'PY'
import xml.etree.ElementTree as ET, re, subprocess,sys
root=ET.parse(sys.argv[1]).getroot()
for node in root.iter('node'):
    if 'All ideas' in (node.get('text','')+' '+node.get('content-desc','')):
        x1,y1,x2,y2=map(int,re.findall(r'\d+',node.get('bounds','')))
        subprocess.run(['adb','shell','input','tap',str((x1+x2)//2),str((y1+y2)//2)],check=True)
        break
else:
    raise RuntimeError('All ideas not found in actual Android view')
PY
sleep 2
adb shell uiautomator dump /sdcard/injaz-ideas.xml >/dev/null
adb pull /sdcard/injaz-ideas.xml /tmp/injaz-ideas.xml >/dev/null
grep -q 'Weekend project' /tmp/injaz-ideas.xml
grep -q 'A better routine' /tmp/injaz-ideas.xml
adb exec-out screencap -p > "$OUT/02-ideas.png"
printf 'Native Android emulator; actual application main.dart; compile flag INJAZ_CLOUD_SYNC=false; seeded synthetic tasks and ideas only.\nSource commit %s\n' "$GITHUB_SHA" > "$OUT/README.txt"
