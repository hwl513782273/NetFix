#!/usr/bin/env python3
"""dmgbuild 配置文件：生成带自定义背景与拖拽布局的 NetFix DMG。"""
import os

basedir = os.getcwd()

# 要放进 DMG 的文件/文件夹列表（DMG 内名称用源路径 basename）
files = [os.path.join(basedir, "NetFix.app"), os.path.join(basedir, "LICENSE")]

# 符号链接
symlinks = {"Applications": "/Applications"}

# 窗口与视图
window_rect = ((100, 100), (820, 480))
icon_size = 96
text_size = 12
icon_locations = {
    "NetFix.app": (170, 230),
    "Applications": (610, 230),
}

# 背景图
background = os.path.join(basedir, "dmg_background.png")

# 卷名与最终文件名在命令行指定；这里保留注释供参考
# volume_name = "NetFix"
# output_name = os.path.join(basedir, "NetFix_v1.0.dmg")

# 关闭默认的阴影/边栏等
show_status_bar = False
show_tab_view = False
show_toolbar = False
show_pathbar = False
show_sidebar = False
sidebar_width = 0

# 拖放时启用默认视图
default_view = "icon-view"
arrange_by = None
