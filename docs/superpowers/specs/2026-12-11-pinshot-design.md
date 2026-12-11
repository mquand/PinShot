# PinShot — Design & Requirements Specification

**Date:** 2026-12-11  
**Target Platform:** macOS 13.0+ (Universal: Apple Silicon `arm64` + Intel `x86_64`)  
**Repository:** `mquand/PinShot` (standalone project, inheriting the lightweight Swift infrastructure patterns of `mquand/ClearMMR`)

---

## 1. Intent & Why

Users coming from Windows to macOS — and power users who copy/screenshot frequently in daily work — hit two recurring friction points on macOS:
1. **Single-item clipboard:** macOS only remembers the last copied item. Copying multiple snippets/values and pasting them together later requires switching back and forth repeatedly.
2. **Ephemeral / cluttered screenshots:** Taking multiple screenshots either clutters the Desktop with files or gets lost if copied only to the single-slot clipboard, and macOS lacks a fast, unified "capture -> quick draw/blur -> copy/keep in history" loop.

**PinShot** solves both in one ultra-lightweight Menu Bar utility built for daily personal workflow and public distribution to other macOS users.

---

## 2. Goals, Non-Goals & Anti-Goals

### Goals (MVP v1)
- **Clipboard History (`Win + V` style):** Automatically record copied text and images, support pinning important items, instant keyword search, and **multi-select paste** (paste multiple selected items in one action, joined by newline/space or pasted sequentially).
- **1-Button Screenshot + History:** Capture screen region/window/fullscreen with **1 button click** in the Menu Bar (or a global hotkey), automatically saving the capture into PinShot's unified history without cluttering the Desktop.
- **Quick Image Annotation:** Open a floating editor immediately after capture (or from any image in history) to draw arrows, rectangles/highlights, text, and blur/pixelate sensitive areas, then copy to clipboard or save to disk in one click.
- **Native Speed & Low RAM:** Instant popup response (`< 50ms`), near-zero CPU when idle, and low background RAM usage (target `~25–50 MB` idle).
- **Modular Foundation:** Clean service/module boundaries so future Windows-style utilities (e.g., OCR text extractor, `Alt+Tab` per-window switcher, `Cmd+X` file cut) can be added later without bloating the core.

### Non-Goals (Out of Scope for v1)
- Video/screen recording or GIF capture.
- Cloud sync across devices.
- Other Windows-style utilities (`Alt+Tab` window switcher, Finder `Cmd+X` file cut, Volume Mixer, Window Snapping) — deferred to post-v1 modules.
- Heavy image editing (layers, filters, PSD-style tools).

### Anti-Goals (Failure Conditions)
- Using Electron or any Chromium-based runtime that consumes 150–300 MB RAM idle.
- Keeping full-resolution screenshot bitmaps in RAM, causing memory to balloon as history grows.
- Blocking the user behind modal dialogs or requiring Xcode to build/distribute.

---

## 3. Constraints

- **OS:** macOS 13.0+ (for SwiftUI `MenuBarExtra`, `SMAppService`, and `ScreenCaptureKit`).
- **Build & Tooling:** Pure Swift (`swiftc` universal build script, no Xcode project or third-party dependencies required, matching `ClearMMR`'s build philosophy).
- **Permissions:**
  - *Screen Recording* permission for capturing screen content.
  - *Accessibility* permission for global hotkeys and simulating `Cmd + V` auto-paste into the active app (must degrade gracefully to "copy to clipboard + notify" if Accessibility is not granted).
- **Distribution:** Ad-hoc signed `.app` / `.dmg` via GitHub Releases with SHA-256 verified auto-updater; localized in Vietnamese (`vi`) and English (`en`).

---

## 4. Approaches Considered

### Tech Stack
1. **Native Swift (SwiftUI + AppKit) — *Selected***
   - *Pros:* Lowest possible RAM (`~25–50 MB`), instant `NSPanel` popup, direct access to `NSPasteboard`, `ScreenCaptureKit`, `CoreGraphics`, `SMAppService`, and `CryptoKit`.
   - *Cons:* macOS-only, written in Swift.
2. **Tauri (Rust + WebKit)**
   - *Pros:* Familiar web UI if using HTML/TS.
   - *Cons:* Still requires native Swift/Obj-C bridges for `ScreenCaptureKit`, global hotkeys, and `CGEvent` paste simulation; higher RAM (`~60–100 MB`) and slower popup open than native `NSPanel`.
3. **Electron — *Rejected***
   - Violates the core low-RAM and instant-response requirement (`150–300+ MB` RAM idle).

### Project Structure
1. **Integrate directly into `ClearMMR`**
   - *Pros:* Single Menu Bar app.
   - *Cons:* Mixes system RAM/disk maintenance with daily clipboard/screenshot productivity.
2. **Standalone `PinShot` Repository — *Selected***
   - *Pros:* Focused product identity, clean codebase, reuses `ClearMMR`'s proven `swiftc` build script, `MenuBarExtra` shell, `Updater`, `SMAppService` login item, and VI/EN localization pattern.

---

## 5. Architecture & Decided Behavior

### 5.1 Windowing Model
- **`MenuBarExtra` (`.window` style):** Quick-access hub on the Menu Bar featuring:
  - **1-Button Screenshot** trigger (Region / Window / Fullscreen).
  - **Open Clipboard History** button.
  - Recent 3–5 items preview, retention/settings, Login Item toggle, Check for Updates, Quit.
- **Clipboard Floating `NSPanel`:** Triggered via global shortcut (e.g., `Option + V` / configurable) or Menu Bar button. Appears immediately without activating/stealing permanent focus from the target app, supports keyboard navigation (`↑`/`↓`, `Enter` to paste, `Space` to multi-select, `Esc` to close).
- **Screenshot Annotator `NSWindow`:** Independent floating window opened on capture (configurable: auto-open editor vs silent save-to-history) or when clicking "Edit" on any image in history. Does not auto-dismiss on focus loss.

### 5.2 Core Modules
1. **`ClipboardManager`:**
   - Polls `NSPasteboard.general.changeCount` on a lightweight async loop (e.g., `0.4–0.5s` via `Task.sleep`, near-zero CPU).
   - Deduplicates consecutive identical items; ignores concealed/transient pasteboard types (e.g., password managers like 1Password).
   - **Multi-Paste:** Users can check/select multiple items and trigger:
     - *Paste Joined* (concatenates selected text items with a configurable separator, default `\n`, writes to pasteboard and simulates `Cmd + V`).
     - *Copy Joined* (copies without auto-pasting if Accessibility is off).
   - Supports **Pin** (exempt from auto-prune) and **Search**.
2. **`ScreenshotService` & `AnnotatorView`:**
   - Captures region/window/fullscreen and saves PNG to disk immediately, adding an entry to `HistoryStore`.
   - `AnnotatorView` uses `CoreGraphics` / SwiftUI `Canvas` to render non-destructive vector annotations (Arrow, Rectangle, Highlight, Text, Blur/Pixelate) over the captured image, with Undo/Redo, **Copy** (renders flattened image to `NSPasteboard`), and **Save As** (exports to chosen folder).
3. **`HistoryStore` (Storage & RAM Budget):**
   - Stores image files on disk under `~/Library/Application Support/PinShot/images/`.
   - Stores item metadata (ID, type, text content/preview, image filename, timestamp, pinned flag) on disk (lightweight JSON or SQLite).
   - Keeps **only metadata + small downscaled thumbnails** in RAM; full-resolution images are loaded lazily only when editing or pasting, then released.
   - Configurable max history count / auto-prune for unpinned items (e.g., keep last 100 items or 7 days).
4. **Shared Infrastructure (from `ClearMMR`):**
   - `Updater.swift` (GitHub Releases + `CryptoKit` SHA-256 verification).
   - `SMAppService.mainApp` Login Item toggle.
   - `Localizable.strings` (`vi` and `en`).
   - `scripts/build-app.sh` (`swiftc -O` universal binary + `.app` bundle + `.dmg` packaging).

---

## 6. Left to the Builder

- Exact Swift source file organization under `Sources/PinShot/`.
- Choice between JSON index vs. SQLite (`libsqlite3`) for `HistoryStore` (both are zero-dependency on macOS).
- Default global hotkey bindings and customization UI.
- Exact visual layout/polish of the Clipboard `NSPanel` and `AnnotatorView` toolbar.
- Script/command to convert `Resources/AppIcon-1024.png` into `Resources/AppIcon.icns` (`sips` + `iconutil`).
