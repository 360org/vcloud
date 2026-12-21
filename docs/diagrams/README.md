# SƠ ĐỒ HỆ THỐNG VCLOUD & VMOBILE (DIAGRAMS DIRECTORY)

> Thư mục lưu trữ tập trung và phân loại toàn bộ sơ đồ kiến trúc, luồng hoạt động (Activity/Sequence Diagrams) dưới các định dạng: **PNG** (ảnh nét cao), **SVG** (vector zoom vô hạn), **HTML** (giao diện web tương tác) và **Draw.io** (file nguồn kéo thả).

---

## 📂 Danh mục Sơ đồ theo Chức năng

### 1. Phân hệ Đăng nhập & Xác thực (`diagrams/login_auth/`)
Sơ đồ UML Activity Diagram toàn diện 3 giai đoạn: Webhook tạo user ➔ Mobile Auth ➔ Phân quyền Role Odoo.
- [`ACTIVITY_DIAGRAM_LOGIN_AUTH.png`](login_auth/ACTIVITY_DIAGRAM_LOGIN_AUTH.png): Ảnh nét cao 1680 x 3833 px.
- [`ACTIVITY_DIAGRAM_LOGIN_AUTH.svg`](login_auth/ACTIVITY_DIAGRAM_LOGIN_AUTH.svg): File vector phóng to vô hạn.
- [`ACTIVITY_DIAGRAM_LOGIN_AUTH.html`](login_auth/ACTIVITY_DIAGRAM_LOGIN_AUTH.html): Bản vẽ trực quan HTML tương tác.
- [`ACTIVITY_DIAGRAM_LOGIN_AUTH.drawio`](login_auth/ACTIVITY_DIAGRAM_LOGIN_AUTH.drawio): File nguồn XML chỉnh sửa trên draw.io.

### 2. Phân hệ Master Directory Hub & Đồng bộ Tenant (`diagrams/master_sync/`)
Sơ đồ hoạt động và tuần tự của Master Hub Odoo 17 / 19 định tuyến đa DB và quản lý `databases.user`.
- **Master Directory Sync Workflow**:
  - [`MASTER_DIRECTORY_SYNC_WORKFLOW.png`](master_sync/MASTER_DIRECTORY_SYNC_WORKFLOW.png) | [`svg`](master_sync/MASTER_DIRECTORY_SYNC_WORKFLOW.svg) | [`html`](master_sync/MASTER_DIRECTORY_SYNC_WORKFLOW.html) | [`drawio`](master_sync/MASTER_DIRECTORY_SYNC_WORKFLOW.drawio)
- **Master Sequence Diagram (18 Bước 3 Giai đoạn)**:
  - [`MASTER_SEQUENCE_DIAGRAM.png`](master_sync/MASTER_SEQUENCE_DIAGRAM.png) | [`svg`](master_sync/MASTER_SEQUENCE_DIAGRAM.svg) | [`html`](master_sync/MASTER_SEQUENCE_DIAGRAM.html) | [`drawio`](master_sync/MASTER_SEQUENCE_DIAGRAM.drawio)
- **Workflow User Sync Automation**:
  - [`WORKFLOW_AUTOMATION_DIAGRAM.html`](master_sync/WORKFLOW_AUTOMATION_DIAGRAM.html) | [`WORKFLOW_USER_SYNC_AUTOMATION.drawio`](master_sync/WORKFLOW_USER_SYNC_AUTOMATION.drawio)

### 3. Phân hệ Chấm công & Nhắc việc (`diagrams/attendance/`)
Sơ đồ luồng chấm công vào/ra (Check-in/Check-out), quét ca động `resource.calendar`, kiểm tra nghỉ lễ và định tuyến Cron nhắc nhở.
- [`diagram_attendance_activity.png`](attendance/diagram_attendance_activity.png): Sơ đồ hoạt động chấm công tổng thể.
- [`diagram_attendance.html`](attendance/diagram_attendance.html): Bản vẽ HTML Mermaid có thanh zoom/pan.
- [`erd_attendance.png`](attendance/erd_attendance.png) | [`erd_attendance.html`](attendance/erd_attendance.html) | [`erd_attendance.md`](attendance/erd_attendance.md): Sơ đồ ERD các bảng Odoo 17 / 19 cốt lõi của chức năng chấm công (`hr.attendance`, `hr.employee`, `res.users`, `res.partner`, `res.company`, `resource.calendar`, `resource.calendar.attendance`, `mobile.api.device`).
- [`sequence_attendance.png`](attendance/sequence_attendance.png) | [`sequence_attendance.html`](attendance/sequence_attendance.html) | [`sequence_attendance.md`](attendance/sequence_attendance.md): Sơ đồ Sequence luồng Check-in, phát hiện/xử lý quên check-out (`resolve-stale`) và Check-out idempotent.
- [`usecase_diagram_attendance.png`](attendance/usecase_diagram_attendance.png) | [`usecase_diagram_attendance.html`](attendance/usecase_diagram_attendance.html) | [`usecase_attendance.md`](attendance/usecase_attendance.md): Sơ đồ Use Case trực quan & đặc tả đầy đủ 8 UC phân hệ Chấm công (`UC-ATT-01` → `UC-ATT-08`).

### 4. Phân hệ Nhắn tin & Trao đổi Chat (`diagrams/chat/`)
Sơ đồ vòng đời tin nhắn Chat V2, đính kèm đa phương tiện, xử lý websocket và đồng bộ tin nhắn chưa đọc.
- [`diagram_chat_activity.png`](chat/diagram_chat_activity.png): Sơ đồ luồng hoạt động Chat V2.
- [`diagram_chat.html`](chat/diagram_chat.html): Bản vẽ HTML tương tác.
- [`erd_chat.png`](chat/erd_chat.png) | [`erd_chat.html`](chat/erd_chat.html) | [`erd_chat.md`](chat/erd_chat.md): Sơ đồ ERD đầy đủ 14 bảng của phân hệ Chat, Livechat, Voice Call & Push Notification (`discuss.channel`, `discuss.channel.member`, `discuss.channel.rtc.session`, `im_livechat.channel`, `bus.presence`, `mail.message`, `mail.message.reaction`, `mail.notification`, `ir.attachment`, `mobile.api.call.session`, `mobile.api.device`, `mobile.api.notification`, `res.users`, `res.partner`).
- [`sequence_chat_call.png`](chat/sequence_chat_call.png) | [`sequence_chat_call.html`](chat/sequence_chat_call.html) | [`sequence_chat_call.md`](chat/sequence_chat_call.md): Sơ đồ Sequence luồng nhận tin nhắn mới realtime (FIXED: `subscribeChannel` + `onChannelActivityHint`), Voice Call wake-up (chống trùng push 25s), từ chối/hủy/kết thúc qua `bus.bus`, cron dọn phiên treo và đồng bộ biệt danh kênh.
- [`usecase_diagram_chat.png`](chat/usecase_diagram_chat.png) | [`usecase_diagram_chat.html`](chat/usecase_diagram_chat.html) | [`usecase_chat.md`](chat/usecase_chat.md): Sơ đồ Use Case trực quan & đặc tả đầy đủ 12 UC phân hệ Chat, Livechat & Voice Call (`UC-CHAT-01` → `UC-CHAT-12`).

### 5. Phân hệ Push Notification Gateway (`diagrams/push_gateway/`)
Sơ đồ định tuyến thông báo đẩy hai chế độ (Local Tenant FCM vs Master SaaS Gateway), cơ chế Idempotency và phân phối đa thiết bị.
- [`push_gateway_activity_diagram.html`](push_gateway/push_gateway_activity_diagram.html): Sơ đồ tương tác HTML bộ điều phối Push Gateway.
- [`push_gateway_activity_diagram.md`](push_gateway/push_gateway_activity_diagram.md): Tài liệu đặc tả luồng đi kèm sơ đồ.

### 6. Phân hệ Timesheet & Timer (`diagrams/timesheet/`)
Sơ đồ dữ liệu ghi nhận giờ làm việc, dự án/task và bộ bấm giờ (Timer) dùng chung cho Odoo 17 / 19.
- [`erd_timesheet.png`](timesheet/erd_timesheet.png) | [`erd_timesheet.html`](timesheet/erd_timesheet.html) | [`erd_timesheet.md`](timesheet/erd_timesheet.md): Sơ đồ ERD 7 bảng cốt lõi (`res.company`, `res.users`, `hr.employee`, `project.project`, `project.task`, `account.analytic.line`, `mobile.api.timesheet.timer`).
- [`sequence_timesheet.png`](timesheet/sequence_timesheet.png) | [`sequence_timesheet.html`](timesheet/sequence_timesheet.html) | [`sequence_timesheet.md`](timesheet/sequence_timesheet.md): Sơ đồ Sequence luồng Timer Start/Status/Stop, Log Time thủ công & danh sách/xóa dòng công.
- [`usecase_diagram_timesheet.png`](timesheet/usecase_diagram_timesheet.png) | [`usecase_diagram_timesheet.html`](timesheet/usecase_diagram_timesheet.html) | [`usecase_timesheet.md`](timesheet/usecase_timesheet.md): Sơ đồ Use Case SVG 3 cột & đặc tả 6 UC (`UC-TS-01` → `UC-TS-06`).

### 7. Phân hệ Ticket / Hỗ trợ (`diagrams/ticket/`)
Sơ đồ dữ liệu quản lý Ticket Helpdesk, trao đổi nội bộ/portal, đính kèm và lịch hoạt động (kèm fallback `project.task` cho Odoo 17 / 19).
- [`erd_ticket.png`](ticket/erd_ticket.png) | [`erd_ticket.html`](ticket/erd_ticket.html) | [`erd_ticket.md`](ticket/erd_ticket.md): Sơ đồ ERD 10 bảng cốt lõi (`res.users`, `res.partner`, `helpdesk.team`, `helpdesk.stage`, `helpdesk.tag`, `helpdesk.ticket`, `mail.message`, `ir.attachment`, `mail.activity.type`, `mail.activity`).
- [`sequence_ticket.png`](ticket/sequence_ticket.png) | [`sequence_ticket.html`](ticket/sequence_ticket.html) | [`sequence_ticket.md`](ticket/sequence_ticket.md): Sơ đồ Sequence luồng xem/tạo/sửa/xóa Ticket, Portal isolation, trao đổi & Activity.
- [`usecase_diagram_ticket.png`](ticket/usecase_diagram_ticket.png) | [`usecase_diagram_ticket.html`](ticket/usecase_diagram_ticket.html) | [`usecase_ticket.md`](ticket/usecase_ticket.md): Sơ đồ Use Case SVG 3 cột & đặc tả 6 UC (`UC-TK-01` → `UC-TK-06`).

### 8. Phân hệ Tôi / Profile & Xác thực (`diagrams/profile/`)
Sơ đồ dữ liệu tài khoản, hồ sơ cá nhân, token phiên đăng nhập, thiết bị FCM và định tuyến đa DB (Odoo 17 / 19).
- [`erd_profile.png`](profile/erd_profile.png) | [`erd_profile.html`](profile/erd_profile.html) | [`erd_profile.md`](profile/erd_profile.md): Sơ đồ ERD 9 bảng cốt lõi (`res.company`, `res.partner`, `res.users`, `res.users.settings`, `hr.employee`, `mobile.api.refresh_token`, `mobile.api.device`, `auth.oauth.provider`, `databases.user`).
- [`sequence_profile.png`](profile/sequence_profile.png) | [`sequence_profile.html`](profile/sequence_profile.html) | [`sequence_profile.md`](profile/sequence_profile.md): Sơ đồ Sequence luồng định tuyến Master Hub, login, xem hồ sơ, refresh rotation & logout.
- [`usecase_diagram_profile.png`](profile/usecase_diagram_profile.png) | [`usecase_diagram_profile.html`](profile/usecase_diagram_profile.html) | [`usecase_profile.md`](profile/usecase_profile.md): Sơ đồ Use Case SVG 3 cột & đặc tả 6 UC (`UC-PF-01` → `UC-PF-06`).

### 9. Bộ công cụ Render Tự động (`diagrams/scripts/`)
- [`render.js`](scripts/render.js): Script Puppeteer tự động render sơ đồ HTML Mermaid thành ảnh PNG độ nét cao.
