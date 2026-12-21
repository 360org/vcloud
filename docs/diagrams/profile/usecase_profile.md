# Đặc tả Use Case — Phân hệ Tôi / Profile & Xác thực (Odoo 17 / 19)

> Đi kèm: [`usecase_diagram_profile.png`](usecase_diagram_profile.png) | [`erd_profile.png`](erd_profile.png) | [`sequence_profile.png`](sequence_profile.png)

## 1. Danh sách Actor
- **Người dùng (Internal / Portal)**: đăng nhập, xem/chỉnh hồ sơ cá nhân, đổi giao diện, làm mới phiên và đăng xuất.
- **Master Hub (`databases.user`)**: định tuyến đa database tenant từ email đăng nhập.
- **Odoo 17 / 19 Backend (`AuthController`)**: cấp/thu hồi JWT & Refresh Token (`mobile.api.refresh_token`), phục vụ avatar và discovery/capabilities.

## 2. Tổng hợp 6 Use Case (khớp `auth.py` & `lib/features/profile/`)

| Mã UC | Tên Use Case | Methods / Endpoints (`auth.py`) |
| :--- | :--- | :--- |
| **UC-PF-01** | Định tuyến DB & Đăng nhập (Password / OAuth / 2FA TOTP) | `lookup_db`, `login`, `oauth_sign_in`, `totp_verify` |
| **UC-PF-02** | Đăng ký & Quên mật khẩu | `signup`, `reset_password` |
| **UC-PF-03** | Xem hồ sơ cá nhân & Avatar | `me`, `mobile_avatar` (`Profile`) |
| **UC-PF-04** | Khám phá tính năng & SSO WebView | `discovery`, `capabilities`, `mobile_ping`, `mobile_web_auth` |
| **UC-PF-05** | Làm mới phiên đăng nhập (Token Rotation) | `refresh` (`mobile.api.refresh_token`) |
| **UC-PF-06** | Đăng xuất & thu hồi phiên / thiết bị | `logout`, `mobile.api.device` |
