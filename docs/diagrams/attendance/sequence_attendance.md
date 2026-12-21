# Sequence Diagram — Luồng Chấm công (Check-in / Stale / Check-out)

> Tài liệu nguồn Markdown đi kèm bản vẽ HTML [`sequence_attendance.html`](sequence_attendance.html) và ảnh [`sequence_attendance.png`](sequence_attendance.png).

## Nguồn đối chiếu từ code
- `v_mobile_17/controllers/attendance.py`

## Sơ đồ Sequence (Mermaid)

```mermaid
sequenceDiagram
    autonumber
    actor User as Nhan vien
    participant App as VMobile App (Flutter)
    participant API as AttendanceController (Odoo 17 / 19)
    participant Cal as resource.calendar
    participant Att as hr.attendance

    Note over User,Att: 1. Mo man hinh Cham cong - Kiem tra trang thai hom nay
    App->>API: GET /api/v1/mobile/attendance/today
    API->>API: AuthController.authenticate() & guard_endpoint(uid, "attendance")
    API->>Cal: _get_shift_config(employee, local_today)
    Cal-->>API: shift_start, shift_end, lunch, target_work_minutes
    API->>Att: search(employee_id, check_out = False, limit=1)
    alt Co ca cu ngay truoc chua dong (check_in < start_utc)
        Att-->>API: open_att (stale)
        API-->>App: 200 OK (is_stale_open=true, stale_attendance_id, suggested_checkout_time)
    else Co ca dang mo hom nay
        Att-->>API: open_att
        API-->>App: 200 OK (checked_in=true, is_stale_open=false, attendance_id)
    else Khong co ca mo
        API->>Att: search(employee_id, today range, limit=1)
        API-->>App: 200 OK (checked_in=false, today_att, shift_config)
    end

    Note over User,Att: 2. Xu ly quen check-out ngay truoc (neu is_stale_open=true)
    opt Nhan vien xac nhan dong ca cu
        User->>App: Chon gio ra ca cu + Check-in hom nay
        App->>API: POST /api/v1/mobile/attendance/resolve-stale
        API->>Att: write(stale_att, check_out = checkout_dt)
        opt auto_check_in_today = true
            API->>Att: create(employee_id, check_in = now, in_lat/lng?)
        end
        API->>API: AuthController._commit_nodb_write()
        API-->>App: 200 OK (status="resolved", closed_attendance_id, new_attendance_id)
    end

    Note over User,Att: 3. Check-in ca lam viec
    User->>App: Bam Check-in
    App->>API: POST /api/v1/mobile/attendance/check-in (lat, lng?)
    API->>API: _get_employee(uid, create=True)
    API->>Att: _get_open_attendance(employee.id)
    alt Da co ca dang mo
        API-->>App: 200 OK (status="already_checked_in", attendance_id)
    else Chua mo ca
        API->>Att: create(employee_id, check_in=now, in_latitude?, in_longitude?)
        API->>API: AuthController._commit_nodb_write()
        API-->>App: 201 Created (status="ok", checked_in=true, attendance_id)
    end

    Note over User,Att: 4. Check-out (idempotent)
    User->>App: Bam Check-out
    App->>API: POST /api/v1/mobile/attendance/check-out (lat, lng?)
    API->>Att: browse(attendance_id) hoac _get_open_attendance()
    alt Ca da co check_out tu truoc
        API-->>App: 200 OK (already_checked_out=true, worked_hours)
    else Dang mo ca
        API->>Att: write(check_out=now, out_latitude?, out_longitude?)
        API->>API: AuthController._commit_nodb_write()
        API-->>App: 200 OK (checked_in=false, check_out, worked_hours)
    end
```
