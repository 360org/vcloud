# Đặc tả Use Case — Phân hệ Chấm công (Attendance — Đầy đủ 8 UC)

> Tài liệu đặc tả Use Case đi kèm bộ sơ đồ:
> - Use Case Diagram: [`usecase_diagram_attendance.png`](usecase_diagram_attendance.png) | [`usecase_diagram_attendance.html`](usecase_diagram_attendance.html)
> - ERD: [`erd_attendance.png`](erd_attendance.png) | [`erd_attendance.md`](erd_attendance.md)
> - Sequence Diagram: [`sequence_attendance.png`](sequence_attendance.png) | [`sequence_attendance.md`](sequence_attendance.md)
> - Activity Diagram: [`diagram_attendance_activity.png`](diagram_attendance_activity.png)
>
> Nguồn đối chiếu trực tiếp: `v_mobile_17/controllers/attendance.py`, `v_mobile_17/models/device.py`, `vclients/lib/shared/models/attendance.dart`, `vclients/lib/features/attendance/application/attendance_controller.dart`, `vclients/lib/core/notifications/attendance_local_reminder_service.dart`.

---

## 1. Danh sách Actor
- **Nhân viên nội bộ (Internal User)**: sử dụng VMobile App để check-in, check-out, xử lý quên check-out, xem cấu hình ca, lịch sử và thống kê công tháng. *(User portal bị chặn qua `guard_endpoint(uid, "attendance")` — `403 Forbidden`.)*
- **Hệ thống Odoo 17 / 19 (`AttendanceController`)**: xác thực, map `hr.employee`, tính ca từ `resource.calendar`, ghi nhận `hr.attendance`.
- **Google FCM & Local Notification (`AttendanceLocalReminderService`)**: gửi và đồng bộ thông báo nhắc giờ vào/ra ca trên thiết bị (`mobile.api.device`).

---

## 2. Tổng hợp 8 Use Case

| Mã UC | Tên Use Case | Actor chính | Endpoint / Nguồn đối chiếu |
| :--- | :--- | :--- | :--- |
| **UC-ATT-01** | Xem trạng thái chấm công hôm nay | Nhân viên | `GET /api/v1/mobile/attendance/today` (`/status`) |
| **UC-ATT-02** | Xử lý đóng ca cũ quên check-out (`stale open`) | Nhân viên | `POST /api/v1/mobile/attendance/resolve-stale` |
| **UC-ATT-03** | Thực hiện Check-in | Nhân viên | `POST /api/v1/mobile/attendance/check-in` (`/checkin`) |
| **UC-ATT-04** | Thực hiện Check-out (idempotent) | Nhân viên | `POST /api/v1/mobile/attendance/check-out` (`/checkout`) |
| **UC-ATT-05** | Xem lịch sử chấm công theo tháng | Nhân viên | `GET /api/v1/mobile/attendance/history` |
| **UC-ATT-06** | Xem cấu hình ca làm việc theo ngày | Nhân viên | `GET /api/v1/mobile/attendance/config` (`/shifts`) |
| **UC-ATT-07** | Đồng bộ & nhận nhắc nhở giờ vào/ra ca | Nhân viên / FCM / App | `attendance_local_reminder_service.dart` + `mobile.api.device` |
| **UC-ATT-08** | Xem thống kê công tháng (Đi muộn / Về sớm / OT) | Nhân viên | `HrAttendanceMonthSummary`, `HrAttendanceEventDetail` |

---

## 3. Chi tiết từng Use Case

### UC-ATT-01: Xem trạng thái chấm công hôm nay
- **Tiền điều kiện**: Người dùng đã đăng nhập với token hợp lệ và là nhân sự nội bộ.
- **Luồng chính**:
  1. App gọi `GET /api/v1/mobile/attendance/today`.
  2. Backend xác thực và kiểm tra quyền `guard_endpoint(uid, "attendance")`.
  3. Backend xác định timezone (`res.users.tz` → `res.company.partner_id.tz` → mặc định `Asia/Ho_Chi_Minh`) và gọi `_get_shift_config()`.
  4. Backend tìm bản ghi `hr.attendance` đang mở (`check_out = False`).
  5. Trả về `checked_in`, `is_stale_open`, `attendance_id`, `check_in`, `check_out`, `worked_hours`, `shift_config`.
- **Luồng phụ / Ngoại lệ**:
  - Chưa có hồ sơ `hr.employee`: trả về `checked_in = false` kèm `shift_config` (không tự tạo employee ở endpoint đọc).
  - Có ca đang mở từ ngày trước (`check_in < start_utc`): đánh dấu `is_stale_open = true`, trả thêm `stale_attendance_id`, `stale_check_in_date`, `suggested_checkout_time`.
  - Token không hợp lệ → `401 unauthorized`.
- **Hậu điều kiện**: App hiển thị đúng trạng thái nút Check-in/Check-out hoặc cảnh báo ca cũ quên đóng.

---

### UC-ATT-02: Xử lý đóng ca cũ quên check-out (`stale open`)
- **Tiền điều kiện**: UC-ATT-01 trả về `is_stale_open = true`.
- **Luồng chính**:
  1. Nhân viên chọn giờ kết thúc cho ca cũ và tùy chọn tự động check-in ca hôm nay (`auto_check_in_today`).
  2. App gọi `POST /api/v1/mobile/attendance/resolve-stale` kèm `stale_attendance_id`, `stale_checkout_time`, `auto_check_in_today` (và `latitude`/`longitude` nếu có).
  3. Backend kiểm tra quyền sở hữu bản ghi (`att.employee_id.id == employee.id`).
  4. Backend cập nhật `check_out = checkout_dt` cho bản ghi cũ.
  5. Nếu `auto_check_in_today = true`, tạo bản ghi `hr.attendance` mới cho hôm nay.
  6. Commit giao dịch và trả về `200 OK` (`status: "resolved"`, `closed_attendance_id`, `new_attendance_id`).
- **Luồng phụ / Ngoại lệ**:
  - Không truyền `stale_checkout_time`: fallback về giờ kết thúc ca của ngày check-in cũ.
  - `stale_checkout_time < check_in`: fallback `check_in + 8h`.
  - Không tìm thấy bản ghi hoặc sai nhân viên → `404 stale_attendance_not_found`.
- **Hậu điều kiện**: Ca cũ đã đóng, tùy chọn ca mới hôm nay được mở.

---

### UC-ATT-03: Thực hiện Check-in
- **Tiền điều kiện**: Người dùng là nhân sự nội bộ và chưa mở ca nào.
- **Luồng chính**:
  1. Nhân viên bấm **Check-in** trên App.
  2. App gọi `POST /api/v1/mobile/attendance/check-in` kèm `latitude`, `longitude` (nếu có).
  3. Backend gọi `_get_employee(uid, create=True)` (chỉ tự tạo/liên kết `hr.employee` khi ghi chấm công lần đầu).
  4. Kiểm tra `_get_open_attendance(employee.id)`: nếu chưa có, tạo bản ghi `hr.attendance` mới với `check_in = now` (và `in_latitude`/`in_longitude` nếu trường tồn tại).
  5. Commit giao dịch và trả về `201 Created` (`status: "ok"`, `checked_in: true`, `attendance_id`).
- **Luồng phụ / Ngoại lệ**:
  - Đã có ca đang mở → trả `200 OK` (`status: "already_checked_in"`, `already_checked_in: true`, không tạo trùng).
  - Lỗi commit DB → `500 commit_failed`.
- **Hậu điều kiện**: Một bản ghi `hr.attendance` mới ở trạng thái đang mở (`check_out IS NULL`). App hủy lịch nhắc check-in (UC-ATT-07).

---

### UC-ATT-04: Thực hiện Check-out (idempotent)
- **Tiền điều kiện**: Nhân viên có hồ sơ `hr.employee` và có bản ghi chấm công đang mở (hoặc truyền `attendance_id`).
- **Luồng chính**:
  1. Nhân viên bấm **Check-out**.
  2. App gọi `POST /api/v1/mobile/attendance/check-out` (hoặc `/check-out/<id>`) kèm tọa độ (nếu có).
  3. Backend tìm bản ghi thuộc đúng `employee.id`.
  4. Ghi `check_out = now` (và `out_latitude`/`out_longitude` nếu trường tồn tại).
  5. Commit và trả về `200 OK` (`checked_in: false`, `check_in`, `check_out`, `worked_hours`).
- **Luồng phụ / Ngoại lệ**:
  - Ca đã có `check_out` từ trước → giữ nguyên giờ ra ban đầu, trả `200 OK` (`already_checked_out: true`).
  - Không tìm thấy hoặc sai chủ sở hữu → `404 attendance_not_found`.
- **Hậu điều kiện**: Bản ghi chấm công được đóng và tính `worked_hours`. App hủy lịch nhắc check-out (UC-ATT-07).

---

### UC-ATT-05: Xem lịch sử chấm công theo tháng
- **Tiền điều kiện**: Người dùng đã đăng nhập với quyền `attendance`.
- **Luồng chính**:
  1. App gọi `GET /api/v1/mobile/attendance/history?month=YYYY-MM&limit=100&offset=0`.
  2. Backend chuyển tháng địa phương sang khoảng UTC (`start_m_utc` → `end_m_utc`).
  3. Truy vấn `hr.attendance` sắp xếp `check_in desc` (giới hạn tối đa `limit <= 500`).
  4. Trả về danh sách `{id, check_in, check_out, worked_hours}`.
- **Luồng phụ / Ngoại lệ**:
  - Chưa có `hr.employee` → trả về mảng rỗng `[]`.
- **Hậu điều kiện**: App hiển thị danh sách ngày công và chuyển dữ liệu sang tính toán thống kê tháng (UC-ATT-08).

---

### UC-ATT-06: Xem cấu hình ca làm việc theo ngày
- **Tiền điều kiện**: Người dùng đã đăng nhập với quyền `attendance`.
- **Luồng chính**:
  1. App gọi `GET /api/v1/mobile/attendance/config` (hoặc `/shifts`) kèm tham số `date` (tùy chọn).
  2. Backend đọc `resource.calendar` của nhân viên (fallback sang `company.resource_calendar_id`).
  3. Phân tích `attendance_ids` theo `dayofweek` và `day_period` (`morning` / `afternoon`).
  4. Trả về `shift_start`, `shift_end`, `lunch_start`, `lunch_end`, `morning_target_minutes`, `afternoon_target_minutes`, `target_work_minutes`.
- **Luồng phụ / Ngoại lệ**:
  - Không có `resource.calendar` phù hợp → fallback cấu hình mặc định (Thứ 2: 07:30–17:00, Thứ 3–6: 08:00–17:00, Thứ 7: 08:00–16:30, CN: 08:00–17:00).
- **Hậu điều kiện**: App dùng cấu hình ca để hiển thị tiến độ giờ làm và lên lịch nhắc nhở.

---

### UC-ATT-07: Đồng bộ & nhận nhắc nhở giờ vào/ra ca
- **Tiền điều kiện**: Nhân viên đã cấp quyền thông báo trên thiết bị.
- **Luồng chính**:
  1. Sau khi tải trạng thái hôm nay & cấu hình ca, `AttendanceLocalReminderService.syncAttendanceReminders()` tự động đặt lịch nhắc cục bộ.
  2. Khi nhân viên đã Check-in → gọi `cancelCheckInReminder()`.
  3. Khi nhân viên đã Check-out → gọi `cancelCheckOutReminder()`.
  4. Khi đăng xuất hoặc không cần nhắc → gọi `cancelAllAttendanceReminders()`.
  5. Song song, backend có thể gửi push nhắc vào/ra ca qua Google FCM tới `mobile.api.device`.
- **Hậu điều kiện**: Nhân viên nhận thông báo đúng thời điểm và không bị nhắc lặp sau khi đã chấm công.

---

### UC-ATT-08: Xem thống kê công tháng (Đi muộn / Về sớm / OT)
- **Tiền điều kiện**: App đã tải xong lịch sử chấm công tháng (UC-ATT-05) và cấu hình ca (UC-ATT-06).
- **Luồng chính**:
  1. App phân loại từng ngày theo `HrDayAttendanceStatus` (`fullWorkday`, `halfWorkday`, `lateOrEarly`, `holidayOrLeave`, `staleOrMissing`, `weekend`, `future`).
  2. Tổng hợp vào `HrAttendanceMonthSummary`: `targetWorkdays`, `actualWorkdays`, `lateCount`, `lateMinutesTotal`, `earlyLeaveCount`, `earlyMinutesTotal`, `overtimeMinutesTotal`, `totalWorkedMinutes`.
  3. Hiển thị danh sách chi tiết sự kiện (`HrAttendanceEventDetail`) để nhân viên đối chiếu minh bạch.
- **Hậu điều kiện**: Nhân viên xem được tổng công và từng lần đi muộn / về sớm / OT trong tháng.
