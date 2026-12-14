#!/usr/bin/env python3
"""[Julia patch] 给月读 source/local/webdav.lua 打「新书自动归类」修补。
用法：python3 patch_webdav.py 输入文件 输出文件
按文本锚点改 3 处；锚点找不到就报错退出，不写输出。已打过的文件原样输出。"""
import sys

src, dst = sys.argv[1], sys.argv[2]
s = open(src, encoding="utf-8").read()
if "Webdav.reorganizeAsync" in s:
    open(dst, "w", encoding="utf-8").write(s)
    print("已经打过修补，原样输出")
    sys.exit(0)

def rep(old, new, what):
    global s
    n = s.count(old)
    if n != 1:
        sys.exit(f"找不到修补位置（{what}，匹配 {n} 处）：月读这版代码变了，找 Claude 按新版重做")
    s = s.replace(old, new)

rep('''        on_done = function(files)
            if run.cancelled then return end
            for _idx, item in ipairs(files) do run.local_files[item.path:sub(#root + 2)] = item end
            done()
        end,''', '''        on_done = function(files)
            if run.cancelled then return end
            for _idx, item in ipairs(files) do run.local_files[item.path:sub(#root + 2)] = item end
            -- [Julia patch] 根目录新书先挪进子目录，第一次上传就是新路径
            if require("utils.settings").getSource(SOURCE_ID).webdav_upload_local == false then return done() end
            require("source.local.autosort").relocateAsync(root, run.local_files, function()
                if not run.cancelled then done() end
            end)
        end,''', "scanLocal")

rep('''                    BookDB.setLibraryMembership(SOURCE_ID, stable_id, true)
                    if not member[rel] then''', '''                    BookDB.setLibraryMembership(SOURCE_ID, stable_id, true)
                    -- [Julia patch] 新书让 AI 挑分类（后台排队，不挡同步）
                    require("source.local.autosort").tagLater(stable_id, function(sid, cb)
                        return Webdav.pushBookAsync(self, sid, false, cb)
                    end)
                    if not member[rel] then''', "uploadLocal")

rep('''    local BookDB = require("book.books_db")
    local cancelled, active = false, nil
    local root = self:bookRemoteRoot()
    active = self.dav:listAsync(root, function(entries, list_err)''', '''    local BookDB = require("book.books_db")
    local cancelled, active = false, nil
    local AutoSort = require("source.local.autosort")
    -- [Julia patch] 先定子目录（漫画 / 日语 / 英语 / 中文），整个导入都在子目录里做
    -- 不用开文档时 decideAsync 同步回调、返回 nil：别把回调里已经起的请求句柄盖掉
    active = AutoSort.decideAsync(temp_path, filename, function(dir, props)
    if cancelled then return end
    local base = self:bookRemoteRoot()
    local root = dir and (base .. "/" .. dir) or base
    local prefix = dir and (dir .. "/") or ""
    active = self.dav:listAsync(root, function(entries, list_err)''', "importWebdavAsync 开头")

rep('''        while remote[name] or BookDB.get(SOURCE_ID, remoteStableId(name))
            or lfs.attributes(self:webdavBookRoot() .. "/" .. name) do''', '''        while remote[name] or BookDB.get(SOURCE_ID, remoteStableId(prefix .. name))
            or lfs.attributes(self:webdavBookRoot() .. "/" .. prefix .. name) do''', "importWebdavAsync 重名")

rep('''                local stable_id = remoteStableId(name)
                BookDB.upsertRemote({ source_id = SOURCE_ID, stable_id = stable_id, deleted = 0, title = stem(name) })
                active = Webdav.pushBookAsync(self, stable_id, false, function(listed, err)
                    if not listed then require("utils.log").warn("book webdav import entry failed", name, err) end
                    if not cancelled then cb(true, nil, stable_id) end
                end)
            end)
        end)
    end)
    return { cancel = function()''', '''                local stable_id = remoteStableId(prefix .. name)
                BookDB.upsertRemote({ source_id = SOURCE_ID, stable_id = stable_id, deleted = 0,
                    title = props and props.title or stem(name) })
                active = Webdav.pushBookAsync(self, stable_id, false, function(listed, err)
                    if not listed then require("utils.log").warn("book webdav import entry failed", name, err) end
                    if not cancelled then cb(true, nil, stable_id) end
                    AutoSort.tagLater(stable_id, function(sid, done)
                        return Webdav.pushBookAsync(self, sid, false, done)
                    end, props)
                end)
            end)
        end)
    end)
    end) or active
    return { cancel = function()''', "importWebdavAsync 结尾")

rep('''            if not step then
                release()
                cb(true, nil, run.push_error)''', '''            if not step then
                release()
                cb(true, nil, run.push_error)
                -- [Julia patch] 长按刷新跑完后，执行 Mac 脚本排好的存量整理
                local reorganize = opts.refresh and require("source.local.autosort").reorganizeMode()
                if reorganize and not run.cancelled then
                    Webdav.reorganizeAsync(self, reorganize, function() end)
                end''', "scanWebdavAsync 收尾")

REORG = r'''
-- [Julia patch] 存量整理：把书库里不在目标文件夹的书挪进 中文 / 英语 / 日语 / 漫画，并让 AI 重分类。
-- 每本：NAS 上 MOVE（文件名不变，NAS 的进度 / 笔记 / 封面按文件名对应，不用动）→ books.sync 条目改路径
-- → Kindle 本地副本、KOReader 的 .sdr、封面缓存、书库身份（进度 / 统计）一起改。
-- 由 AutoSort 的标记文件触发，在长按刷新跑完后执行；整个过程占着同步队列，不和同步交叉。

--- WebDAV MOVE（不覆盖已有文件）。
local function davMove(dav, from, to, cb)
    if dav.moveAsync then return dav:moveAsync(from, to, cb) end
    return dav:_request({
        url = dav:join(from, false), method = "MOVE",
        headers = { Destination = dav:join(to, false), Overwrite = "F" },
    }, function(res, err, code) cb(res and true, err, code) end)
end

---@param self LocalClient
---@param mode "plan"|"apply"
---@param done fun()
function Webdav.reorganizeAsync(self, mode, done)
    local AutoSort = require("source.local.autosort")
    local BookDB = require("book.books_db")
    local cfg = AutoSort.config()
    if not cfg then return done() end
    local reader = package.loaded["apps/reader/readerui"]
    local open_file = reader and reader.instance and reader.instance.document and reader.instance.document.file
    local mirror = self:webdavBookRoot()
    local rows, ids = {}, {}
    for _idx, stable_id in ipairs(BookDB.libraryStableIdsBySource(SOURCE_ID)) do
        local rel = remoteRelativePath(stable_id)
        local row = rel and BookDB.get(SOURCE_ID, stable_id)
        if row and row.deleted ~= 1 then
            ids[#ids + 1] = stable_id
            rows[#rows + 1] = { stable_id = stable_id, rel = rel, title = row.title, language = row.language,
                open = open_file ~= nil and (open_file == row.path or open_file == mirror .. "/" .. rel) }
        end
    end
    local moves, skipped = AutoSort.plan(rows, cfg, function(new_rel)
        return BookDB.get(SOURCE_ID, remoteStableId(new_rel)) ~= nil
            or lfs.attributes(mirror .. "/" .. new_rel) ~= nil
    end)
    local lines = { os.date("%Y-%m-%d %H:%M ") .. (mode == "plan" and "整理计划（还没动任何文件）" or "整理结果"),
        string.format("书库 %d 本，要挪 %d 本，跳过 %d 本", #rows, #moves, #skipped), "" }
    local function finish(moved, failed, tagged)
        lines[#lines + 1] = ""
        for _idx, sk in ipairs(skipped) do lines[#lines + 1] = "跳过  " .. sk.rel .. "  （" .. sk.why .. "）" end
        if mode == "apply" then
            lines[#lines + 1] = ""
            lines[#lines + 1] = string.format("挪好 %d 本，失败 %d 本", moved, failed)
            if tagged then lines[#lines + 1] = tagged end
        end
        AutoSort.finishReorganize(lines)
        if mode == "apply" then
            -- 刷新回调在整理之前就重建过图书馆页面，页面上还是旧路径：整理完让桌面重新加载
            pcall(function()
                local fm = require("apps/filemanager/filemanager").instance
                local desk = fm and fm.book and fm.book.desktop
                if desk then
                    desk:onEvent("shelf_changed")
                    if desk.tab == "library" then desk:updateView() end
                end
            end)
            pcall(function()
                require("ui.themes.widgets.toast"):new{
                    text = string.format("整理完成：挪了 %d 本", moved or 0) }:show()
            end)
        end
        done()
    end
    if mode == "plan" then
        for _idx, m in ipairs(moves) do lines[#lines + 1] = m.rel .. "  →  " .. m.new_rel end
        local wrong = 0
        for _idx, id in ipairs(ids) do
            local row = BookDB.get(SOURCE_ID, id)
            if row and not AutoSort.inList(row.category, cfg.categories) then wrong = wrong + 1 end
        end
        lines[#lines + 1] = ""
        lines[#lines + 1] = string.format("分类：%d 本没分类或分类不在清单里，正式整理时交给 AI 重分", wrong)
        return finish()
    end
    local moved, failed = 0, 0
    serial(self, function(release)
        local root = self:bookRemoteRoot()
        local cancelled, active = false, nil
        eachAsync(moves, function(m, next_item)
            local function fail(why)
                failed = failed + 1
                lines[#lines + 1] = "失败  " .. m.rel .. "  （" .. tostring(why) .. "）"
                require("utils.log").warn("book autosort reorganize failed", m.rel, why)
                next_item()
            end
            local dir = m.new_rel:match("^(.*)/[^/]+$")
            active = self.dav:ensurePathAsync(root .. "/" .. dir, function(ok_dir, dir_err)
                if cancelled then return end
                if not ok_dir then return fail(dir_err) end
                active = davMove(self.dav, root .. "/" .. m.rel, root .. "/" .. m.new_rel, function(ok, err, code)
                    if cancelled then return end
                    -- NAS 上原文件不在（404）：书目照样改，让书架跟上
                    if not ok and code ~= 404 then return fail(err or code) end
                    active = editBooksSync(self, m.rel, function(entry)
                        if not entry then return nil end
                        entry.filename = m.new_rel
                        if type(entry.downloadUrl) == "string" and entry.downloadUrl:sub(-#m.rel) == m.rel then
                            entry.downloadUrl = entry.downloadUrl:sub(1, -#m.rel - 1) .. m.new_rel
                        end
                        return entry
                    end, function(listed, edit_err)
                        if cancelled then return end
                        if not listed then
                            -- 书目没写成：把 NAS 上的文件挪回去，别留半截
                            davMove(self.dav, root .. "/" .. m.new_rel, root .. "/" .. m.rel, function() end)
                            return fail(edit_err)
                        end
                        local new_id = remoteStableId(m.new_rel)
                        local row = BookDB.get(SOURCE_ID, m.stable_id)
                        local old_local, new_local = mirror .. "/" .. m.rel, mirror .. "/" .. m.new_rel
                        local path = nil
                        if lfs.attributes(old_local, "mode") == "file" then
                            require("utils.paths").ensureDir(mirror .. "/" .. dir)
                            if os.rename(old_local, new_local) then
                                AutoSort.moveSidecar(old_local, new_local)
                                path = new_local
                            else
                                path = row and row.path
                            end
                        elseif row and row.path and row.path ~= old_local then
                            path = row.path
                        end
                        os.rename(coverPath(m.stable_id), coverPath(new_id))
                        BookDB.adoptStableId(SOURCE_ID, m.stable_id, new_id, path)
                        BookDB.markSynced(SOURCE_ID, new_id)
                        moved = moved + 1
                        lines[#lines + 1] = m.rel .. "  →  " .. m.new_rel
                        next_item()
                    end)
                end)
            end)
        end, function()
            release()
            -- 分类：清单外 / 没分类的全部交给 AI；跑完再写日志
            local queued = 0
            if AutoSort.tagReady() then
                for _idx, id0 in ipairs(BookDB.libraryStableIdsBySource(SOURCE_ID)) do
                    local row = remoteRelativePath(id0) and BookDB.get(SOURCE_ID, id0)
                    if row and row.deleted ~= 1 and not AutoSort.inList(row.category, cfg.categories) then
                        if AutoSort.tagLater(id0, function(sid, cb)
                            return Webdav.pushBookAsync(self, sid, false, cb)
                        end) then queued = queued + 1 end
                    end
                end
            end
            local note = queued > 0 and string.format("AI 重分类 %d 本（分不出的清空了旧分类）", queued)
                or "AI 分类没跑（AI 没配好或没联网）"
            AutoSort.whenTagsDone(function() finish(moved, failed, note) end)
        end)
        return { cancel = function()
            cancelled = true
            if active and active.cancel then active:cancel() end
        end }
    end)
end
'''
body = s.rstrip()
if not body.endswith("return Webdav"):
    sys.exit("找不到修补位置（文件结尾）：月读这版代码变了，找 Claude 按新版重做")
s = body[:-len("return Webdav")] + REORG.lstrip("\n") + "\nreturn Webdav\n"

open(dst, "w", encoding="utf-8").write(s)
print("修补好了")
