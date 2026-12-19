# Đặc tả Use Case — Phân hệ Chat, Livechat & Voice Call (Đầy đủ 12 UC)

> Tài liệu đặc tả Use Case đi kèm bộ sơ đồ:
> - Use Case Diagram: [`usecase_diagram_chat.png`](usecase_diagram_chat.png) | [`usecase_diagram_chat.html`](usecase_diagram_chat.html)
> - ERD (14 bảng): [`erd_chat.png`](erd_chat.png) | [`erd_chat.md`](erd_chat.md)
> - Sequence Diagram (Voice Call & Bus): [`sequence_chat_call.png`](sequence_chat_call.png) | [`sequence_chat_call.md`](sequence_chat_call.md)
> - Activity Diagram: [`diagram_chat_activity.png`](diagram_chat_activity.png)
>
> Nguồn đối chiếu trực tiếp: `v_mobile_17/controllers/chat.py` (42 methods), `livechat.py`, `models/discuss_channel_member.py`, `call_session.py`, `device.py`, `notification.py`.

---

## 1. Danh sách Actor
- **Người dùng / Nhân viên nội bộ (`res.users` / `res.partner`)**: toàn quyền sử dụng Chat, Livechat, Voice Call và tích hợp Ticket/CRM.
- **User Portal**: xem danh sách kênh và gửi/nhận tin nhắn (tự động ẩn các tin có `is_internal = true`).
- **Odoo Realtime Bus (`bus.bus`)**: đồng bộ tức thì tin nhắn, typing, trạng thái online, sự kiện cuộc gọi và biệt danh kênh.
- **Firebase FCM (`mobile.api.notification` → `mobile.api.device`)**: gửi thông báo đẩy tin nhắn mới và cuộc gọi đến (`incoming_call`).
- **Helpdesk / CRM (`helpdesk.ticket`, `crm.lead`)**: nhận tạo bản ghi nghiệp vụ trực tiếp từ kênh Chat.
- **Odoo Cron**: dọn dẹp các phiên gọi thoại treo (`action_cleanup_transient_signaling`).

---

## 2. Tổng hợp 12 Use Case (khớp 100% endpoint thực tế)

| Mã UC | Nhóm | Tên Use Case | Methods / Nguồn đối chiếu (`chat.py` / `livechat.py`) |
| :--- | :--- | :--- | :--- |
| **UC-CHAT-01** | Kênh & Thành viên | Xem danh sách kênh, phân loại & trạng thái online | `list_channels`, `list_categories`, `channel_info`, `_touch_presence` |
| **UC-CHAT-02** | Kênh & Thành viên | Tạo kênh Direct / Nhóm & link mời tham gia | `create_direct`, `create_group`, `chat_channel_share_link`, `discuss_channel_invitation` |
| **UC-CHAT-03** | Kênh & Thành viên | Quản lý thành viên, đổi tên, avatar & biệt danh | `channel_members`, `add_channel_members`, `remove_channel_member`, `leave_channel`, `rename_channel`, `update_channel_avatar`, `update_member_nickname` |
| **UC-CHAT-04** | Kênh & Thành viên | Lưu trữ (Archive), tắt thông báo & đánh dấu đọc/chưa đọc | `archive_channel`, `unarchive_channel`, `mute_channel`, `mark_read`, `mark_unread` |
| **UC-CHAT-05** | Tin nhắn & Tương tác | Gửi/nhận tin nhắn, đính kèm, danh thiếp, media & typing | `send_message`, `channel_messages`, `channel_media`, `send_contact`, `notify_typing` |
| **UC-CHAT-06** | Tin nhắn & Tương tác | Sửa / Xóa & Ghim / Bỏ ghim tin nhắn | `edit_message`, `delete_message`, `pin_message`, `unpin_message`, `get_pinned_messages` |
| **UC-CHAT-07** | Tin nhắn & Tương tác | Thả Emoji Reaction & bình chọn Poll | `toggle_reaction`, `vote_poll` (lưu `POLL_DATA:` trong `mail_message.body`) |
| **UC-CHAT-08** | Tin nhắn & Tương tác | Hộp thư Inbox, Đánh dấu sao (Starred), Mark Done & Lịch sử | `chat_inbox`, `chat_starred`, `chat_history`, `chat_message_toggle_star`, `chat_message_mark_done`, `chat_inbox_mark_all_done` |
| **UC-CHAT-09** | Tích hợp & Call | Tạo Ticket Helpdesk & CRM Lead từ kênh Chat | `create_ticket_from_channel`, `create_crm_lead` |
| **UC-CHAT-10** | Tích hợp & Call | Gọi thoại 1-1 & chống trùng Push `incoming_call` (25s) | `_rtc_invite_members`, `mobile.api.call.session`, `mobile.api.notification` |
| **UC-CHAT-11** | Tích hợp & Call | Từ chối / Hủy / Kết thúc cuộc gọi & dọn phiên treo | `_rtc_leave_call`, `_rtc_cancel_invitations`, `DiscussChannelRtcSession.unlink`, `action_cleanup_transient_signaling` |
| **UC-CHAT-12** | Kênh & Thành viên | Tiếp nhận & mở phiên Livechat | `livechat.py`: `list_channels`, `open_session` |

---

## 3. Ghi chú quan trọng
- **Chống lặp push cuộc gọi**: Trong `_rtc_invite_members`, backend kiểm tra `mobile.api.call.session` active trong 25 giây gần nhất; nếu có thì bỏ qua gửi FCM lặp.
- **Lọc User Portal**: Khi tính unread counter và trả nội dung tin nhắn, tin có `is_internal = true` được loại bỏ với user Portal.
- **Poll (Bình chọn)**: Không có bảng DB riêng — dữ liệu JSON (`POLL_DATA:`) lưu trực tiếp trong `mail_message.body`.
- **Dọn phiên treo (Cron)**: `ringing > 60s → missed (duration=0)`, `connecting/connected > 4h → ended`.
