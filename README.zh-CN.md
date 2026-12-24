# LumaDial

专为 Apple Silicon 打造的 macOS 26/27（液态玻璃）原生外接与内建显示器控制应用及命令行工具。

[English](README.md) | 简体中文

## 主要特性

- **菜单栏控制面板**：原生 `MenuBarExtra(.window)` 与定制单色状态栏 Logo，支持外接屏亮度（SDR 硬件 DDC、HDR 原生系统 `DisplayServices` 实时同步）、音量/静音、输入源、HDR 开关、情景模式、色温预设、待机/唤醒与内建屏亮度。
- **外接显示器深度控制**：`NavigationSplitView` 设置窗口提供亮度、HDR 锁定感知画质与色彩（含 RGB 增益与暗部黑场平衡）、输入源、画面缩放比例、OSD 按键锁与菜单语言、实时刷新率/固件遥测及场景自动切换。
- **内建视网膜屏控制**：支持亮度、原彩显示 (True Tone)、夜览模式 (Night Shift) 与色温强度、持久化 HiDPI 缩放分辨率切换及实时显示规格（分辨率、刷新率/ProMotion、Display P3、EDR 峰值余量）。
- **防冲突快捷键与浮层（可选）**：F1/F2 亮度键按屏幕自动分流（支持 `Option+Shift` 微调，原样放行 `Option+F1/F2` 与 `Command+F1`）；F10–F12 音量键仅在音频输出至外接显示器时生效，并弹出液态玻璃 HUD。
- **双屏亮度联动（可选）**：跟随 MacBook 内置屏亮度变化（含环境光自动调光）按相对差值同步外接屏。
- **多品牌 DDC/CI 兼容**：已针对 AOC U27U2DP Ultra 深度实机适配，兼容 Dell、LG（含 `0xF4` 备用切源）、BenQ、Samsung、ASUS、Philips、EIZO 等及通用 MCCS 2.2，不支持 DDC 时自动回退软件调光。
- **自动多语言**：检测到中文系统时显示简体中文，其余统一显示英文，支持在设置内免重启实时切换。

## 环境要求

- Apple Silicon Mac（`arm64`，不支持 Intel）
- macOS 26.0+、Swift 6.2+（仅需 Xcode Command Line Tools）

## 快速开始

```zsh
# 运行单元测试
swift test --enable-swift-testing --disable-xctest

# 构建 dist/LumaDial.app 与 dist/lumadial-cli
./scripts/build_app.sh

# 启动应用
open dist/LumaDial.app
```

> 快捷键接管需授予「系统设置 → 隐私与安全性 → 辅助功能」权限。本地重新打包（Ad-hoc 签名）后若快捷键无响应，请在辅助功能中移除并重新勾选 LumaDial。

## 命令行工具

```zsh
./dist/lumadial-cli list
./dist/lumadial-cli [--display N] caps
./dist/lumadial-cli [--display N] get 10
./dist/lumadial-cli [--display N] set 10 75
./dist/lumadial-cli [--display N] scan-vendor
```

## 开源致谢

参考了 [MonitorControl](https://github.com/MonitorControl/MonitorControl)（MIT）、[waydabber/m1ddc](https://github.com/waydabber/m1ddc)（MIT）及 VESA MCCS v2.2A / E-EDID 1.4 公开规范，详见 [ACKNOWLEDGMENTS.md](ACKNOWLEDGMENTS.md)。
