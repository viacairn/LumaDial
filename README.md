# LumaDial

Native macOS 26/27 (Liquid Glass) DDC/CI external monitor controller and CLI for Apple Silicon Macs.

English | [简体中文](README.zh-CN.md)

## Features

- **Menu Bar Panel**: Native `MenuBarExtra(.window)` for brightness, volume/mute, scene presets, input source, picture mode, color preset, HDR toggle, display sleep/wake, and built-in Retina brightness.
- **Settings Window**: Native `NavigationSplitView` for per-display RGB gains, custom presets, Light/Dark & scheduled automation, and compatibility info.
- **Zero-Conflict Media Keys (Optional)**: F1/F2 brightness routes by cursor/active display (`Option+Shift` fine steps; system combos like `Option+F1/F2` and `Command+F1` pass through); F10–F12 volume routes via DDC only when audio outputs to the external display, with a native Liquid Glass HUD.
- **Dual-Display Sync (Optional)**: Syncs external display brightness relatively with MacBook built-in brightness changes.
- **Multi-Brand DDC/CI**: Hardware-verified on AOC U27U2DP Ultra, plus dynamic MCCS 2.2 support for Dell, LG (`0xF4` alt input), BenQ, Samsung, ASUS, Philips, EIZO, and more, with automatic Software Dimming fallback.
- **Auto Multi-Language**: Uses Simplified Chinese on Chinese locales and English on all others, with live switching in Settings.

## Requirements

- Apple Silicon Mac (`arm64`; Intel is not supported)
- macOS 26.0+ & Swift 6.2+ (Command Line Tools sufficient)

## Quick Start

```zsh
# Run tests
swift test --enable-swift-testing --disable-xctest

# Build dist/LumaDial.app & dist/lumadial-cli
./scripts/build_app.sh

# Launch app
open dist/LumaDial.app
```

> Media key control requires **System Settings → Privacy & Security → Accessibility**. After local dev rebuilds (ad-hoc signed), re-enable LumaDial in Accessibility if keys stop responding.

## CLI Usage

```zsh
./dist/lumadial-cli list
./dist/lumadial-cli [--display N] caps
./dist/lumadial-cli [--display N] get 10
./dist/lumadial-cli [--display N] set 10 75
./dist/lumadial-cli [--display N] scan-vendor
```

## Acknowledgments

Built with references to [MonitorControl](https://github.com/MonitorControl/MonitorControl) (MIT), [waydabber/m1ddc](https://github.com/waydabber/m1ddc) (MIT), and VESA MCCS v2.2A / E-EDID 1.4. See [ACKNOWLEDGMENTS.md](ACKNOWLEDGMENTS.md).
