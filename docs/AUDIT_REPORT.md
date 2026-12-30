# Báo cáo Audit Kỹ Thuật Level 4 & Khắc Phục An Toàn (Zero-Regression)

| Hạng mục | Thông tin kiểm toán |
|---|---|
| **Mã phát hành** | `v2.9.45+214` (chưa cắt tag — nhánh vá `fix/audit-lv4-security-ux`) |
| **Ngày cập nhật** | 2026-12-30 |
| **Phạm vi kiểm toán** | Frontend Flutter (`vclients`, `fix/audit-lv4-security-ux`), Backend Odoo 19 (`v_mobile_19`, `fix/19-audit-lv4-p0-p1`), Backend Odoo 17 (`v_mobile_17`, `fix/17-audit-lv4-p0-p1`) |
| **Phiên bản Frontend** | `2.9.45+214` (`pubspec.yaml` SSOT) |
| **Phiên bản Backend** | Odoo 19 `19.0.1.2.85` · Odoo 17 `17.0.2.5.58` |
| **Trạng thái kiểm định** | **NHÓM A ĐÃ VÁ & XÁC MINH — `1.536/1.536` TESTS PASS · `0` P0/P1 MỚI** |

---

## 1. Kết Quả Vá Nhóm A (An Toàn, Diff Gọn, Zero-Regression)

### Backend Odoo (`v_mobile_19` & `v_mobile_17`)
- **A1 — `[P0]` Khóa Auth Bypass `oauth_sign_in`** (`controllers/auth.py`): gỡ bỏ hoàn toàn nhánh tin thẳng `body["email"]` và decode JWT chưa verify chữ ký; thêm `_verify_google_oauth_token()` xác minh token thật qua Google `tokeninfo` (`timeout=5`, bắt buộc `email_verified=true`).
- **A2 — `[P0]` Vá IDOR Attachment** (`controllers/ticket.py`): trong `ticket_add_message`, kiểm tra quyền sở hữu attachment (`create_uid == uid` hoặc đã gắn đúng `(target_model, ticket_id)`), chặn `403 forbidden_attachment` nếu client gửi ID trái phép.
- **A3 — `[P1]` Sửa Crash HTTP 500 `is_portal_uid`** (`controllers/chat.py`): sửa `is_portal_uid(request.env, uid)` → `is_portal_uid(uid)` (hết lỗi `TypeError` khi tìm kiếm trong kênh) và bổ sung lọc `("is_internal", "!=", True)` ở nhánh không `search` cho Portal user.
- **A4 — `[P1]` Rate-limit `/auth/login` trên `17.0`** (`v_mobile_17/controllers/auth.py`): port `_is_ip_rate_limited`, `_record_failed_login`, `_clear_failed_logins` (5 lần sai/phút/IP) và bỏ đọc thẳng `X-Forwarded-For` trong `_get_client_ip()`.
- **A5 — `[P1]` Rate-limit `/api/v1/mobile/web/handoff`** (`controllers/auth.py` cả 2 nhánh): thêm `_is_handoff_rate_limited(uid)` (`20 req/phút/uid`, thread-safe `Lock`).
- **A10 — `[Parity]`** Port `test_12_ticket_summary_counts_and_validation` sang `v_mobile_17/tests/test_ticket.py`.

### Frontend Flutter (`vclients`)
- **A6 — `[HIGH]` Chặn rò JWT ra domain thứ 3**: siết `_isSameOriginOrRelativeUrl` (`odoo_api_client.dart`) so khớp đủ `scheme + host + port`; kiểm tra same-origin trước khi nối `?access_token=` vào `avatar_url` (`auth_repository.dart`).
- **A7 — `[HIGH/MED]` Ticket UX & State**: bọc `await` + `try/catch` cho `onDismissed` (`ticket_list_screen.dart`), giữ nguyên `search` khi bấm `"Áp dụng"` filter sheet, invalidate `ticketSummaryProvider` trong `assignUser`, `resetTicketState` và `global_state_reset_service.dart`.
- **A8 — `[MED]` Chống leak controller**: bọc `try/finally { controller.dispose(); }` cho dialog trong `activity_center_screen.dart` và `profile_screen.dart`.
- **A9 — `[TEST FIX]`** Bổ sung thứ tự chèn ổn định (`_insertSeq`) cho `ChatV2MessageLocalCache` (`chat_v2_messages_controller.dart`) khi 2 tin nhắn trùng `createdAt`, khắc phục triệt để test flaky `chat_v2_performance_stress_test.dart:67`.

---

## 2. Bằng Chứng Kiểm Chứng Thực Tế

| Hạng mục | Kết quả | Chi tiết |
|---|:---:|---|
| `py_compile` (`19.0` & `17.0`) | **PASS** | `7/7` file Python đã sửa compile sạch. |
| Static security/parity check (`19.0` & `17.0`) | **PASS** | `9/9` kiểm tra A1–A5 & A10 PASS trên cả 2 nhánh. |
| `flutter analyze --no-fatal-infos` | **PASS** | Exit `0` (`0` errors, `0` warnings; `179` info deprecation `material.dart` Flutter `3.47+`). |
| `flutter test --exclude-tags=live-server` | **PASS** | **`1.536 / 1.536` PASS** (`45s`, bao gồm `chat_v2_performance_stress_test.dart` và `ticket_list_polish_test.dart`). |

---

## 3. Tồn Đọng Đã Phân Loại Chủ Động (Chưa Sửa Để Tránh Regression)

- **Đợt 2 (Nhóm B — cần test E2E kỹ)**: chuyển nốt prewarm In-App WebView sang One-Time Handoff; lọc `is_internal` attachment trong `ticket_detail`, `send_contact` chặn Portal, `ticket_activity_done` check ownership; hash key `local_attachment_cache.dart` + chuyển cache sang `ApplicationSupportDirectory`; giảm timeout FCM về `5s` + async `register_device`; tối ưu `mail_thread.py`.
- **Giữ nguyên (Nhóm C — rủi ro cao nếu sửa vội)**: `v_mobile_17/controllers/web_frame.py` (phục vụ iframe/WebView Odoo 17), chuyển `chat_v2_channels` sang SQLite/Drift, sửa hàng loạt `127`/`119` khối `except: pass`, viết lại HTTP 206 streaming toàn phần, sửa 179 `info` deprecation Flutter 3.47+, merge `fix/17-zalo-avatar-webview-sso` khi chưa có server 17 test, bỏ lưu password trong `biometric_service.dart`.
