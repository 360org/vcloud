# Báo cáo Audit Kỹ Thuật & Phát Hành VCloud (Flutter Client & Odoo Backend)

| Hạng mục | Thông tin kiểm toán |
|---|---|
| **Mã phát hành** | `v2.9.43+212` |
| **Ngày kiểm toán & phát hành** | 2026-12-23 |
| **Phạm vi kiểm toán** | Frontend Flutter App (`vclients`, `github/main`), Backend Odoo 17 (`v_mobile_17`, `origin/17.0`), Backend Odoo 19 (`v_mobile_19`, `origin/19.0`) |
| **Phiên bản Frontend** | `2.9.43+212` (`pubspec.yaml`) |
| **Phiên bản Backend** | Odoo 17 `17.0` (`431e8a6`, MR `!129`) · Odoo 19 `19.0` (`d73810c`, MR `!127`) |
| **Trạng thái kiểm định** | 🟢 **AUDIT VERIFIED — 1.474/1.474 CI TESTS PASS** |

---

## 1. Trạng Thái Kiểm Chứng Kỹ Thuật 6 Trụ Cột

| Trụ cột kiểm định | Kết quả | Chi tiết chứng minh |
|---|:---:|---|
| **1. Static Analysis (Phân tích tĩnh)** | ✅ PASS | `flutter analyze --no-fatal-infos` đạt **0 errors / 0 warnings** trên toàn bộ repo `vclients`. |
| **2. Automated Unit / Widget Tests** | ✅ PASS | **`1.474 / 1.474` tests PASS** (`flutter test --exclude-tags=live-server`), bao gồm **43/43** bộ test Chat V2 và **99/99** bộ test Ticket. |
| **3. Runtime & Live API Verification** | ✅ PASS | Kiểm chứng trực tiếp trên Android Emulator `VCloud_API34` + Local Server Odoo 19 (`http://192.168.1.100:1910`, DB `vuahethong_1212`): kéo pull-to-refresh ở tab `Kênh 13` giữ nguyên đủ danh sách kênh; Ticket `#1963` (chính chủ) hiển thị nút khóa **`Bạn đã nhận`**; Ticket `#1962` (đồng nghiệp) hiển thị **`Đã có người nhận`** và chạm nhẹ hiện toast đầy đủ họ tên không cắt chữ. |
| **4. Architecture, Null-Safety & Security Review** | ✅ PASS | Không phát sinh package mới hay refactor ngoài phạm vi; giữ nguyên cơ chế làm sạch session, phân quyền Portal/Internal, và không sửa đổi hợp đồng API cũ. |
| **5. App Store Connect & Google Play Compliance** | ✅ PASS | `pubspec.yaml` nâng lên **`2.9.43+212`** (mở train iOS mới sau khi Apple duyệt & đóng train `2.9.42`, đồng thời tăng `versionCode` cho Google Play); `ios/Runner/Info.plist` giữ chuẩn `ITSAppUsesNonExemptEncryption = false`. |
| **6. Git Hygiene & Multi-Version Sync** | ✅ PASS | Đã merge sạch PR `#41`, `#42`, `#43` vào `github/main`; 0 PR mở trên GitHub; 0 MR mở trên GitLab (`17.0` & `19.0` đồng bộ 0/0); 100% commit dùng trailer `Authored-By: 360org <support@360.org.vn>`. |

---

## 2. Chi Tiết Thay Đổi Trong Bản Phát Hành v2.9.43+212

### 🔹 Frontend Mobile (`vclients`, PR `#41` – `#43` → `github/main`):
- **Chat V2 — Giữ nguyên danh sách kênh theo tab khi kéo làm mới (`PR #43`):**
  - Cập nhật `ChatV2ChannelsNotifier.refresh({String? activeCategory})` và `ChatV2ListScreen` để tự nạp lại đúng nhóm kênh đang chọn sau khi pull-to-refresh, không làm biến mất danh sách ở tab `Kênh`, `Zalo`, `Zalo OA`, `Zalo cá nhân`, `Livechat`, `CSKH`.
- **Ticket — Sửa trạng thái `doing` & khóa nút đã nhận theo chính chủ / đồng nghiệp (`PR #43`):**
  - `TicketRepository._ticketFromOdoo` bổ sung nhận diện `doing` theo `status`, `stage_name` và fallback `user_name` khi endpoint chi tiết thiếu `user_id`.
  - `_TicketActionBar` hiển thị **`Bạn đã nhận`** (khóa cứng) cho chính chủ hoặc **`Đã có người nhận`** (chạm nhẹ hiện toast tên đầy đủ người đang xử lý) cho đồng nghiệp.
- **UI Thẻ Ticket & Realtime Bus Hint (`PR #41`, `PR #42`):**
  - Tinh chỉnh badge người phụ trách màu cam, căn chỉnh Issue Card và đăng ký channel bus hint phục vụ realtime.

### 🔹 Backend Odoo 17 & 19 (`v_mobile`, GitLab `17.0` `431e8a6` & `19.0` `d73810c`):
- Đồng bộ đầy đủ endpoint `/api/v1/mobile/ticket/<id>/delete`, ưu tiên SQL `zalo_personal`, và kiểm tra `last_poll` TTL 5 phút cho trạng thái online trên cả Odoo 17 và Odoo 19.
