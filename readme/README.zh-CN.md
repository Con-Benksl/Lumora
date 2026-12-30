# Lumora

[English README](../README.md)

专为 MacBook 刘海打造的极致轻量纯 Swift 灵动岛应用——融合黑曜石纯黑机身与 Gemini 液态彩虹脉冲光晕，集 **10 款 AI 编程 Agent 实时监控**、音乐播放控制与 **3 套可切换硬件监控看板**于一体。

## 核心特性

- **10 款 AI 编程 Agent 与审批安全增强**：覆盖 **Antigravity、Claude Code、Codex（桌面端与 CLI 双通道）、Cursor、GitHub Copilot、Pi Agent、OpenCode、Gemini CLI、Windsurf Cascade、Factory Droid**；支持高危命令风险标红、`⌘⏎` / `⌘Esc` 键盘极速审批、上下文窗口水位预警（≥80%）、运行耗时胶囊、精准终端/`tmux` 跳转与并发会话按项目折叠分组。
- **AI 订阅额度 & 用量中心**：支持 **额度 ↔ 消耗** 双模式切换，原生内置 **Antigravity（`agy usage --json` 缓存直连）**、**GPT · Codex（本地 `rate_limits` 免联网解析）**、**Claude（可选 OAuth 实时同步）** 与 **Cursor** 卡片，并自动统计全 10 家 Agent 的本地活动与近 7 天 Token/费用。
- **开发者工作流闭环工具**：开放 `/tmp/lumora.sock` 实时进度与额度推送协议（附 `lumora-activity.py` / `lumora-quota.py`）、零 fork 原生 `libproc` **本地 Dev Server 端口雷达**、离开工位 **Webhook 远程通知**（Bark / ntfy / 飞书 / Slack / Discord）、**刘海拖放暂存架**（跨桌面拖出 / AirDrop / 一键复制 `@path`）与 **专注番茄钟**。
- **3 套灵动岛风格 & 多屏跟随**：**星云脉冲（Gemini Plasma）**、**棱镜光带（Prism Ribbon）**、**纯粹黑曜（Pure OLED）**，支持专辑封面自适应光色、跟随鼠标所在屏幕与可选事件驱动轻量系统 HUD / 低电与内存压力边缘提醒；收起态严格贴合 MacBook 物理刘海，绝不遮挡菜单栏图标。
- **3 套硬件监控看板**：点击展开态右上角 `CPU · 电量` 胶囊即可切入 **极简流光总览 / 分段深潜（含 Top 3 进程、内存分层、电池功耗/温度/健康度/循环次数、实时网速）/ 双环极客仪表**，仅在打开看板时后台低耗采样。
- **音乐播放控制**：支持实时封面、来源应用角标、彩虹进度条点击拖拽、悬停双指横滑切歌与快捷控制（`Space`、`⌃⌘←/→`、`⌃O`）。
- **实时中英双语**：支持跟随系统 / 简体中文 / English 无需重启即时切换。
- **极致精简稳定**：100% 纯 Swift 零外部依赖、零编译警告、纯 GPU 合成动画与非阻塞异步本地 Socket 服务。

## 安装与运行

- 支持 macOS 15.6 及以上版本（Apple Silicon / Intel）。
- 前往 [GitHub Releases](https://github.com/Con-Benksl/Lumora/releases) 下载 `Lumora-3.1.0.dmg`，打开后将 `Lumora.app` 拖入 `应用程序（Applications）` 文件夹。
- **首次打开遇到“未打开 Lumora.app / Apple 无法验证”提示怎么办？**
  由于开源版本采用本地临时签名（ad-hoc），未经过付费 Apple 开发者公证，macOS 15+ 会拦截首次打开（仅显示「完成」和「移到废纸篓」）。任选以下一种方式即可正常启动：
  1. **系统设置放行（推荐）**：弹窗点击 **「完成」**（不要点移到废纸篓）→ 打开 **系统设置 → 隐私与安全性** → 向下滚动找到“已阻止使用 Lumora.app”提示 → 点击 **「仍要打开」** 并输入密码/指纹确认。
  2. **终端一行命令**：将 `Lumora.app` 拖入 `应用程序` 后，在终端执行：
     ```bash
     xattr -cr /Applications/Lumora.app
     ```
     执行完毕后即可直接双击打开。

## 开源协议

基于 GPL-3.0 协议开源，详见 [LICENSE](../LICENSE) 与 [THIRD_PARTY_NOTICES.md](../THIRD_PARTY_NOTICES.md)。
