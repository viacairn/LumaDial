# LumaDial

专为 Apple Silicon 打造的 macOS 26/27（液态玻璃）原生外接显示器 DDC/CI 控制应用与命令行工具。

[English](README.md) | 简体中文

## 主要特性

- **菜单栏控制面板**：原生 `MenuBarExtra(.window)`，支持外接屏亮度、音量/静音、快捷场景、输入源、情景模式、色温预设、HDR 开关、待机/唤醒与内置视网膜屏亮度调节。
- **原生设置窗口**：`NavigationSplitView` 分栏界面，提供逐屏 RGB 增益、自定义场景预设、深浅外观与日夜定时自动切换及品牌兼容清单。
- **防冲突快捷键与浮层（可选）**：F1/F2 亮度键按屏幕自动分流（支持 `Option+Shift` 微调，原样放行 `Option+F1/F2` 与 `Command+F1`）；F10–F12 音量键仅在音频输出至外接显示器时生效，并弹出液态玻璃 HUD。
- **双屏亮度联动（可选）**：跟随 MacBook 内置屏亮度变化（含环境光自动调光）按相对差值同步外接屏。
- **多品牌 DDC/CI 兼容**：已在 AOC U27U2DP Ultra 实机验证，兼容 Dell、LG（含 `0xF4` 备用切源）、BenQ、Samsung、ASUS、Philips、EIZO 等及通用 MCCS 2.2，不支持 DDC 或开启 HDR 时自动回退软件调光。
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
