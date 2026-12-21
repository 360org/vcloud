# Sequence Diagram — Luồng Tôi / Profile & Xác thực (Odoo 17 / 19)

> Đi kèm [`sequence_profile.html`](sequence_profile.html) và [`sequence_profile.png`](sequence_profile.png).

## Nguồn đối chiếu
- `v_mobile_17/controllers/auth.py` & `v_mobile_19/controllers/auth.py`
- `v_mobile_19/models/refresh_token.py`

```mermaid
sequenceDiagram
    autonumber
    actor User as Nguoi dung
    participant App as VMobile App (Flutter)
    participant Hub as Master Hub (databases.user)
    participant API as AuthController (Odoo 17/19)
    participant Token as mobile.api.refresh_token
    participant Dev as mobile.api.device

    Note over User,Dev: 1. Dinh tuyen Tenant & Dang nhap
    User->>App: Nhap email & mat khau
    App->>Hub: POST /lookup-db (email)
    Hub-->>App: db_name / tenant URL
    App->>API: POST /api/v1/auth/login (hoac /oauth-sign-in, /totp-verify)
    API->>Token: issue(user_id) -> luu SHA-256 hash (TTL 30 ngay)
    API-->>App: 200 OK (JWT access_token 7 ngay + raw refresh_token + profile)

    Note over User,Dev: 2. Xem thong tin ca nhan (Me) & Avatar
    App->>API: GET /api/v1/auth/me & /api/v1/mobile/avatar/...
    API-->>App: 200 OK (id, email, display_name, partner_id, role, im_status)

    Note over User,Dev: 3. Lam moi phien (Refresh Token Rotation)
    App->>API: POST /api/v1/auth/refresh (raw refresh_token)
    API->>Token: consume(token_hash) -> kiem tra chua revoke & chua het han
    API->>Token: revoke token cu + issue token moi
    API-->>App: 200 OK (access_token moi + refresh_token moi)

    Note over User,Dev: 4. Dang xuat (Logout)
    User->>App: Bam Dang xuat
    App->>API: POST /api/v1/auth/logout
    API->>Token: revoke() (set revoked_at = now)
    API->>Dev: Huy kich hoat FCM token (neu can)
    API-->>App: 200 OK (da thu hoi phien)
```
