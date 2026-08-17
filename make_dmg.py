#!/usr/bin/env python3
"""打包 NetFix.app 为 DMG（精美窗口、背景图、拖拽安装）。"""
import os, sys, shutil, subprocess, time

APP = os.path.join(os.path.dirname(os.path.abspath(__file__)), "NetFix.app")
BG  = os.path.join(os.path.dirname(os.path.abspath(__file__)), "dmg_background.png")
OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "NetFix_v1.0.dmg")
VOLNAME = "NetFix"

BUILD = "/tmp/netfix_dmg_build"
RW = "/tmp/netfix_rw.dmg"

def run(cmd, **kw):
    print("$", " ".join(cmd) if isinstance(cmd, list) else cmd)
    return subprocess.run(cmd, shell=isinstance(cmd, str), text=True, **kw)

def clean():
    for p in [BUILD, RW, OUT, "/tmp/netfix_dmg_build.dmg"]:
        if os.path.exists(p):
            if os.path.isdir(p):
                shutil.rmtree(p)
            else:
                os.remove(p)
    run(["rm", "-rf", BUILD, RW])

def setup():
    os.makedirs(BUILD, exist_ok=True)
    shutil.copytree(APP, os.path.join(BUILD, "NetFix.app"), symlinks=True)
    # Applications 快捷方式（供用户拖拽安装）
    os.symlink("/Applications", os.path.join(BUILD, "Applications"))
    # 背景图（Finder 窗口背景）
    os.makedirs(os.path.join(BUILD, ".background"), exist_ok=True)
    shutil.copy(BG, os.path.join(BUILD, ".background", "background.png"))

def create_rw():
    r = run([
        "hdiutil", "create",
        "-volname", VOLNAME,
        "-srcfolder", BUILD,
        "-ov", "-format", "UDRW",
        RW
    ], capture_output=True)
    if r.returncode != 0:
        print(r.stderr)
        sys.exit(1)

mount_point = None

def mount():
    global mount_point
    r = run(["hdiutil", "attach", "-nobrowse", "-noverify", "-noautoopen", RW], capture_output=True)
    # 输出中最后一行类似 /dev/diskX /Volumes/NetFix
    for line in r.stdout.splitlines():
        parts = line.split()
        if len(parts) >= 3 and parts[0].startswith("/dev/disk"):
            mount_point = " ".join(parts[2:]) if len(parts) > 3 else parts[2]
            break
    if not mount_point:
        print("挂载失败:", r.stdout, r.stderr)
        sys.exit(1)
    print("挂载到:", mount_point)

style_script = '''
tell application "Finder"
    tell disk "{vol}"
        open
        set current view of container window to icon view
        set toolbar visible of container window to false
        set statusbar visible of container window to false
        set bounds of container window to {{100, 100, {win_w}, {win_h}}}
        set theViewOptions to the icon view options of container window
        set arrangement of theViewOptions to not arranged
        set icon size of theViewOptions to 96
        set text size of theViewOptions to 12
        set background picture of theViewOptions to POSIX file "{bg}"
        -- 摆放位置（图标大小 96）
        set position of item "NetFix.app" of container window to {{170, 230}}
        set position of item "Applications" of container window to {{610, 230}}
        update container window
    end tell
end tell
'''

def layout():
    try:
        bg_in_dmg = os.path.join(mount_point, ".background", "background.png")
        script = style_script.format(
            vol=os.path.basename(mount_point),
            win_w=820+100,
            win_h=480+100,
            bg=bg_in_dmg
        )
        r = run(["osascript", "-e", script], capture_output=True)
        print(r.stdout)
        if r.returncode != 0:
            print("osascript 警告（窗口布局可能未生效）:", r.stderr)
        else:
            print("窗口布局已设置")
        time.sleep(1)
    except Exception as e:
        print("窗口布局失败（非致命）:", e)

def hide():
    try:
        # 隐藏 .background 等系统文件
        run(["SetFile", "-a", "V", os.path.join(mount_point, ".background")])
        run(["SetFile", "-a", "V", os.path.join(mount_point, ".DS_Store")])
    except Exception as e:
        print("SetFile 隐藏失败（非致命）:", e)

def finalize():
    # 卸载
    try:
        r = run(["hdiutil", "detach", mount_point], capture_output=True)
        print(r.stdout)
    except Exception as e:
        print("卸载失败:", e)
        sys.exit(1)
    # 压缩
    run(["rm", "-f", OUT])
    r = run(["hdiutil", "convert", RW, "-format", "UDZO", "-o", OUT, "-imagekey", "zlib-level=9"], capture_output=True)
    print(r.stdout)
    if r.returncode != 0:
        print(r.stderr)
        sys.exit(1)
    try:
        run(["hdiutil", "internet-enable", "-no", OUT], capture_output=True)
    except Exception:
        pass
    print("输出:", OUT, os.path.getsize(OUT), "bytes")

if __name__ == "__main__":
    clean()
    setup()
    create_rw()
    mount()
    layout()
    hide()   # 尽力隐藏背景图系统文件
    finalize()
    # 清理临时文件
    run(["rm", "-rf", BUILD, RW])
