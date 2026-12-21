# ERD — Chức năng Tôi / Profile & Xác thực (Odoo 17 / 19)

> Tài liệu nguồn Markdown đi kèm bản vẽ HTML [`erd_profile.html`](erd_profile.html) và ảnh [`erd_profile.png`](erd_profile.png).

## Nguồn đối chiếu từ code
- Backend controller: `v_mobile_17/controllers/auth.py` & `v_mobile_19/controllers/auth.py` (`lookup_db`, `login`, `signup`, `me`, `refresh`, `logout`, `mobile_avatar`, `mobile_web_auth`, `reset_password`, `totp_verify`, `oauth_sign_in`).
- Backend models: `v_mobile_19/models/refresh_token.py`, `v_mobile_19/models/device.py`.
- Frontend model: `vclients/lib/shared/models/profile.dart`.

## Sơ đồ ERD (Mermaid)

```mermaid
erDiagram
    res_company {
        int id PK
        string name
        int partner_id FK "res.partner"
    }

    res_partner {
        int id PK
        string name
        string email
        string phone
        string tz "timezone"
        string im_status "online|away|offline"
    }

    res_users {
        int id PK
        string login
        string name
        string email
        string tz "timezone"
        boolean share "true = portal"
        int partner_id FK "res.partner"
        int company_id FK "res.company"
    }

    res_users_settings {
        int id PK
        int user_id FK "res.users (1-1)"
    }

    hr_employee {
        int id PK
        string name
        string work_email
        int user_id FK "res.users"
        int company_id FK "res.company"
    }

    mobile_api_refresh_token {
        int id PK
        int user_id FK "res.users"
        string token_hash "SHA-256 hex (khong luu raw)"
        datetime expires_at "UTC (+30 ngay)"
        datetime revoked_at "set khi logout/rotate"
        string user_agent
        string ip_address
        datetime created_at
    }

    mobile_api_device {
        int id PK
        int user_id FK "res.users"
        int partner_id FK "res.partner"
        string device_token UK "FCM token"
        string provider "firebase"
        string platform "android|ios|web|unknown"
        string app_version
        boolean active
        datetime last_seen_at
    }

    auth_oauth_provider {
        int id PK
        string name "Google / Apple / OAuth"
        boolean enabled
    }

    databases_user {
        int id PK
        string login "email dinh tuyen Master Hub"
        string db_name "tenant database"
    }

    res_company ||--o{ res_users : "cong ty"
    res_company ||--o{ hr_employee : "nhan su"
    res_company }o--|| res_partner : "partner cong ty"

    res_users }o--|| res_partner : "thong tin ca nhan"
    res_users ||--o| res_users_settings : "cau hinh ca nhan"
    res_users ||--o| hr_employee : "ho so nhan vien"
    res_users ||--o{ mobile_api_refresh_token : "phien dang nhap"
    res_users ||--o{ mobile_api_device : "thiet bi nhan push"
    res_partner ||--o{ mobile_api_device : "partner_id"

    auth_oauth_provider ||..o{ res_users : "OAuth sign-in"
    databases_user ||..o{ res_users : "dinh tuyen da DB"
```

## Ghi chú kỹ thuật
- **JWT + Refresh Token**: Access token stateless (TTL 7 ngày); Refresh token lưu **SHA-256 hash** (`mobile_api_refresh_token`, TTL 30 ngày, hỗ trợ rotation & revoke khi logout).
- **Ràng buộc**: `CHECK(expires_at IS NULL OR expires_at > created_at)` trên `mobile_api_refresh_token`; `UNIQUE(device_token)` trên `mobile_api_device`.
- **Phân quyền**: `res.users.share = true` được map về role `portal` / `customer` trên Flutter (`Profile.isPortal`).
