#!/bin/bash
# 本轮收尾流水线：编译 → 全量测试 → 出包 → 重写演示数据 → 离屏渲染
set -uo pipefail
cd "$(dirname "$0")"

echo "########## 1. 编译测试二进制"
bash build_tests.sh --build 2>&1 | grep -E "error|使用 SDK|完成" | head -20
if [ ! -x .build/test/SmokeTest ]; then echo "!! 测试二进制没编出来，停"; exit 1; fi

echo "########## 2. 全量测试"
script -q /tmp/testlog_final.txt .build/test/SmokeTest >/dev/null 2>&1
echo "测试退出码：$?"
tail -12 /tmp/testlog_final.txt

echo "########## 3. 完整构建出包"
bash build_macos.sh 2>&1 | tail -6

echo "########## 4. 重新编译 seed / shot"
source ./sdk.sh
SDK="$(pick_sdk 2>/dev/null)"
swiftc -I .build -L .build -lMeetingCore -sdk "$SDK" -target arm64-apple-macos13.0 \
  -framework SwiftUI -framework AVFoundation -framework AppKit -o .build/seed \
  Tools/seed.swift Sources/MeetingScribe/AppState.swift Sources/MeetingScribe/Notifications.swift \
  Sources/MeetingScribe/Services/*.swift Sources/MeetingScribe/Views/CommonViews.swift 2>&1 | grep error | head -5
swiftc -I .build -L .build -lMeetingCore -sdk "$SDK" -target arm64-apple-macos13.0 \
  -framework SwiftUI -framework AVFoundation -framework AppKit -o .build/shot \
  Sources/MeetingScribe/AppState.swift Sources/MeetingScribe/Notifications.swift \
  Sources/MeetingScribe/Services/*.swift Sources/MeetingScribe/Views/*.swift Tools/shot.swift 2>&1 | grep error | head -5

echo "########## 5. 重写演示数据"
.build/seed 2>&1 | tail -4

echo "########## 6. 离屏渲染（两个场景）"
rm -rf /tmp/ms_v6 && mkdir -p /tmp/ms_v6
.build/shot /tmp/ms_v6 --real 2>&1 | tail -4
rm -rf /tmp/ms_v6_perf && mkdir -p /tmp/ms_v6_perf
.build/shot /tmp/ms_v6_perf --real --scene 绩效谈话 2>&1 | tail -4

echo "########## 7. 校验演示数据"
python3 - <<'PY'
import json
p='/Users/Apple_501/Library/Application Support/MeetingScribe/meetings.json'
d=json.load(open(p))
for label, scene in (('裁员', '裁员沟通'), ('绩效', '绩效谈话')):
    rows=[x for x in d if x.get('scene')==scene]
    if not rows:
        print('  %s场景：没有数据' % label); continue
    m=rows[0]
    r=m.get('review') or {}
    bad=[]
    for f in r.get('findings',[]):
        for k in ('companyView','employeeView'):
            v=f.get(k) or ''
            for m2 in ['可以据此','必须要求','应要求','你应该','教你','话术','务必']:
                if m2 in v: bad.append((f.get('ruleId'),k,m2))
    print('  %s场景：facts=%d findings=%d evidence=%d 越界残留=%s' % (
        label, len(m.get('facts',[])), len(r.get('findings',[])), len(r.get('evidence',[])),
        bad if bad else '无'))
    for e in r.get('evidence',[]):
        print('    -', e['kind'], '|', e['text'][:36])
m=[x for x in d if x.get('scene')=='裁员沟通'][0]
r=m.get('review') or {}
print('facts=%d findings=%d evidence=%d' % (len(m.get('facts',[])), len(r.get('findings',[])), len(r.get('evidence',[]))))
bad=[]
for f in r.get('findings',[]):
    for k in ('companyView','employeeView'):
        v=f.get(k) or ''
        for m2 in ['可以据此','必须要求','应要求','你应该','教你','话术','务必']:
            if m2 in v: bad.append((f.get('ruleId'),k,m2,v[:60]))
print('越界残留：', bad if bad else '无')
for e in r.get('evidence',[]):
    print('  -', e['kind'], '|', e['text'][:40])
PY
echo "########## 完成"
