# Đặc tả Use Case — Phân hệ Timesheet & Timer (Odoo 17 / 19)

> Đi kèm: [`usecase_diagram_timesheet.png`](usecase_diagram_timesheet.png) | [`erd_timesheet.png`](erd_timesheet.png) | [`sequence_timesheet.png`](sequence_timesheet.png)

## 1. Danh sách Actor
- **Nhân viên nội bộ (Internal User)**: ghi giờ làm việc, bấm giờ timer, xem/xóa dòng công của chính mình.
- **Odoo 17 / 19 Backend (`TimesheetController`)**: quản lý `account.analytic.line`, `mobile.api.timesheet.timer`, `project.project`, `project.task`, `hr.employee`.

## 2. Tổng hợp 6 Use Case

| Mã UC | Tên Use Case | Endpoint / Method (`timesheet.py`) |
| :--- | :--- | :--- |
| **UC-TS-01** | Xem danh sách dự án & task được phép ghi công | `timesheet_projects`, `timesheet_project_tasks` |
| **UC-TS-02** | Ghi nhận giờ làm thủ công | `log_time` (`account.analytic.line`) |
| **UC-TS-03** | Bắt đầu bấm giờ (Timer Start) | `timer_start` (`mobile.api.timesheet.timer`) |
| **UC-TS-04** | Xem trạng thái Timer đang chạy | `timer_status` (`/timer/status`, `/timer/active`) |
| **UC-TS-05** | Dừng bấm giờ & tự động tạo dòng công | `timer_stop` |
| **UC-TS-06** | Xem danh sách, tổng hợp giờ & xóa dòng công | `timesheet_list`, `summary`, `delete_timesheet` |

## 3. Ràng buộc & Lưu ý kỹ thuật
- Mỗi user chỉ có tối đa **1 timer active** (`UNIQUE INDEX ... (user_id) WHERE active IS TRUE`). Khi start timer mới, timer cũ tự động chuyển `active = False`.
- Nếu DB chưa có bảng `mobile.api.timesheet.timer`, controller fallback sang dict `_ACTIVE_TIMERS = {}` trong RAM.
- Khi tạo `account.analytic.line`, backend tự kế thừa `account_id` / `analytic_account_id` từ `project.project` nếu có.
