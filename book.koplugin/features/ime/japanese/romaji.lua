--[[--
[Julia patch] 罗马字 → 平假名（ワープロ式，和日文输入法的打法一致）。

- 双写辅音出促音：kitte → きって
- n 后面接辅音出ん；nn、n' 也是ん；末尾单个 n 先留着（可能还要打 na / nya）
- 小写假名：x 或 l 前缀（xa → ぁ，ltu / xtsu → っ）
- ー：日文键盘没有，也可用 - 键

@module koplugin.book.features.ime.japanese.romaji
--]]

local M = {}

local T = {
    a = "あ", i = "い", u = "う", e = "え", o = "お",
    ka = "か", ki = "き", ku = "く", ke = "け", ko = "こ",
    sa = "さ", si = "し", shi = "し", su = "す", se = "せ", so = "そ",
    ta = "た", ti = "ち", chi = "ち", tu = "つ", tsu = "つ", te = "て", to = "と",
    na = "な", ni = "に", nu = "ぬ", ne = "ね", no = "の",
    ha = "は", hi = "ひ", hu = "ふ", fu = "ふ", he = "へ", ho = "ほ",
    ma = "ま", mi = "み", mu = "む", me = "め", mo = "も",
    ya = "や", yu = "ゆ", yo = "よ", ye = "いぇ",
    ra = "ら", ri = "り", ru = "る", re = "れ", ro = "ろ",
    la = "ら", li = "り", lu = "る", le = "れ", lo = "ろ",
    wa = "わ", wi = "うぃ", we = "うぇ", wo = "を", wu = "う",
    ga = "が", gi = "ぎ", gu = "ぐ", ge = "げ", go = "ご",
    za = "ざ", zi = "じ", ji = "じ", zu = "ず", ze = "ぜ", zo = "ぞ",
    da = "だ", di = "ぢ", du = "づ", de = "で", ["do"] = "ど",
    ba = "ば", bi = "び", bu = "ぶ", be = "べ", bo = "ぼ",
    pa = "ぱ", pi = "ぴ", pu = "ぷ", pe = "ぺ", po = "ぽ",
    va = "ゔぁ", vi = "ゔぃ", vu = "ゔ", ve = "ゔぇ", vo = "ゔぉ",
    fa = "ふぁ", fi = "ふぃ", fe = "ふぇ", fo = "ふぉ", fyu = "ふゅ",
    kya = "きゃ", kyu = "きゅ", kyo = "きょ", kye = "きぇ",
    gya = "ぎゃ", gyu = "ぎゅ", gyo = "ぎょ",
    sya = "しゃ", syu = "しゅ", syo = "しょ", sye = "しぇ",
    sha = "しゃ", shu = "しゅ", sho = "しょ", she = "しぇ",
    ja = "じゃ", ju = "じゅ", jo = "じょ", je = "じぇ",
    jya = "じゃ", jyu = "じゅ", jyo = "じょ", zya = "じゃ", zyu = "じゅ", zyo = "じょ",
    tya = "ちゃ", tyu = "ちゅ", tyo = "ちょ", tye = "ちぇ",
    cha = "ちゃ", chu = "ちゅ", cho = "ちょ", che = "ちぇ",
    cya = "ちゃ", cyu = "ちゅ", cyo = "ちょ",
    dya = "ぢゃ", dyu = "ぢゅ", dyo = "ぢょ",
    nya = "にゃ", nyu = "にゅ", nyo = "にょ", nye = "にぇ",
    hya = "ひゃ", hyu = "ひゅ", hyo = "ひょ",
    bya = "びゃ", byu = "びゅ", byo = "びょ",
    pya = "ぴゃ", pyu = "ぴゅ", pyo = "ぴょ",
    mya = "みゃ", myu = "みゅ", myo = "みょ",
    rya = "りゃ", ryu = "りゅ", ryo = "りょ", lya = "りゃ", lyu = "りゅ", lyo = "りょ",
    thi = "てぃ", thu = "てゅ", dhi = "でぃ", dhu = "でゅ",
    twu = "とぅ", dwu = "どぅ", tsa = "つぁ", tsi = "つぃ", tse = "つぇ", tso = "つぉ",
    kwa = "くぁ", gwa = "ぐぁ", qa = "くぁ", qi = "くぃ", qu = "く", qe = "くぇ", qo = "くぉ",
    ca = "か", cu = "く", co = "こ", ci = "し", ce = "せ",
    xa = "ぁ", xi = "ぃ", xu = "ぅ", xe = "ぇ", xo = "ぉ",
    xya = "ゃ", xyu = "ゅ", xyo = "ょ", xtu = "っ", xtsu = "っ", xwa = "ゎ", xka = "ゕ", xke = "ゖ",
    ltu = "っ", ltsu = "っ",
    ["-"] = "ー",
}
-- l 前缀小写假名（la 等已被拉丁音占用，只给 lx 系不冲突的）
for k, v in pairs({ lxa = "ぁ", lxi = "ぃ", lxu = "ぅ", lxe = "ぇ", lxo = "ぉ" }) do T[k] = v end

local PREFIX = {}
for k in pairs(T) do
    for n = 1, #k do PREFIX[k:sub(1, n)] = true end
end

--- 还没打完的尾巴（如 "k"、"sh"、"j"）可能变成哪些假名的首字：j → { "じ" }，k → { "か", "き", … }。
---@param tail string
---@return string[]
function M.tailStarts(tail)
    local out, seen = {}, {}
    if tail == "" then return out end
    for k, v in pairs(T) do
        if #k > #tail and k:sub(1, #tail) == tail then
            local first = v:match("^[\192-\255][\128-\191]*")
            if first and not seen[first] then
                seen[first] = true
                out[#out + 1] = first
            end
        end
    end
    table.sort(out)
    return out
end

local VOWEL = { a = true, i = true, u = true, e = true, o = true }

--- 转换。返回已能确定的假名，和还没打完的尾巴（如 "k"、"sh"、"n"）。
---@param code string 小写罗马字（可含 - 和 '）
---@return string kana
---@return string tail
function M.toKana(code)
    local out, i, n = {}, 1, #code
    while i <= n do
        local c = code:sub(i, i)
        local nx = code:sub(i + 1, i + 1)
        local nx2 = code:sub(i + 2, i + 2)
        if c == "n" and nx == "n" and (VOWEL[nx2] or nx2 == "y") then
            out[#out + 1] = "ん" -- konnichiha：前一个 n 是ん，后一个 n 接 i
            i = i + 1
        elseif c == "n" and (nx == "n" or nx == "'") then
            out[#out + 1] = "ん"
            i = i + 2
        elseif c == "n" and nx == "" then
            return table.concat(out), "n"
        elseif c == "n" and not VOWEL[nx] and nx ~= "y" then
            out[#out + 1] = "ん"
            i = i + 1
        elseif c == nx and c:match("[bcdfghjklmpqrstvwxyz]") then
            out[#out + 1] = "っ"
            i = i + 1
        else
            local hit
            for len = math.min(4, n - i + 1), 1, -1 do
                local seg = code:sub(i, i + len - 1)
                if T[seg] then hit = seg break end
            end
            if hit then
                out[#out + 1] = T[hit]
                i = i + #hit
            elseif PREFIX[code:sub(i)] then
                return table.concat(out), code:sub(i)
            else
                out[#out + 1] = c -- 打不出假名的字母原样留下
                i = i + 1
            end
        end
    end
    return table.concat(out), ""
end

--- 平假名 → 片假名（ー 等其他字符不变）。
---@param s string
---@return string
function M.toKatakana(s)
    -- 平假名 U+3041–U+3096 加 0x60 就是片假名；三字节 UTF-8 E3 81 81 – E3 82 96
    return (s:gsub("\227([\129\130])([\128-\191])", function(b2, b3)
        local cp = 0x3000 + (b2:byte() - 0x80) * 64 + (b3:byte() - 0x80)
        if cp < 0x3041 or cp > 0x3096 then return nil end
        cp = cp + 0x60
        return string.char(0xE3, 0x80 + math.floor((cp - 0x3000) / 64), 0x80 + (cp - 0x3000) % 64)
    end))
end

return M
