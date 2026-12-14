#!/usr/bin/env python3
"""[Julia patch] Kmoe 打开漫画：下载窗加「取消」「后台运行」，转后台后顶栏可看进度，下完提示「可以打开了」。
用法：python3 patch_kmoe.py <moonsource_kmoe/source.lua 原版> <输出>"""
import sys

src, dst = sys.argv[1], sys.argv[2]
s = open(src, encoding="utf-8").read()
if "[Julia patch] kmoe background" in s:
    open(dst, "w", encoding="utf-8").write(s)
    print("已经打过修补，原样输出")
    sys.exit(0)

def rep(old, new, what):
    global s
    n = s.count(old)
    if n != 1:
        sys.exit(f"找不到修补位置（Kmoe {what}，匹配 {n} 处）：Kmoe 插件这版代码变了，找 Claude 按新版重做")
    s = s.replace(old, new)

rep('''    local cancelled, active, dialog = false, nil, nil
    local function closeDialog()
        if dialog then dialog:close(); dialog = nil end
    end''', '''    local cancelled, active, dialog = false, nil, nil
    -- [Julia patch] kmoe background：转后台后不再交书给阅读器，进度报给顶栏任务，下完提示
    local backgrounded, task_report, task_finish, last_text = false, nil, nil, nil
    local title = identity.book and identity.book.title or identity.stable_id
    local function closeDialog()
        if dialog then dialog:close(); dialog = nil end
    end
    local function report(text, done_n, total_n)
        last_text = { text, done_n, total_n }
        if dialog then
            if done_n and total_n then dialog:update(text, done_n, total_n) else dialog:set(text) end
        end
        if task_report then task_report(text, done_n, total_n) end
    end
    --- 转后台：关窗，告诉桌面「已处理」，再挂一条顶栏任务（执行者仍是这里的下载）。
    local function toBackground()
        dialog = nil
        backgrounded = true
        cb(nil, nil, { handled = true })
        require("workers.tasks").enqueue{
            key = "kmoe-open\\0" .. identity.source_id .. "\\0" .. identity.stable_id,
            kind = "cache",
            passive = true,
            title = title,
            run = function(rep_fn, done)
                task_report, task_finish = rep_fn, done
                if last_text then rep_fn(last_text[1], last_text[2], last_text[3]) end
                return { cancel = function()
                    cancelled = true
                    if active then active.cancel() end
                end }
            end,
            on_done = function(result)
                local Tpl = require("ffi/util").template
                require("ui.themes.widgets.toast"):new{
                    text = result.ok and Tpl("「%1」已下载好，可以打开了", title)
                        or (result.err or Tpl("「%1」下载失败", title)),
                    timeout = 3,
                }:show()
            end,
        }
        require("ui.themes.widgets.toast"):new{ text = "已转到后台，可在顶栏查看进度", timeout = 2 }:show()
    end
    --- 后台下完：登记路径（下次点开直接读），结束顶栏任务。
    local function settleBackground(path, idx, err)
        if path then
            local ok, touch_err = require("book.store").touch(path, identity, { chapter_idx = idx, book = identity.book })
            if not ok then path, err = nil, touch_err end
        end
        if task_finish then task_finish({ ok = path ~= nil, err = err }) end
    end''', "对话框状态")

rep('''            function(bytes, total)
                if not dialog then return end
                if not bytes then dialog:set(_("正在整理这一卷…")); return end
                if total and total > 0 then
                    dialog:update(_("正在下载这一卷…"), math.floor(bytes / mb), math.ceil(total / mb))
                end
            end,
            function(path, materialize_err)
                active = nil
                closeDialog()
                if cancelled then return end
                if not path then cb(nil, materialize_err); return end
                finish(path, idx)
            end''', '''            function(bytes, total)
                if not bytes then report(_("正在整理这一卷…")); return end
                if total and total > 0 then
                    report(_("正在下载这一卷…"), math.floor(bytes / mb), math.ceil(total / mb))
                end
            end,
            function(path, materialize_err)
                active = nil
                closeDialog()
                if cancelled then return end
                if backgrounded then return settleBackground(path, idx, materialize_err) end
                if not path then cb(nil, materialize_err); return end
                finish(path, idx)
            end''', "下载进度")

rep('''        dialog = require("ui.themes.widgets.progress_dialog"):new{
            title = identity.book and identity.book.title or identity.stable_id,
            dismissable = false,
        }''', '''        dialog = require("ui.themes.widgets.progress_dialog"):new{
            title = title,
            on_cancel = function()
                dialog = nil
                cancelled = true
                if active then active.cancel() end
                cb(nil, nil, { cancelled = true })
            end,
            on_background = toBackground,
        }''', "进度窗按钮")

rep('''            if not fresh then closeDialog(); cb(nil, err); return end''', '''            if not fresh then
                closeDialog()
                if backgrounded then return settleBackground(nil, nil, err) end
                cb(nil, err)
                return
            end''', "卷列表失败")

open(dst, "w", encoding="utf-8").write(s)
print("Kmoe 修补好了")
