#!/usr/bin/env python3
"""[Julia patch] 缓存书籍 / 漫画直接进后台任务，不弹前台进度窗。
用法：python3 patch_background.py <book.koplugin 目录>   （就地改 3 个文件；已改过的跳过）"""
import sys, os

root = sys.argv[1]

def patch(rel, steps):
    p = os.path.join(root, rel)
    s = open(p, encoding="utf-8").read()
    if "[Julia patch] background" in s:
        print("已改过：", rel)
        return
    for old, new, what in steps:
        n = s.count(old)
        if n != 1:
            sys.exit(f"找不到修补位置（{rel}：{what}，匹配 {n} 处）：月读这版代码变了，找 Claude 按新版重做")
        s = s.replace(old, new)
    open(p, "w", encoding="utf-8").write(s)
    print("改好：", rel)

patch("workers/ui/task_dialog.lua", [(
'''function TaskDialog.start(spec)
    local task, reason = Tasks.enqueue(spec)
    if not task then
        TaskDialog.rejected(reason, spec)
        return
    end
    TaskDialog.follow(task)
end''',
'''function TaskDialog.start(spec)
    local task, reason = Tasks.enqueue(spec)
    if not task then
        TaskDialog.rejected(reason, spec)
        return
    end
    -- [Julia patch] background：调用方标了 background 的任务不弹进度窗，直接在后台跑
    if spec.background then
        if not task.done then
            Toast:new{ text = T("「%1」已在后台缓存，可在顶栏查看进度", spec.title or TaskDialog.label(spec.kind)),
                timeout = 2 }:show()
        end
        return
    end
    TaskDialog.follow(task)
end''', "TaskDialog.start")])

patch("desktop/detail/cache.lua", [(
'''    require("workers.ui.task_dialog").start{
        key = Cache.key(book),
        kind = "cache",
        title = book.title or book.stable_id,
        restartable = true,''',
'''    require("workers.ui.task_dialog").start{
        key = Cache.key(book),
        kind = "cache",
        title = book.title or book.stable_id,
        background = true, -- [Julia patch] background：缓存章节（书 / 漫画）直接后台跑
        restartable = true,''', "Cache.cacheAll")])

patch("desktop/detail/actions.lua", [(
'''    require("workers.ui.task_dialog").start{
        key = cacheKey(book),
        kind = "cache",
        title = book.title or book.stable_id,
        on_done = function(result)
            Toast:new{ text = result.ok and _("下载完成") or (result.err or _("下载失败")), timeout = 3 }:show()''',
'''    require("workers.ui.task_dialog").start{
        key = cacheKey(book),
        kind = "cache",
        title = book.title or book.stable_id,
        background = true, -- [Julia patch] background：整本下载（WebDAV 等）直接后台跑
        on_done = function(result)
            Toast:new{ text = result.ok and _("下载完成") or (result.err or _("下载失败")), timeout = 3 }:show()''', "Detail:downloadBook")])
