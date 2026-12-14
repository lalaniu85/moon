#!/usr/bin/env bash
# 月读存量书整理（[Julia patch] 新书自动归类的配套）
# 用法：bash 整理存量.sh <Kindle IP> plan    先看清单，不动任何文件
#       bash 整理存量.sh <Kindle IP> apply   真的挪 + AI 重分类
# 流程：脚本在 Kindle 上放一个标记 → 你在月读图书馆「长按刷新」→ 刷新跑完月读执行整理 → 脚本取回结果
set -euo pipefail
cd "$(dirname "$0")"
IP="${1:?要给 Kindle IP}"
MODE="${2:-plan}"
[ "$MODE" = plan ] || [ "$MODE" = apply ] || { echo "第二个参数是 plan 或 apply"; exit 1; }
D=/mnt/us/koreader/.moon
SSH="ssh -p 2222 root@$IP"

$SSH "grep -q reorganizeMode /mnt/us/koreader/plugins/book.koplugin/source/local/autosort.lua" \
  || { echo "Kindle 上还是旧版修补，先运行：bash install.sh $IP，再重启 KOReader"; exit 1; }

if [ "$MODE" = apply ]; then
  SYNC="/Volumes/home/ebooks-p/.Moon+/books.sync"
  if [ -f "$SYNC" ]; then
    mkdir -p ~/bookjob/backups
    cp "$SYNC" ~/bookjob/backups/books.sync.$(date +%Y%m%d-%H%M%S)
    echo "已备份 NAS 书目到 ~/bookjob/backups/"
  else
    echo "（没挂载 NAS home 共享，书目没备份；要备份就先在访达连上 smb://10.133.1.132 再跑）"
    read -r -p "继续吗？[y/N] " yn
    [ "$yn" = y ] || exit 1
  fi
fi

$SSH "rm -f $D/autosort-reorganize.log; echo $MODE > $D/autosort-reorganize"
echo
echo "现在到 Kindle：月读 → 图书馆 → 长按刷新。"
[ "$MODE" = apply ] && echo "整理期间别锁屏、别关 Wi-Fi、别打开书；书多的话 AI 分类要几分钟。"
echo "等待结果…"
for i in $(seq 1 720); do
  sleep 5
  if $SSH "[ ! -f $D/autosort-reorganize ] && [ -f $D/autosort-reorganize.log ]" 2>/dev/null; then
    OUT="整理-$MODE-$(date +%Y%m%d-%H%M).log"
    $SSH "cat $D/autosort-reorganize.log" > "$OUT"
    cat "$OUT"
    echo
    echo "结果也存在 $(pwd)/$OUT"
    exit 0
  fi
done
echo "等了 1 小时还没结果。确认长按刷新了；不想跑了就：$SSH rm -f $D/autosort-reorganize"
exit 1
