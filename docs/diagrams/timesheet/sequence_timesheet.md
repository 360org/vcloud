# Sequence Diagram — Luồng Timesheet & Timer (Odoo 17 / 19)

> Đi kèm [`sequence_timesheet.html`](sequence_timesheet.html) và [`sequence_timesheet.png`](sequence_timesheet.png).

## Nguồn đối chiếu
- `v_mobile_17/controllers/timesheet.py` & `v_mobile_19/controllers/timesheet.py`
- `v_mobile_17/models/timesheet_timer.py`

```mermaid
sequenceDiagram
    autonumber
    actor User as Nhan vien
    participant App as VMobile App (Flutter)
    participant API as TimesheetController (Odoo 17/19)
    participant Timer as mobile.api.timesheet.timer
    participant Line as account.analytic.line

    Note over User,Line: 1. Bat dau bam gio (Timer Start)
    User->>App: Chon du an / task & bam Start
    App->>API: POST /api/v1/mobile/timesheet/timer/start
    API->>Timer: search(user_id, active=True)
    alt Co timer cu dang chay
        API->>Timer: write(active=False)
    end
    API->>Timer: create(user_id, employee_id, project_id, task_id, start_time=now, active=True)
    API-->>App: 200 OK (timer_id, start_time)

    Note over User,Line: 2. Kiem tra trang thai Timer dang chay
    App->>API: GET /api/v1/mobile/timesheet/timer/status
    API->>Timer: search(user_id, active=True, limit=1)
    API-->>App: 200 OK (active, timer_id, project_id, task_id, elapsed_seconds)

    Note over User,Line: 3. Dung bam gio & luu cong (Timer Stop)
    User->>App: Bam Stop Timer
    App->>API: POST /api/v1/mobile/timesheet/timer/stop
    API->>Timer: write(active=False)
    API->>Line: create(name, project_id, task_id, unit_amount, user_id, employee_id, date, account_id?)
    API-->>App: 200 OK (line_id, unit_amount)

    Note over User,Line: 4. Ghi cong thu cong (Log Time)
    User->>App: Nhap mo ta, so gio & luu
    App->>API: POST /api/v1/mobile/timesheet/log
    API->>API: _get_employee(uid, target_company_id)
    API->>Line: create(vals) (ke thua account_id tu project neu co)
    API-->>App: 201 Created (id, unit_amount)

    Note over User,Line: 5. Xem danh sach / tong hop / xoa dong cong
    App->>API: GET /api/v1/mobile/timesheet/list & /summary
    API->>Line: search / _read_group(unit_amount)
    API-->>App: 200 OK (entries, total_hours)
    opt Xoa dong cong thuoc quyen so huu
        App->>API: DELETE /api/v1/mobile/timesheet/<line_id>
        API->>Line: unlink()
        API-->>App: 200 OK
    end
```
