# Sequence Diagram — Voice Call Wake-up, Từ chối & Kết thúc (Discuss V2)

> Tài liệu nguồn Markdown đi kèm bản vẽ HTML [`sequence_chat_call.html`](sequence_chat_call.html) và ảnh [`sequence_chat_call.png`](sequence_chat_call.png).

## Nguồn đối chiếu từ code
- `v_mobile_17/models/discuss_channel_member.py`
- `v_mobile_17/models/call_session.py`
- `v_mobile_17/models/notification.py`

## Sơ đồ Sequence (Mermaid)

```mermaid
sequenceDiagram
    autonumber
    actor Caller as Nguoi goi
    participant Member as discuss.channel.member
    participant CallDB as mobile.api.call.session
    participant Notif as mobile.api.notification
    participant FCM as Firebase FCM
    participant Bus as bus.bus (Realtime)
    participant RTC as discuss.channel.rtc.session
    actor Callee as Nguoi nhan

    Note over Caller,Callee: 1. Moi tham gia cuoc goi RTC (chong trung push)
    Caller->>Member: _rtc_invite_members(member_ids)
    Member->>CallDB: search(channel_id, state in ringing/connecting/connected, 25s)
    alt Da co phien goi mobile active trong 25s
        CallDB-->>Member: active_mobile_call
        Member->>Member: Bo qua FCM push lap
    else Chua co phien goi mobile active
        Member->>Notif: send_event(user_ids, event_type="incoming_call", exclude_user_id)
        Notif->>Notif: Tao log pending + Atomic State Claim (pending -> sending)
        Notif->>FCM: Gui High-Priority Push (post-commit thread)
        FCM-->>Callee: Hien thi thong bao cuoc goi den
    end

    Note over Caller,Callee: 2. Nguoi nhan tu choi hoac Nguoi goi huy loi moi
    alt Nguoi nhan tu choi (_rtc_leave_call khi was_invited=true)
        Callee->>Member: _rtc_leave_call()
        Member->>Bus: _sendmany(channel & partners, "discuss.channel.rtc.session/ended", state="rejected")
        Bus-->>Caller: Cap nhat trang thai bi tu choi
        Bus-->>Callee: Dong man hinh cuoc goi
    else Nguoi goi huy loi moi (_rtc_cancel_invitations)
        Caller->>Member: _rtc_cancel_invitations(member_ids)
        Member->>Bus: _sendmany(channel & partners, "discuss.channel.rtc.session/ended", state="rejected")
        Bus-->>Callee: Tat chuong / dong man hinh
    end

    Note over Caller,Callee: 3. Ket thuc phien goi (RTC Session unlink)
    Caller->>RTC: unlink()
    RTC->>Bus: _sendmany(channel & partners, "discuss.channel.rtc.session/ended", state="ended")
    Bus-->>Caller: Dong phien goi
    Bus-->>Callee: Dong phien goi

    Note over CallDB,CallDB: 4. Cron don dep phien treo (action_cleanup_transient_signaling)
    CallDB->>CallDB: ringing > 60s -> state="missed" (duration=0)
    CallDB->>CallDB: connecting/connected > 4h -> state="ended"

    Note over Caller,Callee: 5. Doi biet danh trong kenh (write custom_channel_name)
    Caller->>Member: write(custom_channel_name / nickname)
    Member->>Bus: _sendone / _bus_send("discuss.channel.member/nickname_updated", payload)
    Bus-->>Caller: Dong bo biet danh tuc thi
    Bus-->>Callee: Dong bo biet danh tuc thi
```
