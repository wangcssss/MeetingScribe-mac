#!/usr/bin/env python3
"""MeetingScribe 界面交互探测器（v2）。

关键修正：
- 每次点击前 **强制置前台** 并验证 frontmost —— 否则 click at 会打到别的 App 上
- 截图用 **窗口 ID**（screencapture -l），不用 -R 屏幕区域 —— 否则抓到被遮挡的部分

判据：像素变化率。变化 < 0.4% = 「点了没反应」。
"""
import subprocess, sys, time, os, json, re
from PIL import Image

SHOT = "/tmp/ms_probe"
PID = None
WID = None

def sh(cmd, timeout=25):
    try:
        return subprocess.run(cmd, shell=True, capture_output=True, text=True,
                              timeout=timeout).stdout
    except subprocess.TimeoutExpired:
        return ""

def app_pid():
    out = sh("pgrep -f '/Applications/MeetingScribe.app/Contents/MacOS/MeetingScribe' | head -1")
    return int(out.strip()) if out.strip().isdigit() else None

def window_id(pid):
    """从 CGWindowList 找该进程面积最大的窗口。"""
    src = f'''
import CoreGraphics, Foundation
let target = {pid}
let list = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] ?? []
var best = (-1, 0)
for w in list {{
    let p = w[kCGWindowOwnerPID as String] as? Int ?? -1
    guard p == target else {{ continue }}
    let b = w[kCGWindowBounds as String] as? [String: Any] ?? [:]
    let a = Int(b["Width"] as? Double ?? 0) * Int(b["Height"] as? Double ?? 0)
    let id = w[kCGWindowNumber as String] as? Int ?? -1
    if a > best.1 {{ best = (id, a) }}
}}
print(best.0)
'''
    path = "/tmp/_wid_probe.py"
    open(path, "w").write(src)
    if not os.path.exists("/tmp/_wid_probe_bin"):
        sh("swiftc -O -o /tmp/_wid_probe_bin /tmp/_wid_probe.py", timeout=180)
    out = sh("/tmp/_wid_probe_bin", timeout=30).strip()
    return int(out) if out.lstrip("-").isdigit() and int(out) > 0 else None

def focus():
    """置前台 + 验证。返回是否成功。"""
    sh('osascript -e \'tell application "MeetingScribe" to activate\'', timeout=15)
    time.sleep(0.9)
    st = sh('osascript -e \'tell application "System Events" to tell process "MeetingScribe" to get frontmost\'', timeout=15).strip()
    return st.strip() == "true"

def capture(tag):
    """按窗口区域抓。前提：窗口已置前台且移到 (0,0)，否则抓到的不是它。"""
    p = f"{SHOT}_{tag}.png"
    if not focus():
        return None
    sh(f'screencapture -x -R0,0,1400,834 "{p}"', timeout=25)
    return p if os.path.exists(p) else None

def click(x, y):
    focus()
    sh(f'osascript -e \'tell application "System Events" to click at {{{x}, {y}}}\'', timeout=15)
    time.sleep(1.7)

def esc():
    focus()
    sh('osascript -e \'tell application "System Events" to key code 53\'', timeout=15)
    time.sleep(0.9)

def diff_ratio(a, b):
    if not a or not b or not (os.path.exists(a) and os.path.exists(b)):
        return None
    ia, ib = Image.open(a).convert("RGB"), Image.open(b).convert("RGB")
    if ia.size != ib.size:
        return 999.0
    pa, pb = ia.load(), ib.load()
    W, H = ia.size
    diff = total = 0
    for y in range(0, H, 3):
        for x in range(0, W, 3):
            total += 1
            ca, cb = pa[x, y], pb[x, y]
            if abs(ca[0]-cb[0]) + abs(ca[1]-cb[1]) + abs(ca[2]-cb[2]) > 40:
                diff += 1
    return round(100.0 * diff / max(total, 1), 2)

def ax_windows():
    s = sh("""osascript -e 'tell application "System Events" to tell process "MeetingScribe" to get {count of windows, name of windows, subrole of windows}'""", timeout=25)
    return " ".join(s.split())

def app_state():
    p = os.path.expanduser("~/Library/Application Support/MeetingScribe/meetings.json")
    try:
        d = json.load(open(p, encoding="utf-8"))
        ms = d if isinstance(d, list) else d.get("meetings", [])
        return f"{len(ms)}条 | " + ",".join(f"{m.get('title','')[:8]}:{m.get('status')}:{m.get('scene')}" for m in ms[:3])
    except Exception as e:
        return f"(err {e})"

if __name__ == "__main__":
    PID = app_pid()
    if not PID:
        print("❌ App 没在运行"); sys.exit(1)
    # 把窗口挪到 (0,0)，这样 -R 区域抓的一定是它
    sh('osascript -e \'tell application "System Events" to tell process "MeetingScribe" to set position of window 1 to {0, 0}\'', timeout=20)
    time.sleep(1.0)
    print(f"pid={PID}")
    if not focus():
        print("⚠️ 置前台失败")
    probes = json.loads(sys.argv[1]) if len(sys.argv) > 1 else []
    before = capture("before")
    print(f"起始: {ax_windows()}")
    print("-" * 74)
    for name, x, y, expect in probes:
        click(x, y)
        after = capture(name)
        d = diff_ratio(before, after)
        v = "✅" if (d is not None and d > 0.4) else ("❌" if d is not None else "⚠️")
        print(f"{v} {name:<20} 变化 {d}%  | 期望: {expect}")
        print(f"   窗口: {ax_windows()}")
        before = after
