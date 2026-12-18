# Báo cáo Audit Kỹ Thuật & Phát Hành VCloud (Flutter Client & Odoo Backend)

| Hạng mục | Thông tin kiểm toán |
|---|---|
| **Mã phát hành** | `v2.9.41+209` |
| **Ngày kiểm toán & phát hành** | 2026-12-18 |
| **Phạm vi kiểm toán** | Frontend Flutter App (`vclients`), Backend Odoo 17 (`v_mobile_17`) & Odoo 19 (`v_mobile_19`) |
| **Phiên bản Frontend** | `v2.9.41+209` (`pubspec.yaml`) |
| **Phiên bản Backend Odoo 17 / 19** | `17.0` (`748bdf4`, MR `!125`) / `19.0` (`faa8d2c`, MR `!126`) |
| **Trạng thái kiểm định** | 🟢 **PRE-RELEASE AUDIT VERIFIED — 1.468/1.468 CI TESTS PASS** |

---

## 1. Trạng Thái Kiểm Chứng Kỹ Thuật 5 Trụ Cột (5-Pillar Verification)

| Trụ cột kiểm định | Kết quả | Chi tiết chứng minh |
|---|:---:|---|
| **1. Static Analysis (Phân tích tĩnh)** | ✅ PASS | `flutter analyze --no-fatal-infos` đạt **0 errors / 0 warnings** trên toàn bộ repo `vclients`. |
| **2. Automated Unit / Widget Tests** | ✅ PASS | **`1.468 / 1.468` tests PASS** (`flutter test --exclude-tags=live-server`), bao gồm toàn bộ test mới cho Camera hợp nhất, bảng đính kèm 3×2, đồng bộ xóa tin (`BUG-31`), avatar full-res (`BUG-30`) và Unslop UI. |
| **3. Runtime Verification (Android Emulator `VCloud_API34`)** | ✅ PASS | Kiểm chứng trực tiếp trên server Odoo 19 (`192.168.1.100:1910`, DB `vuahethong_1212`): Home header/status bar sắc nét, bảng đính kèm 3×2 cân đối, Camera live chụp ảnh & quay video `00:06` phát lại mượt, 0 `RenderFlex overflowed` / `EXCEPTION CAUGHT`. |
| **4. Null Safety & Lifecycle Guard** | ✅ PASS | `ChatV2CameraScreen` hủy sạch `Timer` & `CameraController` trong `dispose()` và `didChangeAppLifecycleState`; bảo toàn cache tin Push & pinned channel khi xóa/gỡ tin nhắn. |
| **5. Security & Export Compliance** | ✅ PASS | `ITSAppUsesNonExemptEncryption = false` trong `ios/Runner/Info.plist`; quyền `CAMERA` & `RECORD_AUDIO` khai báo đầy đủ; không rò rỉ secret; git commit trailer chuẩn `Authored-By: 360org <support@360.org.vn>`. |

---

## 2. Chi Tiết Thay Đổi Trong Bản Phát Hành v2.9.41+209

### 🔹 Frontend Mobile (`vclients`):
- **Camera hợp nhất kiểu Messenger / Zalo (`ChatV2CameraScreen`)**: Chạm nút chụp để chụp ảnh, nhấn giữ để quay video tối đa 60s kèm vòng tiến độ đỏ, flash, đổi camera trước/sau và màn xem trước trước khi gửi.
- **Bảng đính kèm 3×2 gọn gàng (`ChatV2InputBar`)**: Gộp `Máy ảnh` + `Video` thành 1 nút `Máy ảnh`, chia 2 nhóm *Phương tiện & tệp* và *Tiện ích*.
- **Đồng bộ xóa/gỡ tin nhắn (`ChatV2ChannelLocalCache`, `ChatV2MessagesNotifier`)**: Khắc phục lỗi preview danh sách giữ lại tin đã xóa, hiển thị thông báo `"Bạn đã gỡ tin nhắn"`.
- **Tinh chỉnh Unslop & sửa lỗi hiển thị**: Căn đều nút Search/Close AppBar Chat, làm sạch thẻ fallback ảnh 404, ảnh avatar độ phân giải cao `image_1024` + `FilterQuality.high`, sửa tương phản Status bar & bố cục Header Home, dịch badge `99+` ở Bottom Bar không che icon Chat.
- **Ổn định Home & Thông báo quyền (`PR #30`)**: Giữ ổn định nút `Check out` khi pull-to-refresh Home (`await` `.future`), đổi thông báo tắt quyền sang toast thân thiện `"Thông báo đang bị tắt"`.
- **Phân quyền Admin gỡ tin nhắn (`PR #35`)**: Bổ sung `AuthUser.isAdmin` (loại trừ Portal) và nút `Gỡ tin nhắn (Admin)` cho `base.group_system` / Leader trong `ChatV2DetailScreen` (`BUG-32`, 57/57 tests `chat_v2` PASS).

### 🔹 Backend Odoo 17 & 19 (`v_mobile_17` & `v_mobile_19`):
- Hợp nhất MR `!124` (`be952df`): Ưu tiên `zalo_personal` trong bộ lọc SQL để kênh Zalo cá nhân có dấu `·` giữ đúng tab Zalo.
- Hợp nhất MR `!125` (`17.0` `748bdf4`) & MR `!126` (`19.0` `faa8d2c`): Trả kèm `"is_admin": bool(not is_portal_user and User.has_group("base.group_system"))` trong `/api/v1/auth/me` & `/api/v1/mobile/user/profile`.
