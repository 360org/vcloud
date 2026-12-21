# ERD — Chức năng Chat, Livechat, Voice Call & Push Notification (14 bảng)

> Tài liệu nguồn Markdown đi kèm bản vẽ HTML [`erd_chat.html`](erd_chat.html) và ảnh [`erd_chat.png`](erd_chat.png).

## Nguồn đối chiếu từ code
- Backend controller: `v_mobile_17/controllers/chat.py`, `v_mobile_17/controllers/livechat.py`
- Backend models:
  - `v_mobile_17/models/discuss_channel_member.py`
  - `v_mobile_17/models/call_session.py`
  - `v_mobile_17/models/device.py`
  - `v_mobile_17/models/notification.py`
- Frontend models: `vclients/lib/features/chat_v2/data/models/chat_v2_channel.dart`, `chat_v2_message.dart`, `vclients/lib/features/chat_v2/domain/models/chat_v2_poll_model.dart`

## Sơ đồ ERD (Mermaid)

```mermaid
erDiagram
    res_users {
        int id PK
        string login
        string name
        int partner_id FK "res.partner"
    }

    res_partner {
        int id PK
        string name
        string email
        string im_status "online|away|offline"
    }

    bus_presence {
        int user_id FK "res.users"
        string status "online|away|offline"
        datetime last_poll "UTC"
        datetime last_presence "UTC"
    }

    im_livechat_channel {
        int id PK
        string name "kenh livechat nguon"
    }

    discuss_channel {
        int id PK
        string name
        string channel_type "chat|group|channel|livechat"
        int livechat_channel_id FK "im_livechat.channel (neu livechat)"
        boolean livechat_active "optional"
        string livechat_status "optional"
        datetime livechat_end_dt "optional"
    }

    discuss_channel_member {
        int id PK
        int channel_id FK "discuss.channel"
        int partner_id FK "res.partner"
        string custom_channel_name "biet danh trong kenh"
        boolean is_pinned "optional"
        datetime last_interest_dt "optional"
    }

    discuss_channel_rtc_session {
        int id PK
        int channel_id FK "discuss.channel"
        int channel_member_id FK "discuss.channel.member"
    }

    mail_message {
        int id PK
        string model "discuss.channel"
        int res_id "channel_id"
        int author_id FK "res.partner"
        int parent_id FK "reply message"
        string message_type
        text body "chua ca POLL_DATA JSON"
        boolean is_internal "loc user portal"
        datetime date
    }

    mail_message_reaction {
        int id PK
        int message_id FK "mail.message"
        int partner_id FK "res.partner"
        string content "emoji"
    }

    mail_notification {
        int id PK
        int mail_message_id FK "mail.message"
        int res_partner_id FK "res.partner"
        string notification_status
    }

    ir_attachment {
        int id PK
        string name
        string mimetype
        int file_size
        string res_model "mail.message | discuss.channel"
        int res_id
        string access_token
    }

    mobile_api_call_session {
        int id PK
        int channel_id FK "discuss.channel"
        int caller_id FK "res.users"
        int receiver_id FK "res.users"
        string state "ringing|connecting|connected|ended|rejected|missed|cancelled"
        int duration "giay"
        datetime started_at
        datetime ended_at
    }

    mobile_api_device {
        int id PK
        int user_id FK "res.users"
        int partner_id FK "res.partner"
        string device_token UK "FCM token"
        string provider "firebase"
        string platform "android|ios|web|unknown"
        boolean active
        datetime last_seen_at
    }

    mobile_api_notification {
        int id PK
        int recipient_user_id FK "res.users"
        int recipient_partner_id FK "res.partner"
        int device_id FK "mobile.api.device"
        string event_type "chat | incoming_call ..."
        string title
        text body
        string status "pending|sending|sent|failed"
        string idempotency_key
        int retry_count
        datetime next_retry_at
        datetime sent_at
    }

    res_users }o--|| res_partner : "partner_id"
    res_users ||--o| bus_presence : "presence"
    res_users ||--o{ mobile_api_call_session : "caller_id"
    res_users ||--o{ mobile_api_call_session : "receiver_id"
    res_users ||--o{ mobile_api_device : "thiet bi"
    res_users ||--o{ mobile_api_notification : "recipient_user_id"

    res_partner ||--o{ mobile_api_device : "partner_id"
    res_partner ||--o{ mobile_api_notification : "recipient_partner_id"
    mobile_api_device ||--o{ mobile_api_notification : "device_id"

    im_livechat_channel ||--o{ discuss_channel : "tao phien livechat"

    discuss_channel ||--o{ discuss_channel_member : "thanh vien"
    res_partner ||--o{ discuss_channel_member : "tham gia"

    discuss_channel ||--o{ discuss_channel_rtc_session : "phien RTC"
    discuss_channel_member ||--o{ discuss_channel_rtc_session : "rtc_session_ids"

    discuss_channel ||--o{ mobile_api_call_session : "log cuoc goi 1-1"

    discuss_channel ||--o{ mail_message : "model=discuss.channel, res_id"
    res_partner ||--o{ mail_message : "author_id"
    mail_message ||--o{ mail_message : "parent_id (reply)"

    mail_message ||--o{ mail_message_reaction : "cam xuc"
    res_partner ||--o{ mail_message_reaction : "tha emoji"

    mail_message ||--o{ mail_notification : "trang thai gui"
    res_partner ||--o{ mail_notification : "nguoi nhan"

    mail_message ||--o{ ir_attachment : "dinh kem (res_model, res_id)"
```

## Ghi chú kỹ thuật
- **Poll (bình chọn)** không có bảng riêng trong DB Odoo — dữ liệu được nhúng trực tiếp dạng `POLL_DATA:` trong `mail_message.body`.
- **`bus_presence`** được cập nhật qua Raw SQL debounce 60 giây trong `_touch_presence()` (`chat.py:465-491`).
- **`mobile_api_notification`** dùng Idempotency Key + Retry (`retry_count`, `next_retry_at`) để đẩy push tin nhắn và cuộc gọi đến qua `mobile_api_device`.
- **`discuss_channel`** hỗ trợ các trường tùy chọn Livechat (`livechat_active`, `livechat_status`, `livechat_end_dt`) và **`discuss_channel_member`** hỗ trợ `is_pinned`, `last_interest_dt`.
- Các bảng nghiệp vụ tạo từ Chat (`helpdesk.ticket`, `helpdesk.team`, `project.task`, `project.project`, `crm.lead`) được tách riêng khỏi sơ đồ lõi này.
