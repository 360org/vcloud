# Đặc tả Use Case — Phân hệ Ticket / Hỗ trợ (Odoo 17 / 19)

> Đi kèm: [`usecase_diagram_ticket.png`](usecase_diagram_ticket.png) | [`erd_ticket.png`](erd_ticket.png) | [`sequence_ticket.png`](sequence_ticket.png)

## 1. Danh sách Actor
- **Nhân viên nội bộ**: toàn quyền xem, tạo, sửa, xóa ticket, ghi chú nội bộ và xử lý activity.
- **User Portal**: chỉ xem/tạo/trao đổi trên ticket của chính mình (`partner_id = user.partner_id`), ẩn tin `is_internal = true`.
- **Odoo 17 / 19 Backend (`TicketController`)**: quản lý `helpdesk.ticket` (hoặc fallback `project.task`).

## 2. Tổng hợp 6 Use Case (khớp 13 endpoints `ticket.py`)

| Mã UC | Tên Use Case | Methods / Endpoints (`ticket.py`) |
| :--- | :--- | :--- |
| **UC-TK-01** | Xem danh sách Ticket, đội hỗ trợ, nhãn & người phụ trách | `ticket_list`, `ticket_teams`, `ticket_tags`, `ticket_assignees` |
| **UC-TK-02** | Xem chi tiết Ticket (kiểm tra Portal isolation) | `ticket_detail` |
| **UC-TK-03** | Tạo mới Ticket | `ticket_create` |
| **UC-TK-04** | Cập nhật / đổi workflow / xóa Ticket | `ticket_update`, `ticket_workflow`, `ticket_delete` |
| **UC-TK-05** | Gửi trao đổi / ghi chú trên Ticket | `ticket_add_message` (`mail.message`) |
| **UC-TK-06** | Xem & hoàn thành lịch hoạt động (Activity) | `ticket_activities`, `ticket_activity_types`, `ticket_activity_done` |
