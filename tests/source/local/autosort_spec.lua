--[[-- [Julia patch] source.local.autosort：语言 / 漫画判断与 AI 结果校验 --]]
local Assert = require("support.assert")
local AutoSort = require("source.local.autosort")

local cfg = {}
for k, v in pairs(AutoSort.DEFAULTS) do cfg[k] = v end

local cases = {
    { "三体.epub", { title = "三体", language = "en" }, "中文", "中文书元数据写成 en（calibre 默认）仍按书名算中文" },
    { "x.epub", { title = "ノルウェイの森", language = "zh" }, "日语", "有假名就是日语" },
    { "x.epub", { title = "人間失格", language = "ja" }, "日语", "纯汉字书名看元数据" },
    { "人間失格.epub", nil, "中文", "纯汉字、没有元数据：算中文" },
    { "Norwegian Wood.epub", { title = "Norwegian Wood", language = "en-US" }, "英语", "英语" },
    { "kitchen.epub", { title = "Kitchen", language = "jpn" }, "日语", "罗马字书名听元数据" },
    { "abc.epub", { title = "abc", language = "zh-CN" }, "中文", "拉丁书名 + 元数据 zh" },
    { "Unknown Title.epub", { title = "", language = "" }, "英语", "没元数据按文件名" },
    { "12345.epub", {}, nil, "判断不出来留根目录" },
    { "[Kox][進撃の巨人]卷01.epub", nil, "漫画/進撃の巨人", "kmoe 文件名：漫画/作品名" },
    { "[Mox.moe] 海贼王 卷01.epub", nil, "漫画", "认得站点但拿不到作品名：只进漫画" },
    { "随便.cbz", nil, "漫画", "cbz 是漫画" },
    { "【精排】活着.epub", { title = "【精排】活着" }, "中文", "精排书照样按语言" },
}
for _, c in ipairs(cases) do
    Assert.eq(AutoSort.folder(c[1], c[2], cfg), c[3], c[4])
end
Assert.is_false(AutoSort.needsProps("[Kox][x]1.epub", cfg), "漫画不用开文档")
Assert.is_true(AutoSort.needsProps("三体.epub", cfg))

local cats = { "科幻奇幻", "历史" }
Assert.eq(AutoSort.pick({ category = " 历史 " }, cats), "历史")
Assert.is_nil(AutoSort.pick({ category = "小说" }, cats), "清单外不收")
Assert.is_nil(AutoSort.pick({ category = "" }, cats))
Assert.is_nil(AutoSort.pick(nil, cats))
local m = AutoSort.messages({ title = "三体", authors = "刘慈欣", intro = string.rep("长", 400) }, cats)
Assert.is_true(m[2].content:find("科幻奇幻、历史", 1, true) ~= nil)
Assert.is_true(#m[2].content < 700, "简介截断")
