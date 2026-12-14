--[[--
[Julia patch] WebDAV 书库新书自动归类：

1. 文件夹：只按一眼能判断的属性分（漫画 / 日语 / 英语 / 中文），书第一次上传前就放好，
   相对路径从此不变，进度、划线不会断。判断不出来的留在根目录。
2. 分类：题材交给 AI，从固定清单里挑一个写进月读的「分类」（books.sync 的 favorite），
   只是元数据、不动文件；挑不出来就留空，用户在月读里随时改。

开关与清单在 koreader/.moon/autosort.json，文件不存在 = 整个功能关闭（原版行为）。

@module koplugin.book.source.local.autosort
--]]

local lfs = require("libs/libkoreader-lfs")
local Common = require("source.local.common")

local SOURCE_ID = Common.SOURCE_ID

local AutoSort = {}

local DEFAULTS = {
    folders = { comic = "漫画", ja = "日语", en = "英语", zh = "中文" },
    -- 文件名开头 [站点] 标签里含这些字样（不分大小写）的算漫画，下一个 [作品名] 作系列子文件夹
    comic_sites = { "kox", "mox", "kmoe", "vol.moe" },
    comic_exts = { "cbz", "cbt" },
    ai_category = true,
    categories = {
        "国内小说", "外国文学", "推理悬疑", "科幻奇幻", "网络小说", "言情耽美",
        "个人成长", "社科", "历史", "哲学", "经济商业", "女性主义", "散文随笔", "育儿", "语言学习",
    },
}
AutoSort.DEFAULTS = DEFAULTS

--- 配置文件路径。
---@return string
function AutoSort.configPath()
    return require("utils.paths").root() .. "/autosort.json"
end

--- 读配置：文件不存在返回 nil（功能关闭）；字段缺省用 DEFAULTS。
---@return table|nil
function AutoSort.config()
    local raw = Common.readFile(AutoSort.configPath())
    if not raw then return nil end
    local ok, user = pcall(require("json").decode, raw)
    if not ok or type(user) ~= "table" then
        require("utils.log").warn("book autosort config unreadable", AutoSort.configPath())
        return nil
    end
    if user.enabled == false then return nil end
    local cfg = {}
    for k, v in pairs(DEFAULTS) do cfg[k] = user[k] == nil and v or user[k] end
    local folders = {}
    for k, v in pairs(DEFAULTS.folders) do folders[k] = v end
    if type(user.folders) == "table" then
        for k, v in pairs(user.folders) do folders[k] = v end
    end
    cfg.folders = folders
    return cfg
end

-- ── 文件夹判断 ──

local LANG_ALIAS = { ja = "ja", jp = "ja", jpn = "ja", en = "en", eng = "en", zh = "zh", chi = "zh", zho = "zh" }

--- 元数据语言码 → zh / en / ja。
---@param code string|nil
---@return string|nil
local function normLang(code)
    if type(code) ~= "string" then return nil end
    return LANG_ALIAS[code:lower():match("^%a+") or ""]
end

--- 看文字本身：有假名 = ja；有汉字 = cjk；只有拉丁字母 = en。
---@param text string|nil
---@return string|nil
local function scriptOf(text)
    if type(text) ~= "string" or text == "" then return nil end
    -- U+3041–U+30FF（平假名、片假名）：E3 81 81 – E3 83 BF
    if text:find("\227\129[\129-\191]") or text:find("\227\130[\128-\191]") or text:find("\227\131[\128-\191]") then
        return "ja"
    end
    -- U+4E00–U+9FFF 常用汉字：首字节 E4–E9
    if text:find("[\228-\233][\128-\191][\128-\191]") then return "cjk" end
    if text:find("%a") then return "en" end
    return nil
end

--- 判断语言。书名优先：不少中文 epub 的元数据语言是错的（calibre 默认 en）。
--- 汉字书名只在元数据明说是日语时算日语；拉丁字母书名听元数据的（日文书也可能是罗马字名）。
---@param name string 文件名
---@param props table|nil { title, language }
---@return string|nil zh / en / ja
function AutoSort.language(name, props)
    props = props or {}
    local meta = normLang(props.language)
    local script = scriptOf(props.title)
    local by_name = scriptOf(Common.stem(name))
    if script == "en" and (by_name == "ja" or by_name == "cjk") then script = by_name end
    script = script or by_name
    if script == "ja" then return "ja" end
    if script == "cjk" then return meta == "ja" and "ja" or "zh" end
    if script == "en" then return (meta == "ja" or meta == "zh") and meta or "en" end
    return meta
end

--- 文件夹名不能带斜杠、不能是 . / ..，也别以 . 开头（扫盘会当隐藏目录跳过）。
---@param s string|nil
---@return string|nil
local function dirName(s)
    if type(s) ~= "string" then return nil end
    s = require("utils.text").trim((s:gsub("[/\\%c]", "_")))
    if s == "" or s:sub(1, 1) == "." then return nil end
    return s
end

--- 是不是漫画；是的话顺带给出作品名（文件名形如「[Kox][作品名]卷01.epub」）。
---@param name string
---@param cfg table
---@return boolean, string|nil
local function comic(name, cfg)
    local ext = (name:match("%.([^.]+)$") or ""):lower()
    local is_comic = false
    for _idx, e in ipairs(cfg.comic_exts or {}) do
        if ext == tostring(e):lower() then is_comic = true end
    end
    local site, work = name:match("^%[([^%]]*)%]%s*%[([^%]]+)%]")
    if not site then site = name:match("^%[([^%]]*)%]") end
    if site then
        local low = site:lower()
        for _idx, key in ipairs(cfg.comic_sites or {}) do
            if low:find(tostring(key):lower(), 1, true) then is_comic = true end
        end
    end
    return is_comic, is_comic and dirName(work) or nil
end

--- 新书该放哪个子目录（相对书库根，最多两级）；判断不出来返回 nil（留在根目录）。
---@param name string 文件名
---@param props table|nil { title, language }
---@param cfg table AutoSort.config()
---@return string|nil
function AutoSort.folder(name, props, cfg)
    local is_comic, work = comic(name, cfg)
    if is_comic then
        local top = dirName(cfg.folders.comic)
        if not top then return nil end
        return work and (top .. "/" .. work) or top
    end
    local lang = AutoSort.language(name, props)
    return lang and dirName(cfg.folders[lang]) or nil
end

--- 要不要先开文档读元数据（漫画看文件名就够了）。
---@param name string
---@param cfg table
---@return boolean
function AutoSort.needsProps(name, cfg)
    return not comic(name, cfg)
end

--- 子进程里读元数据（不留封面缓存）。
---@param path string
---@return table
function AutoSort.readProps(path)
    local props = Common.parseBookProps(path, path) or {}
    os.remove(Common.coverPath(path))
    return props
end

--- 异步决定一个待导入文件的子目录：cb(dir|nil, props|nil)。功能关闭时 cb(nil)。
---@param path string 文件实际路径
---@param name string 文件名
---@param cb fun(dir: string|nil, props: table|nil)
---@return { cancel: fun() }|nil
function AutoSort.decideAsync(path, name, cb)
    local cfg = AutoSort.config()
    if not cfg then
        cb(nil)
        return nil
    end
    if not AutoSort.needsProps(name, cfg) then
        cb(AutoSort.folder(name, nil, cfg))
        return nil
    end
    return require("workers.job").run(function()
        return AutoSort.readProps(path)
    end, {
        name = "local.autosort.props",
        kind = "light",
        on_done = function(props)
            props = type(props) == "table" and props or {}
            cb(AutoSort.folder(name, props, cfg), props)
        end,
        on_failed = function(err)
            require("utils.log").warn("book autosort props failed; by filename", name, err)
            cb(AutoSort.folder(name, nil, cfg))
        end,
    })
end

-- ── 本地书库：根目录新书挪进子目录 ──

--- 正在阅读器里开着的书不挪（同 webdav.lua 的 isOpenInReader）。
---@param path string
---@return boolean
local function isOpenInReader(path)
    local ReaderUI = package.loaded["apps/reader/readerui"]
    local ui = ReaderUI and ReaderUI.instance
    return ui and ui.document and ui.document.file == path or false
end

--- 同目录下不冲突的文件名（加 " (n)"）。
---@param dir string
---@param name string
---@return string
local function freeName(dir, name)
    local stem_name, ext = name:match("^(.*)(%.[^.]*)$")
    stem_name, ext = stem_name or name, ext or ""
    local out, n = name, 2
    while lfs.attributes(dir .. "/" .. out) do
        out = string.format("%s (%d)%s", stem_name, n, ext)
        n = n + 1
    end
    return out
end

--- KOReader 的 .sdr 跟书走（按 KOReader 的边车位置设置）；拿不到设置时按「书旁边」挪。
---@param old_path string
---@param new_path string
function AutoSort.moveSidecar(old_path, new_path)
    local ok, moved = pcall(function() return require("book.sidecar").move(old_path, new_path) end)
    if ok and moved then return end
    local sdr_old = old_path:gsub("%.[^./]*$", "") .. ".sdr"
    if lfs.attributes(sdr_old, "mode") == "directory" then
        os.rename(sdr_old, (new_path:gsub("%.[^./]*$", "")) .. ".sdr")
    end
end

--- 把本地书库根目录里的新书挪进子目录（第一次上传前做，NAS 上就直接是新路径）。
--- 只动「库里完全没登记过」的根目录文件：已入库 / 已同步 / 正在读的书一律不动。
--- KOReader 的 .sdr 边车跟着挪。改的是 files 里的条目（path / name）。
---@param root string 本地书库根目录
---@param files table<string, table> 相对路径 → scanFiles 条目（就地改写，键也会换）
---@param cb fun()
function AutoSort.relocateAsync(root, files, cb)
    local cfg = AutoSort.config()
    if not cfg then return cb() end
    local BookDB = require("book.books_db")
    local todo = {}
    for rel, item in pairs(files) do
        if not rel:find("/", 1, true) and not BookDB.get(SOURCE_ID, Common.remoteStableId(rel))
            and not BookDB.get(SOURCE_ID, item.path) and not isOpenInReader(item.path) then
            todo[#todo + 1] = { rel = rel, item = item }
        end
    end
    if #todo == 0 then return cb() end
    table.sort(todo, function(a, b) return a.rel < b.rel end)
    local function apply(props_list)
        for i, t in ipairs(todo) do
            local dir = AutoSort.folder(t.rel, props_list and props_list[i], cfg)
            if dir then
                local target_dir = root .. "/" .. dir
                require("utils.paths").ensureDir(target_dir)
                local name = freeName(target_dir, t.rel)
                local new_path = target_dir .. "/" .. name
                local ok, err = os.rename(t.item.path, new_path)
                if ok then
                    AutoSort.moveSidecar(t.item.path, new_path)
                    require("utils.log").info("book autosort moved", t.rel, dir .. "/" .. name)
                    files[t.rel] = nil
                    t.item.path, t.item.name = new_path, name
                    files[dir .. "/" .. name] = t.item
                else
                    require("utils.log").warn("book autosort move failed", t.item.path, err)
                end
            end
        end
        cb()
    end
    local need = false
    for _idx, t in ipairs(todo) do
        if AutoSort.needsProps(t.rel, cfg) then need = true end
    end
    if not need then return apply(nil) end
    require("workers.job").run(function()
        local out = {}
        for i, t in ipairs(todo) do
            out[i] = AutoSort.needsProps(t.rel, cfg) and AutoSort.readProps(t.item.path) or {}
        end
        return out
    end, {
        name = "local.autosort.relocate",
        kind = "medium",
        on_done = apply,
        on_failed = function(err)
            require("utils.log").warn("book autosort props failed; by filename", err)
            apply(nil)
        end,
    })
end

-- ── AI 分类 ──

local queue, running, done_waiter = {}, false, nil

--- 网络在不在（不做 DNS）。
---@return boolean
local function connected()
    local ok, NetworkMgr = pcall(require, "ui/network/manager")
    if not ok or not NetworkMgr then return false end
    local ok2, on = pcall(NetworkMgr.isConnected, NetworkMgr)
    return ok2 and on == true
end

--- 给 AI 的提示词。
---@param book table { title, authors, intro }
---@param categories string[]
---@return table[]
function AutoSort.messages(book, categories)
    local intro = book.intro or ""
    if #intro > 600 then intro = intro:sub(1, 600):gsub("[\128-\191]*$", ""):gsub("[\192-\255]$", "") end
    return {
        { role = "system", content = "你是图书分类助手。只能从给定的分类清单里选一个最合适的；"
            .. "拿不准就返回空字符串。只输出 JSON：{\"category\": \"...\"}" },
        { role = "user", content = "分类清单：" .. table.concat(categories, "、")
            .. "\n书名：" .. (book.title or "")
            .. "\n作者：" .. (book.authors or "")
            .. (intro ~= "" and ("\n简介：" .. intro) or "") },
    }
end

--- AI 回的分类必须在清单里，否则当没分。
---@param result any
---@param categories string[]
---@return string|nil
function AutoSort.pick(result, categories)
    local cat = type(result) == "table" and result.category
    if type(cat) ~= "string" then return nil end
    cat = require("utils.text").trim(cat)
    for _idx, c in ipairs(categories) do
        if c == cat then return c end
    end
    return nil
end

--- 分类在清单里才算分好；清单外的（比如以前按文件夹带来的「英语」）当作没分对。
---@param category string|nil
---@param categories string[]
---@return boolean
local function inList(category, categories)
    for _idx, c in ipairs(categories) do
        if c == category then return true end
    end
    return false
end
AutoSort.inList = inList

--- 写分类（nil = 清空），同详情页「编辑元信息」：先标脏，再写字段，再推书目条目。
local function writeCategory(job, cur, cat)
    local BookDB = require("book.books_db")
    BookDB.setLibraryMembership(SOURCE_ID, job.stable_id, true)
    BookDB.upsertLocal({
        source_id = SOURCE_ID, stable_id = job.stable_id,
        title = cur.title, authors = cur.authors, intro = cur.intro,
        category = cat, series = cur.series, md5 = cur.md5,
    })
    require("utils.log").info("book autosort category", job.stable_id, cat or "(cleared)")
    job.push(job.stable_id, function() end)
end

local function nextTag()
    local job = table.remove(queue, 1)
    if not job then
        running = false
        if done_waiter then
            local w = done_waiter
            done_waiter = nil
            w()
        end
        return
    end
    running = true
    local BookDB = require("book.books_db")
    local row = BookDB.get(SOURCE_ID, job.stable_id)
    if not row or row.deleted == 1 or inList(row.category, job.categories) then return nextTag() end
    local book = {
        title = (job.hint and job.hint.title) or row.title,
        authors = row.authors or (job.hint and job.hint.authors),
        intro = row.intro or (job.hint and job.hint.intro),
    }
    local ok = pcall(require("ai").jsonExtract, AutoSort.messages(book, job.categories), nil, function(result, err)
        local cat = AutoSort.pick(result, job.categories)
        local cur = BookDB.get(SOURCE_ID, job.stable_id)
        if cur and cur.deleted ~= 1 and not inList(cur.category, job.categories) then
            if cat then
                writeCategory(job, cur, cat)
            elseif cur.category and cur.category ~= "" then
                writeCategory(job, cur, nil) -- 清单外的旧分类 AI 也挑不出新的：清空
            else
                require("utils.log").info("book autosort no category", job.stable_id, err)
            end
        end
        if job.on_done then job.on_done(cat) end
        nextTag()
    end)
    if not ok then nextTag() end
end

--- AI 分类能不能用：功能开着、清单不空、AI 配好、联网。
---@return table|nil cfg
local function tagReady()
    local cfg = AutoSort.config()
    if not (cfg and cfg.ai_category and type(cfg.categories) == "table" and #cfg.categories > 0) then return nil end
    local ok, configured = pcall(function() return require("ai").isConfigured() end)
    if not (ok and configured) or not connected() then return nil end
    return cfg
end
AutoSort.tagReady = tagReady

--- 排队让 AI 挑分类：已在清单里的不动；清单外的旧分类重挑，挑不出就清空。
--- 功能关闭、AI 没配、没联网就什么都不做。
---@param stable_id string
---@param push fun(stable_id: string, cb: fun()) 推书目条目（Webdav.pushBookAsync）
---@param hint table|nil 已解析的 { title, authors, intro }
---@param on_done fun(category: string|nil)|nil
---@return boolean queued
function AutoSort.tagLater(stable_id, push, hint, on_done)
    local cfg = tagReady()
    if not cfg then return false end
    queue[#queue + 1] = { stable_id = stable_id, push = push, hint = hint, categories = cfg.categories, on_done = on_done }
    if not running then nextTag() end
    return true
end

--- 队列跑空时回调一次（存量整理写完日志用）。
---@param cb fun()
function AutoSort.whenTagsDone(cb)
    if not running and #queue == 0 then return cb() end
    done_waiter = cb
end

-- ── 存量整理 ──
-- Mac 上的脚本往 koreader/.moon/autosort-reorganize 写 plan / apply，用户在图书馆长按刷新，
-- 刷新跑完后执行一次：plan 只出清单；apply 挪文件 + AI 重分类。结果写 autosort-reorganize.log，标记文件删掉。

function AutoSort.markerPath() return require("utils.paths").root() .. "/autosort-reorganize" end
function AutoSort.logPath() return require("utils.paths").root() .. "/autosort-reorganize.log" end

--- 有没有待跑的存量整理。
---@return "plan"|"apply"|nil
function AutoSort.reorganizeMode()
    if not AutoSort.config() then return nil end
    local raw = Common.readFile(AutoSort.markerPath())
    local mode = raw and require("utils.text").trim(raw)
    if mode == "plan" or mode == "apply" then return mode end
    return nil
end

--- 写结果日志、删标记。
---@param lines string[]
function AutoSort.finishReorganize(lines)
    local f = io.open(AutoSort.logPath(), "wb")
    if f then
        f:write(table.concat(lines, "\n"), "\n")
        f:close()
    end
    os.remove(AutoSort.markerPath())
end

--- 算存量书该挪去哪。只挪「不在目标文件夹里」的书；文件名不变（NAS 上的进度、笔记、封面按文件名对应）。
---@param rows { stable_id: string, rel: string, title: string|nil, language: string|nil, open: boolean|nil }[]
---@param cfg table
---@param exists fun(new_rel: string): boolean 目标路径已被占用（书库里已有这个身份）
---@return { stable_id: string, rel: string, new_rel: string }[] moves
---@return { rel: string, why: string }[] skipped
function AutoSort.plan(rows, cfg, exists)
    local targets = {}
    for _key, name in pairs(cfg.folders) do
        local d = dirName(name)
        if d then targets[d] = true end
    end
    local moves, skipped, claimed = {}, {}, {}
    table.sort(rows, function(a, b) return a.rel < b.rel end)
    for _idx, r in ipairs(rows) do
        local top = r.rel:match("^([^/]+)/")
        local name = r.rel:match("([^/]+)$")
        if not (top and targets[top]) then
            local dir = AutoSort.folder(name, { title = r.title, language = r.language }, cfg)
            if not dir then
                skipped[#skipped + 1] = { rel = r.rel, why = "判断不出语言，留在原处" }
            else
                local new_rel = dir .. "/" .. name
                if r.open then
                    skipped[#skipped + 1] = { rel = r.rel, why = "正在阅读器里开着" }
                elseif claimed[new_rel] or exists(new_rel) then
                    skipped[#skipped + 1] = { rel = r.rel, why = "目标已有同名书：" .. new_rel }
                elseif new_rel ~= r.rel then
                    claimed[new_rel] = true
                    moves[#moves + 1] = { stable_id = r.stable_id, rel = r.rel, new_rel = new_rel }
                end
            end
        end
    end
    return moves, skipped
end

return AutoSort
