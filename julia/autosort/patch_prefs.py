#!/usr/bin/env python3
"""[Julia patch] custombg：custombg.koplugin 的阅读背景 / 线条设置跟着全书排版带到下一章。
用法：python3 patch_prefs.py <reader/prefs.lua 原版> <输出>"""
import sys
src, dst = sys.argv[1], sys.argv[2]
s = open(src, encoding="utf-8").read()
if "[Julia patch] custombg" not in s:
    old = '''    "preferred_dictionaries", "disabled_dicts", "wikipedia_language", "toc_ticks_ignored_levels",
}'''
    if s.count(old) != 1:
        sys.exit("找不到修补位置（reader/prefs.lua DOC_KEYS）：月读这版代码变了，找 Claude 按新版重做")
    s = s.replace(old, '''    "preferred_dictionaries", "disabled_dicts", "wikipedia_language", "toc_ticks_ignored_levels",
    -- [Julia patch] custombg：custombg.koplugin 存在每本书 sidecar 里的阅读背景（白天 / 黑夜）和线条设置
    "custombg_day", "custombg_night",
    "fs_lines_enabled", "fs_lines_direction", "fs_lines_v_font_enable", "fs_lines_v_font_family",
    "fs_lines_offset_y", "fs_lines_show_top", "fs_lines_dashed", "fs_lines_color_depth", "fs_lines_dash_len",
    "fs_lines_mode", "fs_lines_width_ratio", "fs_lines_extend", "fs_lines_gap_threshold", "fs_lines_skip_titles",
    "fs_lines_title_threshold", "fs_lines_wave_mode", "fs_style_dash_dot", "fs_style_heart_dash",
    "fs_style_double_solid", "fs_style_double_dash", "fs_double_gap",
}''')
    print("prefs 修补好了")
else:
    print("prefs 已经打过修补")
open(dst, "w", encoding="utf-8").write(s)
