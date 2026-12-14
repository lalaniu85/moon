# Julia 的月读本地修补：新书自动归类等（2026-12-14）

Mac 上的装 / 还原脚本。代码改动本身就在这个分支里（标 `[Julia patch]`），这里的脚本是给 Kindle 上的**发布版**月读按文本位置打补丁用的。

- `install.sh <Kindle IP>`：装全部（新书自动归类 + 存量整理 + 缓存走后台 + custombg 阅读背景跨章 + Kmoe 后台下载）；`install.sh <IP> restore` 还原
- `整理存量.sh <Kindle IP> plan|apply`：把书库里不在 中文/英语/日语/漫画 的书挪进去并让 AI 重分类
- `autosort.json`：默认配置（文件夹名、漫画识别、分类清单），装到 `koreader/.moon/autosort.json`
- `patch_*.py`：各处补丁；对不上位置会报错退出，说明月读 / Kmoe 插件版本变了
- `patch_kmoe.py` 改的是插件市场的 Kmoe 书源插件（不在本仓库）

详细说明见 Claude 项目文档 `claude/月读修补-新书自动归类.md`。
