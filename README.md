# Latch

Free, open-source macOS window manager with **saved multi-window Layouts**, **automatic monitor-change restore**, and **per-app window rules** — built as a clean MIT fork of [Rectangle](https://github.com/rxhanson/Rectangle).

Keeps everything Rectangle does (keyboard shortcuts, drag-to-snap, halves/thirds/quarters/sixths, Todo mode, multi-window tiling) and adds full workspace layout management with zero subscriptions or telemetry.

## What Latch Adds

### Saved Multi-Window Layouts
Save where every open window lives across all connected displays and restore them with one click, a global keyboard shortcut, or a URL command:
- **Save:** Menu bar → **Layouts → Save Current Layout…**, or **Settings → Layouts**.
- **Restore:** From the Layouts menu, a custom shortcut per layout, or via URL scheme (works with Raycast, Apple Shortcuts, and scripts):
  ```bash
  open "latch://restore-layout?name=Desk"
  ```
- **Smart window matching:** Matches saved windows by exact title first, then by front-to-back order per app (extra windows are untouched; minimized windows restore only on exact title match).
- **Display-aware scaling:** Restores exact coordinates when a display is present, scales proportionally if its resolution/arrangement changed, or falls back proportionally to the primary display if unplugged.
- **Auto-restore on monitor change:** Turn on *"Auto-restore on …"* to automatically restore a layout 2 seconds after the exact set of connected displays changes (plug in your desk monitor → Desk layout; unplug → Laptop layout). Sleep/wake with unchanged monitors does nothing.
- **Launch missing apps:** Automatically opens closed apps in the background (without stealing focus) and places their windows as they appear.

### Per-App New-Window Rules
Open **Settings → App Rules** to choose where each app's new windows open (e.g. Terminal → Left Half, Browser → Maximize on external monitor), exempt specific apps (*Leave alone*), or configure a default action for all other apps.

## Download & Install

Download `Latch-1.0.0-macOS.dmg` (or `.zip`) from the [Releases](https://github.com/solvyxtech/latch/releases) page and drag **Latch.app** to `/Applications`.

> **Note (ad-hoc signed open-source build):** Because this release is not notarized with a paid Apple Developer certificate, macOS Gatekeeper may warn on first launch. Remove the quarantine flag once after copying to `/Applications`:
> ```bash
> xattr -cr /Applications/Latch.app
> ```
> Then grant Accessibility permission in **System Settings → Privacy & Security → Accessibility**.

## Building & Testing from Source

Requires macOS and Xcode.

```bash
# Run headless test suite (833 tests, opens no windows)
./test-quiet.sh

# Release build (ad-hoc signed)
./build.sh release
```

## Architecture & Credits

Latch is based on [Rectangle](https://github.com/rxhanson/Rectangle) (MIT License, Copyright 2019–2026 Ryan Hanson), itself based on Spectacle (Eric Czarny). All Latch additions live in `Rectangle/Fork/` with unit & snapshot tests in `RectangleTests/Latch*Tests.swift`. Upstream Sparkle auto-updates are disabled so stock Rectangle releases never overwrite Latch.

## License

MIT License — see [LICENSE](LICENSE).
