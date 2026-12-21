# ERD — Chức năng Timesheet & Timer (Odoo 17 / 19)

> Tài liệu nguồn Markdown đi kèm bản vẽ HTML [`erd_timesheet.html`](erd_timesheet.html) và ảnh [`erd_timesheet.png`](erd_timesheet.png).

## Nguồn đối chiếu từ code
- Backend controllers: `v_mobile_17/controllers/timesheet.py` & `v_mobile_19/controllers/timesheet.py`
- Backend model: `v_mobile_17/models/timesheet_timer.py` (`mobile.api.timesheet.timer`)
- Frontend model: `vclients/lib/shared/models/timesheet.dart`

## Sơ đồ ERD (Mermaid)

```mermaid
erDiagram
    res_company {
        int id PK
        string name
    }

    res_users {
        int id PK
        string login
        string name
        int company_id FK "res.company"
    }

    hr_employee {
        int id PK
        string name
        int user_id FK "res.users"
        int company_id FK "res.company"
        boolean active
    }

    project_project {
        int id PK
        string name
        boolean allow_timesheets "loc du an mac dinh"
        int account_id "account_id / analytic_account_id (tuy Odoo 17/19)"
        int company_id FK "res.company"
    }

    project_task {
        int id PK
        string name
        int project_id FK "project.project"
        int company_id FK "res.company"
    }

    account_analytic_line {
        int id PK
        string name "mo ta cong viec"
        date date "ngay ghi cong"
        float unit_amount "so gio lam"
        int user_id FK "res.users"
        int employee_id FK "hr.employee"
        int project_id FK "project.project"
        int task_id FK "project.task (optional)"
        int account_id "analytic account (optional)"
        int company_id FK "res.company"
    }

    mobile_api_timesheet_timer {
        int id PK
        int user_id FK "UK partial (WHERE active IS TRUE)"
        int employee_id FK "hr.employee"
        int project_id FK "project.project"
        int task_id FK "project.task"
        datetime start_time "UTC"
        boolean active
    }

    res_company ||--o{ res_users : "cong ty"
    res_company ||--o{ hr_employee : "nhan su"
    res_company ||--o{ project_project : "du an"
    res_company ||--o{ project_task : "task"
    res_company ||--o{ account_analytic_line : "dong cong"

    res_users ||--o| hr_employee : "map nhan vien"
    res_users ||--o{ account_analytic_line : "user_id"
    res_users ||--o| mobile_api_timesheet_timer : "toi da 1 timer active"

    hr_employee ||--o{ account_analytic_line : "ghi cong"
    hr_employee ||--o{ mobile_api_timesheet_timer : "bam gio"

    project_project ||--o{ project_task : "gom task"
    project_project ||--o{ account_analytic_line : "project_id"
    project_project ||--o{ mobile_api_timesheet_timer : "du an dang bam"

    project_task ||--o{ account_analytic_line : "task_id"
    project_task ||--o{ mobile_api_timesheet_timer : "task dang bam"
```

## Ghi chú kỹ thuật
- **Đồng nhất Odoo 17 / 19**: Cả 2 backend đều thao tác đúng 6 model: `account.analytic.line`, `hr.employee`, `mobile.api.timesheet.timer`, `project.project`, `project.task`, `res.users`.
- **Ràng buộc 1 timer active / user**: `CREATE UNIQUE INDEX IF NOT EXISTS mobile_api_timesheet_timer_active_user_uniq ON mobile_api_timesheet_timer (user_id) WHERE active IS TRUE`.
- **`account_id` / `analytic_account_id` trên `project.project`**: tự động kế thừa sang `account.analytic.line.account_id` (tùy phiên bản Odoo 17 / 19).
- **Fallback in-memory**: nếu DB chưa có bảng `mobile.api.timesheet.timer`, controller fallback sang dict `_ACTIVE_TIMERS = {}` trong RAM.
