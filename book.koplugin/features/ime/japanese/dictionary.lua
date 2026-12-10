--[[--
[Julia patch] 日语词库（读音 → 词，Mozc 开源词典转换，见 Kindle 项目 tools/build_ja_dict.py）。

库文件 $DATA/.moon/dictionary-japanese.sqlite3，表结构同形码词库（schema 1：entries(code, text, weight, source_order)），
code 是平假名读音。打的是罗马字，查词前先转成假名。

候选顺序：读音完全对上的词前几个 → 平假名 → 片假名 → 其余完全对上的 → 以此读音开头的词（读音 ≥ 2 个假名才查，免得单个假名扫几万行）。

@module koplugin.book.features.ime.japanese.dictionary
--]]

local Romaji = require("features.ime.japanese.romaji")

local M = require("features.ime.table_dictionary"):new("japanese")
local MAX = M.MAX_CANDIDATES
local TOP_EXACT = 5

local SQL_EXACT = "SELECT text FROM entries WHERE code = ? ORDER BY weight DESC, source_order LIMIT " .. MAX
local SQL_PREFIX = "SELECT text FROM entries WHERE code GLOB ? AND code <> ? ORDER BY weight DESC, source_order LIMIT " .. MAX

local function charCount(s)
    local _, n = s:gsub("[^\128-\191]", "")
    return n
end

--- 罗马字输入码 → 候选。
---@param code string
---@return string[]
function M:lookup(code)
    local kana, tail = Romaji.toKana(code)
    local base, prefix, starts = kana, nil, nil
    if tail == "n" then
        base = kana .. "ん"
        prefix = kana -- 也可能正要打 na / nya
    elseif tail ~= "" then
        base = nil
        prefix = kana
        starts = Romaji.tailStarts(tail) -- kanj → かんじ*；k → かき く け こ 开头都查
    else
        prefix = kana
    end

    local words, seen = {}, {}
    local function add(w)
        if w and w ~= "" and not seen[w] and #words < MAX then
            seen[w] = true
            words[#words + 1] = w
        end
    end

    local exact, more = {}, {}
    if self:open() then
        local ok, err = pcall(function()
            if base and base ~= "" then exact = self:fetch("exact", SQL_EXACT, base) end
            if starts and #starts > 0 and charCount(prefix) >= 1 then
                local globs, args = {}, {}
                for i, first in ipairs(starts) do
                    globs[i] = "code GLOB ?"
                    args[i] = prefix .. first .. "*"
                end
                more = self:fetch("starts" .. #starts,
                    "SELECT text FROM entries WHERE " .. table.concat(globs, " OR ")
                        .. " ORDER BY weight DESC, source_order LIMIT " .. MAX, unpack(args))
            elseif not starts and prefix and charCount(prefix) >= 2 then
                more = self:fetch("prefix", SQL_PREFIX, prefix .. "*", base or prefix)
            end
        end)
        if not ok then self:failed("lookup", err) end
    end

    if base and base ~= "" then
        for i = 1, math.min(TOP_EXACT, #exact) do add(exact[i]) end
        add(base)
        add(Romaji.toKatakana(base))
        for i = TOP_EXACT + 1, #exact do add(exact[i]) end
    else
        add(kana .. tail) -- 还没打完的音节，先原样显示
    end
    for _idx, w in ipairs(more) do add(w) end
    if #words == 0 then add(code) end
    return words
end

return M
