--[[-- [Julia patch] 日语输入法：罗马字转假名与候选顺序。
@module tests.features.ime.japanese_spec
--]]

local Assert = require("support.assert")
local Romaji = require("features.ime.japanese.romaji")

local function kana(code) return (Romaji.toKana(code)) end
Assert.eq(kana("toshokan"), "としょか")
Assert.eq(select(2, Romaji.toKana("toshokan")), "n")
Assert.eq(kana("kitte"), "きって")
Assert.eq(kana("konnichiha"), "こんにちは")
Assert.eq(kana("onna"), "おんな")
Assert.eq(kana("shinbun"), "しんぶ")
Assert.eq(kana("kon'ya"), "こんや")
Assert.eq(kana("fairu"), "ふぁいる")
Assert.eq(select(2, Romaji.toKana("tok")), "k")
Assert.eq(Romaji.toKatakana("こーひーとねこ"), "コーヒートネコ")
Assert.eq(Romaji.toKatakana("ゔぁ・漢"), "ヴァ・漢")
Assert.eq(Romaji.tailStarts("j")[1], "じ")
Assert.eq(#Romaji.tailStarts("k"), 5)

local sqlite_ok, sqlite = pcall(require, "lua-ljsqlite3/init")
if not sqlite_ok then
    Assert.skip("当前离线环境没有 ljsqlite3 Lua 模块")
end

local path = "test/.japanese-dictionary-spec.sqlite3"
os.remove(path)
local conn = sqlite.open(path)
conn:exec([[
CREATE TABLE meta(k TEXT PRIMARY KEY, v TEXT);
CREATE TABLE entries(code TEXT, text TEXT, weight INTEGER, source_order INTEGER);
INSERT INTO meta VALUES('schema_version', '1'), ('entries', '6'), ('built_at', '2026-12-10');
INSERT INTO entries VALUES
  ('としょかん', '図書館', 100, 1), ('としょかんいん', '図書館員', 50, 2),
  ('としょ', '図書', 90, 3), ('ねこ', '猫', 100, 4),
  ('こおひい', 'コーヒー', 100, 5), ('かんじ', '漢字', 80, 6);
CREATE INDEX idx_code ON entries(code, weight DESC);
]])
conn:close()

package.loaded["utils.paths"] = nil
package.preload["utils.paths"] = function()
    return { imeDictPath = function() return path end }
end
package.loaded["features.ime.table_dictionary"] = nil
package.loaded["features.ime.japanese.dictionary"] = nil
local Dict = require("features.ime.japanese.dictionary")
Assert.is_true(Dict:isAvailable())

local words = Dict:lookup("toshokan")
Assert.eq(words[1], "図書館")
Assert.eq(words[2], "としょかん")
Assert.eq(words[3], "トショカン")
Assert.contains(words, "図書館員")

Assert.eq(Dict:lookup("koohii")[1], "コーヒー")
Assert.eq(Dict:lookup("neko")[1], "猫")
-- 没打完的音节：先显示原样，再给以对应假名开头的词
local partial = Dict:lookup("kanj")
Assert.eq(partial[1], "かんj")
Assert.contains(partial, "漢字")
-- 词库里没有的词仍能打出假名
local plain = Dict:lookup("sakura")
Assert.eq(plain[1], "さくら")
Assert.eq(plain[2], "サクラ")
Dict:reset()
os.remove(path)
