# Sequence Diagram — Tin nhắn Realtime (FIXED) & Voice Call (Odoo 17 / 19)

> Đi kèm [`sequence_chat_call.html`](sequence_chat_call.html) và [`sequence_chat_call.png`](sequence_chat_call.png).

## Bản fix đã áp dụng (`lib/features/chat_v2/application/chat_v2_messages_controller.dart`)
- Gọi `busService.subscribeChannel(parsedChannelId)` khi mở phòng chat (`build()`).
- Lắng nghe `busService.onChannelActivityHint` (lọc đúng `channelId`, check foreground & access-denied, debounce `150ms`) → gọi `triggerImmediateFetch()` và `_scheduleNextPoll()`.
- Hủy sạch `_busActivityHintSub` và `_busActivityDebounceTimer` trong `ref.onDispose()`.
- **Kiểm thử**: `flutter analyze` **PASS (0 errors/warnings)** · `flutter test` **PASS 36/36 tests** (Runtime UI trên thiết bị thật: `PENDING USER VERIFICATION`).

## Sơ đồ Sequence (Mermaid)

```mermaid
sequenceDiagram
    autonumber
    actor Other as Nguoi gui khac
    participant Odoo as Odoo 17 / 19 (discuss.channel)
    participant Bus as bus.bus (WebSocket)
    participant BusSvc as OdooBusService (Flutter)
    participant ChList as ChannelsNotifier
    participant MsgUI as MessagesNotifier (Phong chat)
    participant CallDB as mobile.api.call.session
    participant FCM as Firebase FCM

    Note over Other,MsgUI: 0. Khi mo phong chat (FIXED)
    MsgUI->>BusSvc: subscribeChannel(parsedChannelId)
    BusSvc->>Bus: subscribe("discuss.channel_<id>")

    Note over Other,MsgUI: 1. Luong TIN NHAN MOI realtime (FIXED)
    Other->>Odoo: Gui tin nhan moi (mail.message)
    Odoo->>Bus: Phat "discuss.channel/new_message" / "mail.record/insert"
    Bus-->>BusSvc: WebSocket frame
    BusSvc-->>BusSvc: _channelActivityHintController.add(chId)
    BusSvc-->>ChList: onChannelActivityHint -> cap nhat danh sach kenh
    BusSvc-->>MsgUI: onChannelActivityHint (loc dung channelId, debounce 150ms)
    MsgUI->>Odoo: triggerImmediateFetch() (GET /messages)
    Odoo-->>MsgUI: Danh sach tin moi -> merge & cap nhat UI tuc thi
    MsgUI->>MsgUI: _scheduleNextPoll() (adaptive polling fallback)

    Note over Other,FCM: 2. Moi goi thoai 1-1 RTC (chong trung push 25s)
    Other->>Odoo: _rtc_invite_members(member_ids)
    Odoo->>CallDB: search(channel_id, state active trong 25s)
    alt Da co phien goi mobile active
        CallDB-->>Odoo: Bo qua FCM push lap
    else Chua co phien active
        Odoo->>FCM: High-Priority Push (incoming_call)
    end

    Note over Other,Bus: 3. Tu choi / Huy / Ket thuc cuoc goi & Don phien treo
    alt Tu choi (_rtc_leave_call) hoac Huy (_rtc_cancel_invitations)
        Odoo->>Bus: _sendmany("discuss.channel.rtc.session/ended", state="rejected")
    else Ket thuc (rtc.session unlink)
        Odoo->>Bus: _sendmany("discuss.channel.rtc.session/ended", state="ended")
    end
    Bus-->>BusSvc: Dong bo trang thai cuoc goi
    CallDB->>CallDB: Cron: ringing > 60s -> missed | connected > 4h -> ended

    Note over Other,MsgUI: 4. Doi biet danh trong kenh (hoat dong realtime OK)
    Odoo->>Bus: "discuss.channel.member/nickname_updated"
    Bus-->>BusSvc: onNicknameNotification
    BusSvc-->>ChList: Cap nhat ten kenh
    BusSvc-->>MsgUI: Cap nhat authorName trong phong chat
```
