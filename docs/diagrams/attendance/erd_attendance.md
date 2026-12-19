# ERD — Chức năng Chấm công (Attendance)

> Tài liệu nguồn Markdown đi kèm bản vẽ HTML: [`erd_attendance.html`](erd_attendance.html).

## Nguồn đối chiếu từ code
- Backend controller: `v_mobile_17/controllers/attendance.py`
- Backend device model: `v_mobile_17/models/device.py`
- Frontend model: `vclients/lib/shared/models/attendance.dart`

## Sơ đồ ERD (Mermaid)

```mermaid
erDiagram
    res_company {
        int id PK
        string name
        int partner_id FK "res.partner (timezone cong ty)"
        int resource_calendar_id FK "lich lam viec mac dinh"
    }

    res_partner {
        int id PK
        string name
        string tz "timezone fallback"
    }

    res_users {
        int id PK
        string login
        string name
        string email
        string tz "timezone nhan vien"
        int partner_id FK
        int company_id FK
    }

    hr_employee {
        int id PK
        string name
        string work_email
        int user_id FK "res.users"
        int work_contact_id FK "res.partner"
        int company_id FK "res.company"
        int resource_calendar_id FK "ca lam viec rieng"
    }

    hr_attendance {
        int id PK
        int employee_id FK "hr.employee"
        datetime check_in "UTC"
        datetime check_out "UTC (NULL = dang mo ca)"
        float worked_hours "computed"
        float in_latitude "optional"
        float in_longitude "optional"
        float out_latitude "optional"
        float out_longitude "optional"
    }

    resource_calendar {
        int id PK
        string name "ten lich lam viec"
    }

    resource_calendar_attendance {
        int id PK
        int calendar_id FK "resource.calendar"
        string dayofweek "0=T2 .. 6=CN"
        string day_period "morning | afternoon"
        float hour_from "gio bat dau ca"
        float hour_to "gio ket thuc ca"
    }

    mobile_api_device {
        int id PK
        int user_id FK "res.users"
        int partner_id FK "res.partner"
        string device_token UK "FCM token"
        string provider "firebase"
        string platform "android|ios|web|unknown"
        string device_name
        string installation_id
        string app_version
        boolean active
        datetime last_seen_at
        int failure_count
        string last_error
    }

    res_company ||--o{ res_users : "thuoc cong ty"
    res_company ||--o{ hr_employee : "quan ly"
    res_company }o--|| res_partner : "partner cong ty"
    res_company }o--o| resource_calendar : "lich mac dinh"

    res_users }o--|| res_partner : "lien he"
    res_users ||--o| hr_employee : "map nhan su"
    res_users ||--o{ mobile_api_device : "nhan push nhac ca"

    res_partner ||--o{ mobile_api_device : "partner_id"
    res_partner ||--o{ hr_employee : "work_contact_id"

    hr_employee ||--o{ hr_attendance : "ghi nhan cham cong"
    hr_employee }o--o| resource_calendar : "lich lam viec"

    resource_calendar ||--o{ resource_calendar_attendance : "chi tiet ca (sang/chieu)"
```

## Ghi chú kỹ thuật
- Các bản ghi `hr.attendance` lưu `check_in`/`check_out` theo **UTC**; timezone ưu tiên lấy từ `res.users.tz` → `res.company.partner_id.tz` → fallback `Asia/Ho_Chi_Minh`.
- `in_latitude`, `in_longitude`, `out_latitude`, `out_longitude` được ghi nhận nếu trường tồn tại trên model `hr.attendance` (`_fields`).
- Bản ghi `hr.attendance` có `check_out IS NULL` biểu thị phiên chấm công đang mở (nếu `check_in` thuộc ngày trước sẽ được đánh dấu `is_stale_open`).
- `mobile.api.device` có ràng buộc `UNIQUE(device_token)` để tránh trùng token FCM.
