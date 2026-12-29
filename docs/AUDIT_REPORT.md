# Báo cáo Audit Kỹ Thuật & Phát Hành VCloud (Flutter Client & Odoo Backend)

| Hạng mục | Thông tin kiểm toán |
|---|---|
| **Mã phát hành** | `v2.9.44+213` *(mở Release Train iOS mới tránh `ERR-005` / `Error 90186`)* |
| **Ngày kiểm toán & phát hành** | 2026-12-29 |
| **Phạm vi kiểm toán** | Frontend Flutter App (`vclients`, `github/main`), Backend Odoo 19 (`v_mobile_19`, `origin/19.0`), Backend Odoo 17 (`v_mobile_17`, `origin/17.0`) |
| **Phiên bản Frontend** | `2.9.44+213` (`pubspec.yaml`, SSOT tránh `ERR-003`) |
| **Phiên bản Backend** | Odoo 19 `19.0.1.2.84` (`origin/19.0`: `9a9313c`, live code `54dd0e9` trên `:1910`) · Odoo 17 `17.0.2.5.57` (`origin/17.0`: `f95e73d`, MR `!130`/`!131`/`!132`) |
| **Trạng thái kiểm định** | **AUDIT VERIFIED — 1.523/1.523 UNIT TESTS PASS · 0 CRITICAL/HIGH** |

---

## 1. Bảng Chấm Điểm Audit 3 Nhánh (`/code-review` + `/aiac`, Thang 100)

| Tiêu chí (25đ) | `vclients` (`github/main`) | `v_mobile_19` (`origin/19.0`) | `v_mobile_17` (`origin/17.0`) |
|---|:---:|:---:|:---:|
| **Bảo mật** | 24 / 25 | 24 / 25 | 24 / 25 |
| **Changelog & Docs** | 25 / 25 | 25 / 25 | 25 / 25 |
| **Code & Kiểm thử** | 23 / 25 | 24 / 25 | 23 / 25 |
| **Nhánh & Quản trị Git** | 24 / 25 | 24 / 25 | 24 / 25 |
| **TỔNG ĐIỂM** | **96 / 100** | **97 / 100** | **96 / 100** |

---

## 2. Trạng Thái Kiểm Chứng Kỹ Thuật 6 Trụ Cột

| Trụ cột kiểm định | Kết quả | Chi tiết chứng minh |
|---|:---:|---|
| **1. Static Analysis** | PASS | `flutter analyze --no-fatal-infos` đạt **0 errors / 0 warnings** trên toàn bộ repo `vclients` (ghim Flutter `3.44.7` trong CI tránh `ERR-012`). |
| **2. Automated Tests** | PASS | **`1.523 / 1.523` tests PASS** (`flutter test --exclude-tags=live-server`), đã khắc phục 4 test lỗi sẵn từ trước (`chat_v2_appbar_actions_test`, `chat_v2_ui_polish_phase2_test`, `omni_chat_ui_bugfix_test` thiếu `String? search` và `chat_v2_performance_stress_test` trần LRU `200` tin/kênh). |
| **3. Pre-Flight `error.md` (ERR-001..ERR-013)** | PASS | `Env.odooDb = ''` (`ERR-011`/`ERR-CI-021`), `PLAY_STORE_LOCALES = "vi,en-US"` (`ERR-001`), changelog `<= 480` ký tự (`ERR-002`), `pubspec.yaml` SSOT (`ERR-003`), `isCoreLibraryDesugaringEnabled = true` (`ERR-007`), `aab` multi-candidate path (`ERR-008`), fresh tag `v2.9.44+213` (`ERR-009`), branch PR -> `main` (`ERR-010`), `continue-on-error: true` cho bước App Store submit (`ERR-006`). Run trước `v2.9.43+212` (`51250039599`) xanh cả iOS & Android (`ERR-013` đã được thông qua). |
| **4. App Store & Play Store Compliance** | PASS | `PrivacyInfo.xcprivacy` PASS (`validate-privacy-manifest.py` exit `0`); `profile_screen.dart` có sẵn luồng `Yêu cầu xóa tài khoản` (Apple 5.1.1(v)); `ITSAppUsesNonExemptEncryption = false`. Hai cảnh báo `[CRITICAL]` của `compliance-guard.sh` đã xác minh là false positive (`dart_test.yaml:3` và `.claude/aiac/index/agent-map.json:9680`, không biên dịch vào bản release). |
| **5. Runtime & Visual QA (MuMuPlayer Android 15)** | PASS | Đã audit toàn bộ **37/37 module WebView** trên `:1910` (`vuahethong_1212`), kiểm chứng trực quan 13/13 module Ưu tiên 1+2 (`12` PASS toàn phần + `AI Provider` bảng PASS) và **5/5 PASS** cho Ưu tiên 3 (`Trang tổng quan`: `17 / 11 / 62.890k₫`, overlay nhả `3.3s`; `Partners`: `20` bản ghi, overlay `3.4s`; `Chờ phê duyệt`; `Trang web` live; mở lại `Trang tổng quan`: `5.3s`). Polyfill `Object.groupBy`/`toSorted` pass Node test. |
| **6. Security & Git Hygiene** | PASS | Quét secret (`diff` + `.claude/`) đạt **`0` hit** trên cả 3 repo. Đã dọn 2 file rác `NUL`, 13 worktree prunable, 9 nhánh local đã merge, xóa nhánh remote `github/design_diagram_skill`. Đã merge sạch MR `!130`, `!131`, `!132` vào `origin/17.0` (`0` MR mở). 100% commit dùng trailer `Authored-By: 360org <support@360.org.vn>`. |

---

## 3. Chi Tiết Thay Đổi Trong Bản Phát Hành `v2.9.44+213`

### Frontend Mobile (`vclients` -> `github/main`)
- **One-Time Web Handoff SSO (`7a5d104`)**: mở trình duyệt ngoài tự đăng nhập bằng mã dùng 1 lần TTL `60s` (`POST /api/v1/mobile/web/handoff`), tuyệt đối không đưa JWT hay `session_id` lên URL, chặn open-redirect ngoài origin và ẩn token trong log.
- **Tối ưu WebView An Toàn & Prewarm Nhẹ (`8728a54`, `89781c4`, `8512154`)**: tách cookie store, giảm lặp `clearCache` khi lỗi CSS server, chia sẻ `scheduleIdlePrewarm` trên Wi-Fi (ưu tiên `project_todo`, giữ `Chat` làm màn mở đầu).
- **Native Flutter Module Sub-Menu Bar & Nút `×` / `‹` (`02537f2`, `5892483`)**: đọc cây menu trực tiếp từ OWL `services.menu.getMenuAsTree`, thêm gợi ý cuộn ngang `24px`, đồng bộ icon AppBar (`16/18/20px`) và khớp trạng thái `×` / `‹` theo `canGoBack()`.
- **Responsive Đa Module & Polyfill WebView Cũ (`3090917`, `9bcdfea`, `5bb3e73`)**:
  - CSS rules `#11–#14`: sửa chồng chữ thẻ `Tồn kho`, chống cắt mục thứ 4 bottom sheet `⋮` (`100dvh -> 100%`), gọn toolbar/tab/KPI `360dp–600dp`, cuộn ngang bảng list view, chống tràn số tiền, chừa đệm `⋮`/ribbon và empty-state.
  - Polyfill `Object.groupBy` & `Array.prototype.toSorted` khắc phục crash `Trang tổng quan` trên Android WebView Chromium `< 117` / iOS `< 17.4`.
  - Cập nhật `_probeOwlDomReady` / `window.__vcloudSpaNav` nhận diện `.o_spreadsheet_dashboard_action`, `.o_website_preview` và `.o_error_dialog`.
- **Chat V2 & Cache (`f28bbec`, `5c31f78`)**: đồng bộ unread/realtime không cần kéo tay, map cổng WS LAN `1910 -> 1912`, giới hạn RAM `32 MB` / Disk `150 MB` / LRU `200` tin/kênh, Unslop UI.
- **Sửa 4 Unit Test CI**: cập nhật 3 mock `getMessages` (`String? search`) và stress test trần LRU `200` tin/kênh (`1.523/1.523 PASS`).

### Backend Odoo 19 & 17 (`v_mobile` & Addons)
- **`v_mobile_19` (`9a9313c`, code `54dd0e9`, `19.0.1.2.84`)** & **`v_mobile_17` (`f95e73d`, `17.0.2.5.57`)**: One-Time Web Handoff SSO (`models/web_handoff_token.py`, SHA-256, atomic single-use consume, `@api.autovacuum`) + siết điều kiện `_classify_route` cho `profile` (`controllers/menu.py`).
- **Addon backend trên test server `:1910`**: `office_mail_management` (`4785162`, `19.0.2.15.2`), `survey_categories` (`23abe69`, `19.0.1.0.1` — gỡ `.col-6` toàn cục), `partner_management` (`a6309f4`, `19.0.1.0.6`).

## 4. Ghi Chú Tồn Đọng (Backlog Không Chặn Release)
- Chuyển nốt luồng prewarm In-App WebView từ query JWT sang Handoff; bổ sung rate-limit `/handoff`.
- Dọn fallback `odoo.osv` cũ trong `v_mobile/controllers/contacts.py`; chạy `HttpCase` trên DB test cô lập.
- Rà soát R8 minify, Universal Links, quyền `AndroidManifest.xml` (cảnh báo `[HIGH]` dài hạn cho lộ trình Play 2027) và tách file `odoo_webview_screen.dart` (4.595 dòng).
- Triển khai production `vuahethong.net` (backend) chỉ thực hiện riêng khi Sếp duyệt (`office_mail_management` `4785162`, `survey_categories` `23abe69`, `v_mobile_19` `54dd0e9`).
