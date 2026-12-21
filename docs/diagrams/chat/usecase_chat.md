# Đặc tả Use Case — Phân hệ Chat, Livechat & Voice Call (Odoo 17 / 19 — Đầy đủ UI & Backend)

> Đi kèm:
> - Use Case Diagram (SVG 3 cột): [`usecase_diagram_chat.png`](usecase_diagram_chat.png) | [`usecase_diagram_chat.html`](usecase_diagram_chat.html)
> - ERD (14 bảng): [`erd_chat.png`](erd_chat.png) | [`erd_chat.md`](erd_chat.md)
> - Sequence Diagram (Voice Call & Bus): [`sequence_chat_call.png`](sequence_chat_call.png) | [`sequence_chat_call.md`](sequence_chat_call.md)
>
> Nguồn đối chiếu trực tiếp:
> - Backend: `v_mobile_17 & v_mobile_19/controllers/chat.py`, `livechat.py`, `models/discuss_channel_member.py`, `call_session.py`, `notification.py`.
> - Frontend Flutter (`chat_v2`): `chat_v2_input_bar.dart` (**Thư viện, Máy ảnh, Tài liệu, Bình chọn, Vị trí, Tạo Ticket**), `chat_v2_create_poll_sheet.dart`, `chat_v2_forward_sheet.dart`, `chat_v2_mute_duration_sheet.dart`, `chat_v2_reaction_details_sheet.dart`.

---

## 1. Nhóm Kênh & Thành viên
| Mã UC | Tên Use Case | Nguồn đối chiếu |
| :--- | :--- | :--- |
| **UC-CHAT-01** | Xem danh sách kênh, phân loại & trạng thái online | `list_channels`, `list_categories`, `channel_info`, `_touch_presence` |
| **UC-CHAT-02** | Tạo kênh Direct / Nhóm & link mời tham gia | `create_direct`, `create_group`, `chat_channel_share_link`, `discuss_channel_invitation` |
| **UC-CHAT-03** | Quản lý thành viên, đổi tên, avatar & biệt danh | `add/remove_channel_member`, `leave_channel`, `rename_channel`, `update_channel_avatar`, `update_member_nickname` |
| **UC-CHAT-04** | Archive, tắt thông báo theo thời lượng & đánh dấu đọc | `archive_channel`, `unarchive_channel`, `mute_channel`, `chat_v2_mute_duration_sheet`, `mark_read`, `mark_unread` |
| **UC-CHAT-12** | Tiếp nhận & mở phiên Livechat | `livechat.py`: `list_channels`, `open_session` |

## 2. Nhóm Tin nhắn & Menu đính kèm (`+`)
| Mã UC | Tên Use Case | Nguồn đối chiếu |
| :--- | :--- | :--- |
| **UC-CHAT-05** | Gửi / nhận tin văn bản, reply, voice & typing | `send_message`, `channel_messages`, `notify_typing` |
| **UC-CHAT-05a** | Gửi ảnh / video từ **Thư viện** & xem kho media | `chat_v2_input_bar` (`Thư viện`), `channel_media`, `chat_v2_attachment_viewer` |
| **UC-CHAT-05b** | **Chụp ảnh** trực tiếp bằng **Máy ảnh** | `chat_v2_input_bar` (`Máy ảnh`) → upload `ir.attachment` |
| **UC-CHAT-05c** | Gửi **Tài liệu / File** đính kèm | `chat_v2_input_bar` (`Tài liệu`) → upload `ir.attachment` |
| **UC-CHAT-05d** | Chia sẻ **Vị trí (GPS)** | `chat_v2_input_bar` (`Vị trí`) |
| **UC-CHAT-05e** | Gửi **Danh thiếp** (Contact) | `send_contact` |

## 3. Nhóm Tương tác tin nhắn
| Mã UC | Tên Use Case | Nguồn đối chiếu |
| :--- | :--- | :--- |
| **UC-CHAT-06** | Sửa / Xóa & Ghim / Bỏ ghim tin nhắn | `edit_message`, `delete_message`, `pin_message`, `unpin_message`, `get_pinned_messages` |
| **UC-CHAT-07a** | Tạo & vote **Bình chọn (Poll)** | `chat_v2_create_poll_sheet`, `chat_v2_poll_card`, `vote_poll` (`POLL_DATA:` trong `mail_message.body`) |
| **UC-CHAT-07b** | Thả **Emoji Reaction** & xem chi tiết | `toggle_reaction`, `chat_v2_reaction_details_sheet` |
| **UC-CHAT-07c** | **Chuyển tiếp tin nhắn** (Forward) | `chat_v2_forward_sheet` |
| **UC-CHAT-08** | Hộp thư **Inbox**, **Starred**, Mark Done & Lịch sử | `chat_inbox`, `chat_starred`, `chat_history`, `toggle_star`, `mark_done`, `mark_all_done` |

## 4. Nhóm Voice Call & Tích hợp nghiệp vụ
| Mã UC | Tên Use Case | Nguồn đối chiếu |
| :--- | :--- | :--- |
| **UC-CHAT-09a** | **Tạo Ticket Helpdesk** từ phòng chat | `chat_v2_input_bar` (`Tạo Ticket`), `create_ticket_from_channel` |
| **UC-CHAT-09b** | Tạo **CRM Lead** từ phòng chat | `create_crm_lead` |
| **UC-CHAT-10** | **Gọi thoại 1-1** & chống trùng Push `incoming_call` (25s) | `_rtc_invite_members`, `mobile.api.call.session`, `mobile.api.notification` |
| **UC-CHAT-11** | Từ chối / Hủy / Kết thúc & dọn phiên gọi treo (Cron) | `_rtc_leave_call`, `_rtc_cancel_invitations`, `rtc.session/unlink`, `action_cleanup_transient_signaling` |
