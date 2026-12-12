<div align="center">

<img src="Resources/AppIcon-1024.png" width="160" height="160" alt="PinShot">

# PinShot

**1-click Screenshot + Quick Annotator + `Win + V` Multi-Paste Clipboard History for macOS — native Swift, ultra-lightweight.**

[![Release](https://img.shields.io/github/v/release/mquand/PinShot)](https://github.com/mquand/PinShot/releases)
![Platform](https://img.shields.io/badge/macOS-13%2B-black)
![License](https://img.shields.io/badge/license-MIT-blue)

[Tiếng Việt](#tiếng-việt) · [English](#english)

</div>

---

## Tiếng Việt

### Tính năng
- **Chụp màn hình (`⌥⇧S`):** Chụp vùng / cửa sổ (bấm `Space` để chọn nhanh cả cửa sổ app) hoặc toàn màn hình (`⌥⇧F`), tự động lưu vào lịch sử PinShot mà không làm rác Desktop.
- **Chụp nhanh (`⌃⌥⇧S`):** Chụp xong copy thẳng vào clipboard và lưu vào lịch sử, **không mở Annotator lẫn preview** — tương đương `⌃⇧3` của macOS. Trong Annotator có checkbox "Lưu vào lịch sử" để bỏ lưu khi cần.
- **Vẽ chú thích nhanh:** Mũi tên, khung khoanh vùng, hình tròn, đường thẳng, tô màu, làm mờ che thông tin nhạy cảm, đánh số thứ tự, **cắt ảnh (Crop)**, Undo/Redo snapshot (hoàn tác cả thao tác kéo/xoá/sắp xếp layer).
- **Chọn & di chuyển:** Click vào hình/chữ đã vẽ để chọn (hiện khung chọn), giữ và kéo để đổi vị trí.
- **Phím tắt trong Annotator:** `⌘Z` hoàn tác, `⇧⌘Z` làm lại, `Enter` = Copy & Done, `Esc` đóng.
- **Tự dán sau Copy & Done:** Ảnh sau khi copy được tự gửi `Cmd+V` vào app đang dùng — dán thẳng như Windows, kể cả app Electron khó tính.
- **Cửa sổ PinShot tự ẩn khi chụp:** Clipboard panel, Settings, Annotator đang mở sẽ được ẩn trong lúc chụp để không bị "kéo" vào ảnh.
- **Lịch sử Clipboard kiểu `Win + V` (`⌥V`):**
  - Floating popup nổi trên cùng, không kích hoạt app PinShot, lưu chung **Text & Ảnh**, tìm kiếm nhanh, ghim (Pin) mục quan trọng.
  - **Multi-Paste:** Tích chọn nhiều mục để dán 1 lúc (toàn Text → gộp dán 1 phát; có Ảnh → dán tuần tự từng mục).
- **Siêu nhẹ & ít RAM:** Native Swift (SwiftUI + AppKit), build bằng `swiftc` không cần Xcode, ảnh lưu ra đĩa (`~/Library/Application Support/PinShot/`) và chỉ cache thumbnail nhỏ trong RAM.
- **Tùy chỉnh phím tắt (hỗ trợ cả phím F1–F20), Đa ngôn ngữ (Việt/Anh) & Khởi động cùng macOS.**
- **Cửa sổ Cài đặt riêng:** phím tắt, quyền hệ thống, cập nhật, gỡ cài đặt và xoá lịch sử gom về một chỗ.
- **Cập nhật trong app:** tự kiểm tra bản mới, tải `.dmg`, cài đè rồi tự mở lại bản mới. Không cần thoát app bằng tay.

### Cài đặt & Thiết lập lần đầu (Bắt buộc)

1. **Cài đặt app:**
   - Tải `PinShot-vX.Y.Z.dmg` tại [Releases](https://github.com/mquand/PinShot/releases) và kéo **PinShot.app** vào thư mục **Applications**.
   - Vì app dùng **ad-hoc sign** (chưa qua notarization của Apple), lần đầu mở nếu macOS báo chặn, hãy **chuột phải vào PinShot.app → Open**, hoặc chạy lệnh sau trong Terminal:
     ```bash
     xattr -dr com.apple.quarantine /Applications/PinShot.app
     ```

2. **Cấp 2 quyền hệ thống để app hoạt động đầy đủ:**
   - **Quyền Ghi màn hình (Screen Recording)** — *để chụp được các cửa sổ app đang mở thay vì chỉ thấy hình nền:*
     - Mở **System Settings** (Cài đặt hệ thống) → **Privacy & Security** (Quyền riêng tư & Bảo mật) → **Screen & System Audio Recording**.
     - Bật công tắc cho **PinShot** (nếu chưa có, bấm `+` và chọn `/Applications/PinShot.app`).
   - **Quyền Trợ năng (Accessibility)** — *để tự động dán (`Cmd + V`) vào app khác (phím tắt toàn cục không cần quyền này):*
     - Mở **System Settings** → **Privacy & Security** → **Accessibility**.
     - Bật công tắc cho **PinShot** (hoặc bấm nút **Cấp quyền** ngay trên popup Clipboard).
   - Sau khi bật quyền, **thoát PinShot và mở lại** để macOS áp dụng quyền mới.
   - **macOS 15 trở lên:** macOS có thể hỏi lại quyền Ghi màn hình định kỳ (khoảng mỗi tháng) hoặc sau mỗi lần cập nhật app. Nếu công tắc đang bật mà vẫn bị hỏi, hãy tắt rồi bật lại quyền, sau đó thoát và mở lại PinShot.
   - **Luôn chạy app từ `/Applications`:** macOS gắn quyền theo cả đường dẫn lẫn chữ ký. Mở PinShot trực tiếp từ file `.dmg` hoặc thư mục Downloads sẽ khiến hệ thống chạy app ở vị trí tạm và quên quyền sau mỗi lần mở.
   - Từ **v0.3.3**, bản build dùng chữ ký có designated requirement cố định (`com.pinshot.app`) nên quyền được giữ qua các lần cập nhật. Khi cài v0.3.3 lần đầu vẫn cần cấp quyền lại một lần.
   - **Tự cập nhật chỉ chạy khi app nằm trong `/Applications`.** App tải bản mới, thay thế bundle đang chạy rồi tự mở lại; nếu không ghi được vào thư mục app, PinShot mở sẵn file `.dmg` để bạn kéo tay.

3. **Tùy chỉnh nhanh sau khi mở:**
   - Click icon PinShot trên Menu Bar → **Cài đặt phím tắt** để đổi `⌥V`, `⌥⇧S`, `⌥⇧F`, `⌃⌥⇧S` (chụp nhanh) theo thói quen — hỗ trợ cả phím F1–F20.
   - Bật **Khởi động cùng macOS** nếu muốn app tự chạy nền mỗi khi mở máy.

---

## English

### Features
- **Screenshot (`⌥⇧S`):** Capture a region or app window (press `Space` while capturing to select an open window) or fullscreen (`⌥⇧F`). Captures are saved directly to PinShot history without cluttering your Desktop.
- **Quick Capture (`⌃⌥⇧S`):** Copies straight to clipboard and saves to history **without opening the Annotator or preview** — the `⌃⇧3` equivalent. The Annotator also has a "Save to history" checkbox for captures you want to keep out of history.
- **Quick Annotator:** Draw arrows, rectangles, circles, lines, freehand, highlighter, text, blur/pixelate sensitive areas, numbering, and **crop** — with snapshot-based Undo/Redo that also covers move/delete/reorder.
- **Select & move:** Click any drawn shape or text to select it (marching-ants frame), then drag to reposition.
- **Annotator shortcuts:** `⌘Z` undo, `⇧⌘Z` redo, `Enter` = Copy & Done, `Esc` closes.
- **Auto-paste on Copy & Done:** The annotated image is copied and a synthetic `Cmd+V` is sent straight into the previously active app — works even with picky Electron apps.
- **Self-hiding windows:** PinShot's own windows (clipboard panel, Settings, Annotator) hide during capture so they never appear inside screenshots.
- **`Win + V` Clipboard History (`⌥V`):**
  - Non-activating floating panel storing both **Text & Images**, with instant search and Pin support.
  - **Multi-Paste:** Select multiple items to paste at once (text items are joined and pasted together; image/mixed selections are pasted sequentially).
- **Lightweight & Low RAM:** Pure native Swift (SwiftUI + AppKit), built directly with `swiftc` (no Xcode required). Full-res images live on disk (`~/Library/Application Support/PinShot/`), keeping only small thumbnails in RAM.
- **Customizable Shortcuts (F1–F20 supported), VI/EN Localization & Launch at Login.**
- **Dedicated Settings window:** shortcuts, system permissions, updates, uninstall and history cleanup in one place.
- **In-app updates:** checks for new builds, downloads the `.dmg`, replaces the installed app and reopens the new version. No manual quit needed.

### Installation & First-Time Setup

1. **Install the app:**
   - Download `PinShot-vX.Y.Z.dmg` from [Releases](https://github.com/mquand/PinShot/releases) and drag **PinShot.app** into **Applications**.
   - PinShot is **ad-hoc signed** (not notarized). On first launch, if macOS blocks opening it, **right-click PinShot.app → Open**, or run:
     ```bash
     xattr -dr com.apple.quarantine /Applications/PinShot.app
     ```

2. **Grant the 2 required macOS permissions:**
   - **Screen Recording** — *required so screenshots capture open application windows instead of only the desktop wallpaper:*
     - Open **System Settings** → **Privacy & Security** → **Screen & System Audio Recording**.
     - Enable **PinShot** (or click `+` and select `/Applications/PinShot.app`).
   - **Accessibility** — *required for automatic pasting (`Cmd + V`) into active apps (global hotkeys do not need it):*
     - Open **System Settings** → **Privacy & Security** → **Accessibility**.
     - Enable **PinShot** (or click **Grant** in the Clipboard panel banner).
   - **Quit and relaunch PinShot** after toggling these permissions.
   - **macOS 15 and later:** macOS may ask you to re-approve Screen Recording periodically (about once a month) or after each app update. If the switch is already on but macOS still asks, toggle it off and on again, then quit and reopen PinShot.
   - **Always run the app from `/Applications`:** macOS binds permissions to both the path and the signature. Launching PinShot from the `.dmg` or the Downloads folder makes macOS run it from a temporary location and forget the grants.
   - Starting with **v0.3.3**, builds carry a fixed designated requirement (`com.pinshot.app`), so permissions survive future updates. You still need to grant them once when installing v0.3.3.
   - **Automatic updates require the app to live in `/Applications`.** PinShot downloads the new build, swaps the running bundle and reopens itself; if it cannot write there, it opens the `.dmg` so you can drag it manually.

3. **Optional preferences:**
   - Open the Menu Bar popover → **Keyboard Shortcuts** to customize `⌥V`, `⌥⇧S`, `⌥⇧F` and `⌃⌥⇧S` (quick capture) — F1–F20 keys are supported.
   - Enable **Launch at Login** to start PinShot automatically with macOS.

---

## Build from source (no Xcode required)

```bash
bash scripts/build-app.sh
```

Or push a `v*` tag to trigger GitHub Actions (`macos-15`) to build `.zip` and `.dmg` releases automatically. Releases are only built from version tags — pushes to `main` do not trigger CI.

Release process:

```bash
git add -A
git commit -m "feat: ..."
git push origin main
git tag vX.Y.Z          # e.g. v0.3.12 — must start with "v", no dot after it
git push origin vX.Y.Z
```

The tag push triggers the **Build & Release** workflow, which builds a universal binary (arm64 + x86_64), packages `.zip` and `.dmg`, and publishes them to [Releases](https://github.com/mquand/PinShot/releases). To re-run a release for the same version, move the tag and force-push it: `git tag -f vX.Y.Z && git push -f origin vX.Y.Z`.

To build locally instead (requires Command Line Tools only, no Xcode):

```bash
bash scripts/build-app.sh X.Y.Z   # optional version override; defaults to latest git tag
```
