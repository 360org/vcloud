# ERD — Chức năng Ticket / Hỗ trợ (Odoo 17 / 19)

> Tài liệu nguồn Markdown đi kèm bản vẽ HTML [`erd_ticket.html`](erd_ticket.html) và ảnh [`erd_ticket.png`](erd_ticket.png).

## Nguồn đối chiếu từ code
- `v_mobile_17/controllers/ticket.py` & `v_mobile_19/controllers/ticket.py` (13 endpoints: `ticket_teams`, `ticket_list`, `ticket_detail`, `ticket_create`, `ticket_add_message`, `ticket_activities`, `ticket_activity_done`, `ticket_activity_types`, `ticket_assignees`, `ticket_update`, `ticket_delete`, `ticket_workflow`, `ticket_tags`).

## Sơ đồ ERD (Mermaid)

```mermaid
erDiagram
    res_users {
        int id PK
        string login
        string name
        boolean share "true = user portal"
        int partner_id FK "res.partner"
    }

    res_partner {
        int id PK
        string name
        string email
    }

    helpdesk_team {
        int id PK
        string name
    }

    helpdesk_stage {
        int id PK
        string name
        boolean fold "stage dong"
    }

    helpdesk_tag {
        int id PK
        string name
    }

    helpdesk_ticket {
        int id PK
        string name
        text description
        int team_id FK "helpdesk.team"
        int stage_id FK "helpdesk.stage"
        int partner_id FK "res.partner (Portal isolation)"
        int user_id FK "res.users (assignee)"
        string priority "0..3"
        datetime create_date
        datetime write_date
        datetime close_date
    }

    mail_message {
        int id PK
        string model "helpdesk.ticket"
        int res_id "ticket_id"
        int author_id FK "res.partner"
        text body
        boolean is_internal "an voi portal"
        datetime date
    }

    ir_attachment {
        int id PK
        string name
        string mimetype
        int file_size
        string res_model "helpdesk.ticket"
        int res_id "ticket_id"
        string access_token
    }

    mail_activity_type {
        int id PK
        string name
    }

    mail_activity {
        int id PK
        string res_model "helpdesk.ticket"
        int res_id "ticket_id"
        int activity_type_id FK "mail.activity.type"
        int user_id FK "res.users"
        date date_deadline
        string summary
    }

    res_users }o--|| res_partner : "partner_id"
    res_users ||--o{ helpdesk_ticket : "phu trach (user_id)"
    res_users ||--o{ mail_activity : "giao viec"

    res_partner ||--o{ helpdesk_ticket : "khach hang (partner_id)"
    res_partner ||--o{ mail_message : "author_id"

    helpdesk_team ||--o{ helpdesk_ticket : "nhom ho tro"
    helpdesk_stage ||--o{ helpdesk_ticket : "trang thai"
    helpdesk_ticket }o--o{ helpdesk_tag : "gan nhan (tag_ids)"

    helpdesk_ticket ||--o{ mail_message : "trao doi (model, res_id)"
    helpdesk_ticket ||--o{ ir_attachment : "dinh kem (res_model, res_id)"
    helpdesk_ticket ||--o{ mail_activity : "lich hoat dong"
    mail_activity_type ||--o{ mail_activity : "loai hoat dong"
```

## Ghi chú kỹ thuật
- **Portal Isolation**: User Portal (`share = true`) chỉ đọc được ticket có `partner_id = user.partner_id` (nếu khác trả `403 forbidden`) và ẩn `mail_message.is_internal = true`.
- **Fallback sang Project Task**: Khi DB không cài `helpdesk.ticket`, controller fallback sang `project.project`, `project.task`, `project.task.type` mà vẫn giữ nguyên REST JSON contract.
