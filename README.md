<div align="center">

<img src="Resources/AppIcon-1024.png" width="160" height="160" alt="PinShot">

# PinShot

**1-click Screenshot + Quick Annotator + `Win + V` Multi-Paste Clipboard History for macOS — native Swift, ultra-lightweight.**

![Platform](https://img.shields.io/badge/macOS-13%2B-black)
![License](https://img.shields.io/badge/license-MIT-blue)

</div>

---

## Tính năng

- **Chụp màn hình 1 nút (`⌥⇧S`):** Chụp vùng / cửa sổ hoặc toàn màn hình trực tiếp từ Menu Bar, tự động lưu vào lịch sử PinShot (không làm rác Desktop).
- **Vẽ chú thích nhanh:** Mũi tên, khung khoanh vùng, thêm chữ, làm mờ che thông tin nhạy cảm (`CIPixellate`), Undo/Redo, bấm **Copy & Xong** để copy và cập nhật đè vào lịch sử.
- **Lịch sử Clipboard kiểu `Win + V` (`⌥V`):**
  - Floating popup nổi không cướp focus, lưu chung **Text & Ảnh**, tìm kiếm nhanh, ghim (Pin) mục quan trọng.
  - **Multi-Paste:** Tích chọn nhiều mục để dán 1 lúc (toàn Text -> gộp dán 1 phát; có Ảnh -> dán tuần tự từng mục).
- **Siêu nhẹ & ít RAM:** Native Swift (SwiftUI + AppKit), build trực tiếp bằng `swiftc` không cần Xcode, ảnh lưu ra đĩa và chỉ cache thumbnail nhỏ trong RAM.
- **Đa ngôn ngữ:** Tiếng Việt / English / Theo hệ thống.
- **Tự cập nhật & Login Item:** Kiểm tra GitHub Releases + khởi động cùng macOS (`SMAppService`).

## Build từ source (không cần Xcode)

```bash
bash scripts/build-app.sh
```

Hoặc push tag `v*` lên GitHub để GitHub Actions (`macos-15`) tự động build `.zip` và `.dmg`.
