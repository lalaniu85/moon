#!/usr/bin/env bash
# 月读 [Julia patch] 新书自动归类：装 / 还原
# 用法：bash install.sh [Kindle IP] [restore]   （IP 默认 10.133.1.55）
# 装的时候不整个覆盖 webdav.lua：先从 Kindle 拷下来，在 Mac 上按位置打修补，再传回去。
set -euo pipefail
cd "$(dirname "$0")"
IP="${1:-10.133.1.55}"
MODE="${2:-install}"
PL=/mnt/us/koreader/plugins/book.koplugin
P=$PL/source/local
CFG=/mnt/us/koreader/.moon/autosort.json
SSH="ssh -p 2222 root@$IP"
SCP="scp -O -P 2222"

BG_FILES="workers/ui/task_dialog.lua desktop/detail/cache.lua desktop/detail/actions.lua"
KM=/mnt/us/koreader/plugins/moonsource-kmoe.koplugin/moonsource_kmoe/source.lua

if [ "$MODE" = restore ]; then
  $SSH "[ -f $P/webdav.lua.bak-autosort ] && mv $P/webdav.lua.bak-autosort $P/webdav.lua; rm -f $P/autosort.lua $CFG"
  for f in $BG_FILES; do $SSH "[ -f $PL/$f.bak-bg ] && mv $PL/$f.bak-bg $PL/$f || true"; done
  $SSH "[ -f $KM.bak-kmoe ] && mv $KM.bak-kmoe $KM || true"
  $SSH "[ -f $PL/reader/prefs.lua.bak-prefs ] && mv $PL/reader/prefs.lua.bak-prefs $PL/reader/prefs.lua || true"
  echo "已还原，重启 KOReader 生效"
  exit 0
fi

# autosort.lua 用到的月读函数都得在
for want in "parseBookProps = parseBookProps" "remoteStableId = remoteStableId" "coverPath = coverPath" "readFile = readFile" "stem = stem"; do
  $SSH "grep -q '$want' $P/common.lua" || { echo "Kindle 上的月读缺 $want，没装。找 Claude 按新版重做。"; exit 1; }
done
$SSH "grep -q 'function AI.jsonExtract' $PL/ai.lua && grep -q 'function BookDB.upsertLocal' $PL/book/books_db.lua" \
  || { echo "Kindle 上的月读缺 AI / 书库接口，没装。找 Claude 按新版重做。"; exit 1; }

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
# 原版只备份一次；已经装过的话从备份重新打
$SSH "[ -f $P/webdav.lua.bak-autosort ] || cp $P/webdav.lua $P/webdav.lua.bak-autosort"
$SCP "root@$IP:$P/webdav.lua.bak-autosort" "$TMP/webdav.lua"
python3 patch_webdav.py "$TMP/webdav.lua" "$TMP/webdav.patched.lua"
$SCP "$TMP/webdav.patched.lua" "root@$IP:$P/webdav.lua"
$SCP autosort.lua "root@$IP:$P/autosort.lua"
# 缓存书籍 / 漫画直接后台跑（3 个文件，同样从原版备份重新打）
for f in $BG_FILES; do
  $SSH "[ -f $PL/$f.bak-bg ] || cp $PL/$f $PL/$f.bak-bg"
  mkdir -p "$TMP/bg/$(dirname $f)"
  $SCP "root@$IP:$PL/$f.bak-bg" "$TMP/bg/$f"
done
python3 patch_background.py "$TMP/bg"
for f in $BG_FILES; do $SCP "$TMP/bg/$f" "root@$IP:$PL/$f"; done
# 章节书跨章带上 custombg 阅读背景
$SSH "[ -f $PL/reader/prefs.lua.bak-prefs ] || cp $PL/reader/prefs.lua $PL/reader/prefs.lua.bak-prefs"
$SCP "root@$IP:$PL/reader/prefs.lua.bak-prefs" "$TMP/prefs.lua"
python3 patch_prefs.py "$TMP/prefs.lua" "$TMP/prefs.patched.lua"
$SCP "$TMP/prefs.patched.lua" "root@$IP:$PL/reader/prefs.lua"
# Kmoe 打开漫画的下载窗加「后台运行」（装了 Kmoe 插件才改）
if $SSH "[ -f $KM ]"; then
  $SSH "[ -f $KM.bak-kmoe ] || cp $KM $KM.bak-kmoe"
  $SCP "root@$IP:$KM.bak-kmoe" "$TMP/kmoe_source.lua"
  python3 patch_kmoe.py "$TMP/kmoe_source.lua" "$TMP/kmoe_source.patched.lua"
  $SCP "$TMP/kmoe_source.patched.lua" "root@$IP:$KM"
fi
# 配置文件：已有就不覆盖（保留自己改过的分类）
$SSH "[ -f $CFG ]" || $SCP autosort.json "root@$IP:$CFG"
echo "装好了，重启 KOReader 生效。配置在 koreader/.moon/autosort.json"
