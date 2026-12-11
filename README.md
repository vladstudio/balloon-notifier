# balloon-notifier

Lightweight macOS CLI notifier that floats a 3D cartoon balloon with a hanging notification plate up from the bottom of the active screen until you click the balloon to pop it.

## Features

- **Pure native macOS** — Swift 6, AppKit, CoreGraphics, QuartzCore, zero external dependencies.
- **Interactive rope physics** — Drag or flick either the balloon or the hanging plate; click the balloon to pop it with a shard burst.
- **Adaptive plate** — Automatically resizes to single-line notification text.
- **Non-intrusive** — Non-activating floating panel, click-through everywhere outside the balloon and plate, idle-sleeps once settled, and exits cleanly after popping.

## Install

Requires macOS 15+ and Swift 6 (`xcode-select --install` or Xcode).

```bash
./build.sh
```

Installs the binary to `~/.local/bin/balloon-notifier` (override with `INSTALL_DIR=/usr/local/bin ./build.sh`).

## Usage

```bash
balloon-notifier "Build finished!"
balloon-notifier --color blue "Deploy complete"
balloon-notifier --timeout 15 "Auto-pops in 15 seconds"
balloon-notifier --wait "Blocks until popped"
balloon-notifier --clear
```

## Tests

```bash
swift test
```
