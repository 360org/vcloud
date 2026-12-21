# Sequence Diagram — Luồng Ticket / Hỗ trợ (Odoo 17 / 19)

> Đi kèm [`sequence_ticket.html`](sequence_ticket.html) và [`sequence_ticket.png`](sequence_ticket.png).

## Nguồn đối chiếu
- `v_mobile_17/controllers/ticket.py` & `v_mobile_19/controllers/ticket.py`

```mermaid
sequenceDiagram
    autonumber
    actor User as Nhan vien / Portal
    participant App as VMobile App (Flutter)
    participant API as TicketController (Odoo 17/19)
    participant Tkt as helpdesk.ticket
    participant Msg as mail.message
    participant Act as mail.activity

    Note over User,Act: 1. Xem danh sach Ticket & metadata
    App->>API: GET /api/v1/mobile/ticket/teams, /tags & /list
    API->>Tkt: search(domain) (fallback project.task neu khong co helpdesk)
    Tkt-->>API: ticket rows
    API-->>App: 200 OK (danh sach ticket)

    Note over User,Act: 2. Xem chi tiet Ticket (Portal Isolation)
    User->>App: Mo 1 Ticket
    App->>API: GET /api/v1/mobile/ticket/<ticket_id>
    API->>Tkt: browse(ticket_id)
    alt User Portal & partner_id != user.partner_id
        API-->>App: 403 Forbidden
    else Hop le
        API->>Msg: search(model="helpdesk.ticket", res_id=ticket_id)
        API-->>App: 200 OK (ticket detail + messages)
    end

    Note over User,Act: 3. Tao / Cap nhat / Xoa Ticket
    User->>App: Tao hoac sua Ticket
    App->>API: POST /ticket/create | PUT /ticket/<id> | DELETE /ticket/<id>
    API->>Tkt: create / write / unlink
    API-->>App: 200/201 OK

    Note over User,Act: 4. Trao doi tin nhan & hoat dong (Activity)
    App->>API: POST /ticket/<id>/message
    API->>Msg: create(model="helpdesk.ticket", res_id, body, is_internal?)
    API-->>App: 201 Created
    App->>API: GET /ticket/<id>/activities & POST /activity/<id>/done
    API->>Act: search / action_done()
    API-->>App: 200 OK
```
