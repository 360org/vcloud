import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../../../core/api/odoo_api_client.dart';
import '../../../core/api/odoo_session.dart';
import '../application/chat_v2_channels_controller.dart';

final odooBusServiceProvider = Provider<OdooBusService>((ref) {
  final service = OdooBusService();
  ref.onDispose(() {
    service.dispose();
  });
  return service;
});

/// Service kết nối và lắng nghe sự kiện từ Odoo Bus WebSocket (/websocket)
class OdooBusService {
  WebSocketChannel? _channel;
  StreamSubscription? _sub;
  bool _isConnected = false;
  Timer? _reconnectTimer;
  int _reconnectAttempts = 0;
  int _lastNotificationId = 0;
  bool _manualDisconnect = false;
  static const int _maxBackoffSeconds = 30;

  final Set<String> _subscribedChannels = {};

  final _peerNotificationController = StreamController<Map<String, dynamic>>.broadcast();
  final _callEndedController = StreamController<Map<String, dynamic>>.broadcast();
  final _incomingCallController = StreamController<Map<String, dynamic>>.broadcast();
  final _muteNotificationController = StreamController<Map<String, dynamic>>.broadcast();
  final _nicknameNotificationController = StreamController<Map<String, dynamic>>.broadcast();
  final _callAcceptedController = StreamController<Map<String, dynamic>>.broadcast();
  final _peerJoinedController = StreamController<Map<String, dynamic>>.broadcast();
  final _channelActivityHintController = StreamController<int?>.broadcast();

  Stream<Map<String, dynamic>> get onPeerNotification => _peerNotificationController.stream;
  Stream<Map<String, dynamic>> get onCallEnded => _callEndedController.stream;
  Stream<Map<String, dynamic>> get onIncomingCall => _incomingCallController.stream;
  Stream<Map<String, dynamic>> get onMuteNotification => _muteNotificationController.stream;
  Stream<Map<String, dynamic>> get onNicknameNotification => _nicknameNotificationController.stream;
  Stream<Map<String, dynamic>> get onCallAccepted => _callAcceptedController.stream;
  Stream<Map<String, dynamic>> get onPeerJoined => _peerJoinedController.stream;
  Stream<int?> get onChannelActivityHint => _channelActivityHintController.stream;
  bool get isConnected => _isConnected;

  /// Xây dựng URL WebSocket Bus tương thích các cổng gevent dev local và production
  static String buildWsUrl({
    required String baseUrl,
    required OdooSession session,
    String? version,
  }) {
    final uri = Uri.parse(baseUrl);
    final wsScheme = uri.scheme == 'https' ? 'wss' : 'ws';

    int? wsPort = uri.hasPort ? uri.port : null;
    if (wsPort != null && wsPort != 80 && wsPort != 443) {
      if (wsPort == 1900) {
        wsPort = 1972;
      } else if (wsPort == 1910) {
        wsPort = 1912;
      } else if (wsPort == 1700) {
        wsPort = 1772;
      } else if (wsPort >= 1400 && wsPort <= 1900 && wsPort % 100 == 0) {
        wsPort = wsPort + 72;
      }
    }
    final portSuffix = (wsPort != null && wsPort != 80 && wsPort != 443) ? ':$wsPort' : '';
    final dbParam = session.db.isNotEmpty ? '&db=${session.db}' : '';

    final isOdoo19 = (uri.hasPort && (uri.port == 1900 || uri.port == 1910 || uri.port == 1972)) ||
        baseUrl.contains('1900') ||
        baseUrl.contains(':1910') ||
        baseUrl.contains('1972') ||
        session.db.contains('19') ||
        session.db.contains('v19');
    final targetVersion = version ?? (isOdoo19 ? '19.0-2' : '17.0-3');

    return '$wsScheme://${uri.host}$portSuffix/websocket?access_token=${session.accessToken}$dbParam&version=$targetVersion';
  }

  /// Khởi tạo kết nối WebSocket Bus với Odoo 17/19
  Future<void> connect() async {
    if (_isConnected || _channel != null) return;

    final session = odooApiClient.session;
    if (session == null) return;
    _manualDisconnect = false;

    try {
      final base = odooApiClient.absoluteUrl('');
      final wsUrl = buildWsUrl(baseUrl: base, session: session);

      final channel = WebSocketChannel.connect(Uri.parse(wsUrl));
      _channel = channel;

      // 1. Tự động subscribe kênh thông báo của partner hiện tại
      final myPartnerId = session.partnerId;
      if (myPartnerId != null && myPartnerId > 0) {
        _subscribedChannels.add('res.partner_$myPartnerId');
      }

      // Chờ WebSocket bắt tay thành công trước khi đánh dấu _isConnected = true
      await channel.ready;
      if (_channel != channel) return;

      _isConnected = true;
      _reconnectAttempts = 0;

      // Gửi bản tin subscribe ban đầu
      _sendSubscribe();

      // 2. Lắng nghe luồng dữ liệu
      _sub = channel.stream.listen(
        (data) {
          _handleIncomingMessage(data);
        },
        onError: (err) {
          final safeErr = err
              .toString()
              .replaceAll(RegExp(r'access_token=[^&\s]+'), 'access_token=***REDACTED***')
              .replaceAll(RegExp(r'token=[^&\s]+'), 'token=***REDACTED***');
          debugPrint('[OdooBus] WebSocket error: $safeErr');
          _handleDisconnect();
        },
        onDone: () {
          debugPrint('[OdooBus] WebSocket closed');
          _handleDisconnect();
        },
      );
    } catch (e) {
      final safeErr = e
          .toString()
          .replaceAll(RegExp(r'access_token=[^&\s]+'), 'access_token=***REDACTED***')
          .replaceAll(RegExp(r'token=[^&\s]+'), 'token=***REDACTED***');
      debugPrint('[OdooBus] Failed to connect WebSocket: $safeErr');
      _handleDisconnect();
    }
  }

  /// Thêm phòng chat cần theo dõi realtime
  void subscribeChannel(int channelId) {
    if (channelId <= 0) return;
    final chName = 'discuss.channel_$channelId';
    if (_subscribedChannels.add(chName)) {
      _sendSubscribe();
    }
  }

  /// Đăng ký hàng loạt phòng chat (tối đa 50) trong 1 frame subscribe duy nhất
  void subscribeChannels(Iterable<int> channelIds, {int maxChannels = 50}) {
    bool changed = false;
    int count = 0;
    for (final channelId in channelIds) {
      if (channelId <= 0) continue;
      if (count >= maxChannels) break;
      count++;
      if (_subscribedChannels.add('discuss.channel_$channelId')) {
        changed = true;
      }
    }
    if (changed && _isConnected) {
      _sendSubscribe();
    }
  }

  /// Gửi bản tin đăng ký nhận notifications từ Odoo Bus
  void _sendSubscribe() {
    if (_channel == null) return;
    try {
      final msg = jsonEncode({
        'event_name': 'subscribe',
        'data': {
          'channels': _subscribedChannels.toList(),
          'last': _lastNotificationId,
        },
      });
      _channel!.sink.add(msg);
    } catch (_) {}
  }

  /// Xử lý bản tin nhận từ WebSocket Odoo Bus
  void _handleIncomingMessage(dynamic raw) {
    try {
      final text = raw is List<int> ? utf8.decode(raw) : raw.toString();
      final decoded = jsonDecode(text);

      if (decoded is List) {
        for (final item in decoded) {
          _processBusNotification(item);
        }
      } else if (decoded is Map) {
        _processBusNotification(decoded);
      }
    } catch (e) {
      debugPrint('[OdooBus] Error parsing message: $e');
    }
  }

  @visibleForTesting
  void processBusNotificationForTesting(dynamic item) {
    _processBusNotification(item);
  }

  void _processBusNotification(dynamic item) {
    if (item is! Map) return;

    final rawBusId = item['id'];
    final busId = rawBusId is num ? rawBusId.toInt() : int.tryParse(rawBusId?.toString() ?? '');
    if (busId != null && busId > _lastNotificationId) {
      _lastNotificationId = busId;
    }

    final type = item['type']?.toString();
    final payload = item['payload'];

    // Sự kiện Signaling RTC WebRTC P2P (hỗ trợ cả Odoo core và vmobile.call/signaling)
    if (type == 'discuss.channel.rtc.session/peer_notification' ||
        type == 'vmobile.call/signaling') {
      if (payload is Map) {
        _peerNotificationController.add(Map<String, dynamic>.from(payload));
      }
    }

    // Sự kiện Callee chấp nhận cuộc gọi (vmobile.call/accepted hoặc vmobile.call/connected)
    if (type == 'vmobile.call/accepted' || type == 'vmobile.call/connected') {
      if (payload is Map) {
        _callAcceptedController.add(Map<String, dynamic>.from(payload));
      }
    }

    // Sự kiện Cuộc gọi đến từ VMobile Backend
    if (type == 'vmobile.call/incoming') {
      if (payload is Map) {
        final chId = int.tryParse(payload['channel_id']?.toString() ?? '0') ?? 0;
        final callerId = int.tryParse(payload['caller_id']?.toString() ?? '0') ?? 0;
        final callerName = payload['caller_name']?.toString() ?? 'Đồng nghiệp';
        final callerAvatar = payload['caller_avatar']?.toString();
        final callId = int.tryParse(payload['call_id']?.toString() ?? payload['session_id']?.toString() ?? '0') ?? 0;
        final myPartnerId = odooApiClient.session?.partnerId;
        if (myPartnerId == null || callerId != myPartnerId) {
          _incomingCallController.add({
            'channel_id': chId,
            'caller_id': callerId,
            'caller_name': callerName,
            'caller_avatar': callerAvatar,
            'call_id': callId,
            'rtc_inviting_session_id': callId,
          });
        }
      }
    }

    // Sự kiện kênh kết thúc cuộc gọi (hỗ trợ cả VMobile format vmobile.call/ended & Odoo 17/19 Core discuss.channel.rtc.session/ended)
    if (type == 'discuss.channel.rtc.session/ended' || type == 'vmobile.call/ended') {
      if (payload is Map) {
        final chId = int.tryParse(payload['channel_id']?.toString() ?? '0') ?? 0;
        final sessionId = int.tryParse(
              payload['sessionId']?.toString() ??
              payload['call_id']?.toString() ??
              payload['session_id']?.toString() ??
              '0',
            ) ??
            0;
        final state = payload['state']?.toString() ?? 'ended';
        final reason = payload['reason']?.toString();
        _callEndedController.add({
          'channel_id': chId,
          'sessionId': sessionId,
          'call_id': sessionId,
          'state': state,
          if (reason != null && reason.isNotEmpty) 'reason': reason,
        });
      }
    }

    // Sự kiện Odoo Cập nhật RTC Sessions (Join phòng / Rời phòng / gác máy)
    if (type == 'discuss.channel/rtc_sessions_update' && payload is Map) {
      final chId = int.tryParse(payload['id']?.toString() ?? '0') ?? 0;
      final rtcSessions = payload['rtcSessions'];
      if (chId > 0 && rtcSessions is List) {
        for (final item in rtcSessions) {
          if (item is List && item.isNotEmpty) {
            final op = item[0]?.toString();
            if (op == 'DELETE') {
              debugPrint('📵 [OdooBus] Odoo 17 rtc_sessions_update DELETE kênh $chId -> Cuộc gọi kết thúc');
              _callEndedController.add({
                'channel_id': chId,
                'state': 'ended',
              });
              break;
            } else if (op == 'ADD') {
              debugPrint('👥 [OdooBus] rtc_sessions_update ADD kênh $chId');
              final data = item.length > 1 ? item[1] : null;
              _handleRtcSessionsAdd(chId, data);
            }
          }
        }
      }
    }

    // Sự kiện Mute Channel realtime (discuss.channel.member/mute hoặc mail.channel.member/mute)
    if (type == 'discuss.channel.member/mute' || type == 'mail.channel.member/mute') {
      if (payload is Map) {
        _handleMuteNotification(payload);
      }
    }

    // Sự kiện Biệt danh/Tên tùy chỉnh realtime
    if (type == 'discuss.channel.member/nickname_updated' ||
        type == 'mail.channel.member/nickname_updated' ||
        type == 'discuss.channel/renamed') {
      if (payload is Map) {
        _handleNicknameNotification(payload);
      }
    }

    // Sự kiện tin nhắn mới trên Discuss Channel (Odoo 17 & Odoo 19)
    if (type == 'discuss.channel/new_message') {
      int? chId;
      if (payload is Map) {
        chId = _extractChannelIdFromHintMap(payload);
        if (chId == null && payload['message'] is Map) {
          chId = _extractChannelIdFromMessageMap(payload['message'] as Map);
        }
      }
      _channelActivityHintController.add(chId);
    }

    // Sự kiện Mail Record Insert: Mời tham gia hoặc hủy/kết thúc cuộc gọi hoặc mute/nickname/tin nhắn mới (Odoo 19 & Odoo 17)
    if (type == 'mail.record/insert' && payload is Map) {
      _checkRtcInvitationInsert(payload);
      _checkRtcCallDelete(payload);
      _checkMemberMuteInsert(payload);
      _checkMemberNicknameInsert(payload);
      _checkRtcSessionInsert(payload);
      _checkMessageActivityInsert(payload);
    }
  }

  int? _parsePositiveInt(dynamic raw) {
    final val = raw is num ? raw.toInt() : int.tryParse(raw?.toString() ?? '');
    return (val != null && val > 0) ? val : null;
  }

  int? _extractChannelIdFromHintMap(Map map) {
    final ch = map['channel_id'] ?? map['channelId'] ?? map['channel'];
    if (ch is Map) {
      return _parsePositiveInt(ch['id']);
    }
    return _parsePositiveInt(ch) ?? _parsePositiveInt(map['id']);
  }

  int? _extractChannelIdFromMessageMap(Map msg, {int? fallbackChannelId}) {
    final thread = msg['thread'];
    if (thread is Map) {
      final threadId = _parsePositiveInt(thread['id']);
      if (threadId != null) return threadId;
    }
    final ch = msg['channel_id'] ?? msg['channelId'];
    if (ch is Map) {
      final cid = _parsePositiveInt(ch['id']);
      if (cid != null) return cid;
    } else if (ch != null) {
      final cid = _parsePositiveInt(ch);
      if (cid != null) return cid;
    }
    final resId = _parsePositiveInt(msg['res_id']);
    if (resId != null) return resId;
    return fallbackChannelId;
  }

  void _checkMessageActivityInsert(Map payload) {
    try {
      // Hỗ trợ cả Odoo 17 ('Message') và Odoo 19 ('mail.message')
      final rawMessages = payload['Message'] ?? payload['mail.message'];
      if (rawMessages == null) return;

      int? fallbackChannelId;
      final rawThreads = payload['Thread'] ?? payload['discuss.channel'];
      final threadList = rawThreads is List ? rawThreads : (rawThreads != null ? [rawThreads] : const []);
      for (final th in threadList) {
        if (th is Map) {
          final model = th['model']?.toString();
          if (model == null || model == 'discuss.channel' || model == 'mail.channel') {
            fallbackChannelId = _parsePositiveInt(th['id']);
            if (fallbackChannelId != null) break;
          }
        }
      }

      final msgList = rawMessages is List ? rawMessages : [rawMessages];
      if (msgList.isEmpty) return;

      for (final item in msgList) {
        if (item is! Map) {
          _channelActivityHintController.add(fallbackChannelId);
          return;
        }
        final thread = item['thread'];
        final model = (thread is Map ? thread['model'] : null)?.toString() ??
            item['model']?.toString();
        if (model != null &&
            model.isNotEmpty &&
            model != 'discuss.channel' &&
            model != 'mail.channel') {
          continue;
        }
        final chId = _extractChannelIdFromMessageMap(
          item,
          fallbackChannelId: fallbackChannelId,
        );
        _channelActivityHintController.add(chId);
      }
    } catch (e) {
      debugPrint('[OdooBus] Error checking message activity insert: $e');
    }
  }

  void _handleRtcSessionsAdd(int chId, dynamic data) {
    try {
      final list = data is List ? data : [data];
      for (final s in list) {
        if (s == null) continue;
        int sessionId = 0;
        if (s is Map) {
          sessionId = int.tryParse(s['id']?.toString() ?? s['sessionId']?.toString() ?? '0') ?? 0;
        } else if (s is num) {
          sessionId = s.toInt();
        }
        if (sessionId > 0) {
          _peerJoinedController.add({
            'channel_id': chId,
            'sessionId': sessionId,
          });
        }
      }
    } catch (e) {
      debugPrint('[OdooBus] Error handling rtc_sessions ADD: $e');
    }
  }

  void _checkRtcSessionInsert(Map payload) {
    try {
      final rtcSessions = payload['discuss.channel.rtc.session'] ?? payload['RtcSession'];
      if (rtcSessions == null) return;
      final list = rtcSessions is List ? rtcSessions : [rtcSessions];
      final myPartnerId = odooApiClient.session?.partnerId;

      for (final s in list) {
        if (s is! Map) continue;
        final sessionId = int.tryParse(s['id']?.toString() ?? s['sessionId']?.toString() ?? '0') ?? 0;
        if (sessionId <= 0) continue;

        final pid = int.tryParse((s['partner_id'] is Map ? s['partner_id']['id'] : s['partner_id'])?.toString() ?? '0') ?? 0;
        if (myPartnerId != null && pid > 0 && pid == myPartnerId) {
          continue;
        }

        final ch = s['channel_id'] ?? s['channelId'] ?? s['channel'];
        final chId = int.tryParse((ch is Map ? ch['id'] : ch)?.toString() ?? '0') ?? 0;

        _peerJoinedController.add({
          'channel_id': chId,
          'sessionId': sessionId,
        });
      }
    } catch (e) {
      debugPrint('[OdooBus] Error checking RTC session insert: $e');
    }
  }

  void _handleNicknameNotification(Map payload) {
    try {
      final chId = int.tryParse(
            payload['channel_id']?.toString() ??
            (payload['channel'] is Map ? payload['channel']['id']?.toString() : null) ??
            payload['id']?.toString() ??
            '0',
          ) ??
          0;
      if (chId <= 0) return;

      final partnerId = int.tryParse(
            (payload['partner_id'] is Map ? payload['partner_id']['id'] : payload['partner_id'])?.toString() ??
            (payload['persona'] is Map && payload['persona']['partner'] is Map
                ? payload['persona']['partner']['id']?.toString()
                : null) ??
            '0',
          ) ??
          0;

      final memberId = int.tryParse(
            payload['member_id']?.toString() ??
            payload['memberId']?.toString() ??
            '0',
          ) ??
          0;

      final nickname = (payload['nickname'] ??
              payload['custom_channel_name'] ??
              payload['custom_name'] ??
              payload['name'])
          ?.toString() ??
          '';

      debugPrint('🏷️ [OdooBus] Nickname notification: channel=$chId, partner=$partnerId, member=$memberId, nickname=$nickname');

      if (nickname.isNotEmpty) {
        ChatV2ChannelLocalCache.setCustomNickname(chId.toString(), nickname);
      }

      _nicknameNotificationController.add({
        'channel_id': chId,
        'partner_id': partnerId,
        'member_id': memberId,
        'nickname': nickname,
        'custom_channel_name': nickname,
      });
    } catch (e) {
      debugPrint('[OdooBus] Error handling nickname notification: $e');
    }
  }

  void _checkMemberNicknameInsert(Map payload) {
    try {
      final members = payload['discuss.channel.member'] ??
          payload['mail.channel.member'] ??
          payload['ThreadMember'];
      if (members is! List) return;

      for (final m in members) {
        if (m is! Map) continue;
        if (m.containsKey('custom_channel_name') || m.containsKey('nickname')) {
          _handleNicknameNotification(m);
        }
      }
    } catch (e) {
      debugPrint('[OdooBus] Error checking member nickname insert: $e');
    }
  }

  void _handleMuteNotification(Map payload) {
    try {
      final chId = int.tryParse(
            payload['channel_id']?.toString() ??
            (payload['channel'] is Map ? payload['channel']['id']?.toString() : null) ??
            payload['id']?.toString() ??
            '0',
          ) ??
          0;
      if (chId <= 0) return;

      final muteUntil = payload['mute_until_dt'];
      final isMuted = payload['is_muted'] == true ||
          (muteUntil != null && muteUntil != false && muteUntil.toString().isNotEmpty);

      debugPrint('🔕 [OdooBus] Mute notification: channel=$chId, isMuted=$isMuted, until=$muteUntil');
      ChatV2ChannelLocalCache.setUserMuted(chId.toString(), isMuted);

      _muteNotificationController.add({
        'channel_id': chId,
        'is_muted': isMuted,
        'mute_until_dt': muteUntil?.toString(),
      });
    } catch (e) {
      debugPrint('[OdooBus] Error handling mute notification: $e');
    }
  }

  void _checkMemberMuteInsert(Map payload) {
    try {
      final members = payload['discuss.channel.member'] ?? payload['mail.channel.member'] ?? payload['ThreadMember'];
      if (members is! List) return;

      final myPartnerId = odooApiClient.session?.partnerId;

      for (final m in members) {
        if (m is! Map) continue;
        final partnerId = int.tryParse(
          (m['partner_id'] is Map ? m['partner_id']['id'] : m['partner_id'])?.toString() ??
          (m['persona'] is Map && m['persona']['partner'] is Map ? m['persona']['partner']['id'] : null)?.toString() ??
          '0',
        );

        if (myPartnerId != null && partnerId != null && partnerId > 0 && partnerId != myPartnerId) {
          continue;
        }

        if (m.containsKey('mute_until_dt')) {
          final chId = int.tryParse(
            (m['channel_id'] is Map ? m['channel_id']['id'] : m['channel_id'])?.toString() ??
            (m['channel'] is Map ? m['channel']['id'] : m['channel'])?.toString() ??
            '0',
          ) ?? 0;

          if (chId > 0) {
            final muteUntil = m['mute_until_dt'];
            final isMuted = muteUntil != null && muteUntil != false && muteUntil.toString().isNotEmpty;
            debugPrint('🔕 [OdooBus] Member mute insert: channel=$chId, isMuted=$isMuted, until=$muteUntil');
            ChatV2ChannelLocalCache.setUserMuted(chId.toString(), isMuted);
            _muteNotificationController.add({
              'channel_id': chId,
              'is_muted': isMuted,
              'mute_until_dt': muteUntil?.toString(),
            });
          }
        }
      }
    } catch (e) {
      debugPrint('[OdooBus] Error checking member mute insert: $e');
    }
  }

  void _checkRtcCallDelete(Map payload) {
    try {
      // 1. Hỗ trợ Odoo 17 Thread format
      final threadData = payload['Thread'];
      if (threadData != null) {
        final threadList = threadData is List ? threadData : [threadData];
        for (final th in threadList) {
          if (th is! Map) continue;
          final chId = int.tryParse(th['id']?.toString() ?? '0') ?? 0;
          if (chId <= 0) continue;

          // Odoo 17: rtcInvitingSession set to false -> Bị hủy / từ chối
          if (th.containsKey('rtcInvitingSession') && th['rtcInvitingSession'] == false) {
            debugPrint('📵 [OdooBus] Odoo 17 rtcInvitingSession false kênh $chId -> Cuộc gọi bị từ chối');
            final reason = th['reason']?.toString() ?? payload['reason']?.toString();
            _callEndedController.add({
              'channel_id': chId,
              'state': 'rejected',
              if (reason != null && reason.isNotEmpty) 'reason': reason,
            });
            continue;
          }

          // Odoo 17: invitedMembers chứa [('DELETE', ...)]
          final invited = th['invitedMembers'];
          if (invited is List) {
            for (final inv in invited) {
              if (inv is List && inv.isNotEmpty && inv[0] == 'DELETE') {
                debugPrint('📵 [OdooBus] Odoo 17 DELETE invitedMembers kênh $chId -> Cuộc gọi bị từ chối');
                final reason = (inv.length > 2 && inv[2] is Map && inv[2]['reason'] != null)
                    ? inv[2]['reason'].toString()
                    : (th['reason']?.toString() ?? payload['reason']?.toString());
                _callEndedController.add({
                  'channel_id': chId,
                  'state': 'rejected',
                  if (reason != null && reason.isNotEmpty) 'reason': reason,
                });
                break;
              }
            }
          }
        }
      }

      // 2. Hỗ trợ Odoo 19 discuss.channel format
      final channels = payload['discuss.channel'];
      if (channels is! List) return;

      for (final ch in channels) {
        if (ch is! Map) continue;
        final chId = int.tryParse(ch['id']?.toString() ?? '0') ?? 0;
        if (chId <= 0) continue;

        // 1. Kiểm tra invited_member_ids bị DELETE -> Đối phương từ chối / hủy lời mời
        final invited = ch['invited_member_ids'];
        if (invited is List) {
          for (final inv in invited) {
            if (inv is List && inv.isNotEmpty && inv[0] == 'DELETE') {
              debugPrint('📵 [OdooBus] Nhận DELETE invited_member_ids kênh $chId -> Cuộc gọi bị từ chối');
              final reason = (inv.length > 2 && inv[2] is Map && inv[2]['reason'] != null)
                  ? inv[2]['reason'].toString()
                  : (ch['reason']?.toString() ?? payload['reason']?.toString());
              _callEndedController.add({
                'channel_id': chId,
                'state': 'rejected',
                if (reason != null && reason.isNotEmpty) 'reason': reason,
              });
              break;
            }
          }
        }

        // 2. Kiểm tra rtc_session_ids bị DELETE -> Thành viên rời cuộc gọi
        final rtcSessions = ch['rtc_session_ids'];
        if (rtcSessions is List) {
          for (final rtc in rtcSessions) {
            if (rtc is List && rtc.isNotEmpty && rtc[0] == 'DELETE') {
              debugPrint('📵 [OdooBus] Nhận DELETE rtc_session_ids kênh $chId -> Cuộc gọi kết thúc');
              _callEndedController.add({
                'channel_id': chId,
                'state': 'ended',
              });
              break;
            }
          }
        }
      }
    } catch (e) {
      debugPrint('[OdooBus] Error checking RTC call delete: $e');
    }
  }

  void _checkRtcInvitationInsert(Map payload) {
    try {
      // 1. Hỗ trợ Odoo 17 Thread format
      final threadData = payload['Thread'];
      if (threadData != null) {
        final threadList = threadData is List ? threadData : [threadData];
        for (final th in threadList) {
          if (th is! Map) continue;
          final invSession = th['rtcInvitingSession'];
          if (invSession is Map && invSession['id'] != null) {
            final chId = int.tryParse(th['id']?.toString() ?? '0') ?? 0;
            final invId = int.tryParse(invSession['id'].toString()) ?? 0;
            if (chId > 0 && invId > 0) {
              String callerName = 'Đồng nghiệp';
              String? callerAvatar;
              int callerPartnerId = 0;

              final member = invSession['channelMember'];
              if (member is Map) {
                final persona = member['persona'];
                if (persona is Map && persona['partner'] is Map) {
                  final partner = persona['partner'] as Map;
                  callerPartnerId = int.tryParse(partner['id']?.toString() ?? '0') ?? 0;
                  callerName = partner['name']?.toString() ?? callerName;
                  if (callerPartnerId > 0) {
                    callerAvatar = '/api/v1/mobile/avatar/res.partner/$callerPartnerId?field=avatar_128';
                  }
                }
              }

              final myPartnerId = odooApiClient.session?.partnerId;
              if (myPartnerId == null || callerPartnerId != myPartnerId) {
                _incomingCallController.add({
                  'channel_id': chId,
                  'caller_id': callerPartnerId,
                  'caller_name': callerName,
                  'caller_avatar': callerAvatar,
                  'rtc_inviting_session_id': invId,
                });
                return;
              }
            }
          }
        }
      }

      // 2. Hỗ trợ Odoo 19 discuss.channel.member format
      final members = payload['discuss.channel.member'];
      if (members is! List) return;

      int channelId = 0;
      int rtcInvitingSessionId = 0;
      int callerPartnerId = 0;

      for (final m in members) {
        if (m is! Map) continue;
        if (m['rtc_inviting_session_id'] != null) {
          final invId = int.tryParse(m['rtc_inviting_session_id'].toString()) ?? 0;
          if (invId > 0) {
            rtcInvitingSessionId = invId;
            final ch = m['channel_id'];
            if (ch is Map && ch['id'] != null) {
              channelId = int.tryParse(ch['id'].toString()) ?? 0;
            } else if (ch is num) {
              channelId = ch.toInt();
            }
          }
        }
      }

      if (channelId > 0) {
        // Tìm thông tin caller partner từ danh sách partners
        String callerName = 'Đồng nghiệp';
        String? callerAvatar;
        final partners = payload['res.partner'];
        if (partners is List) {
          for (final p in partners) {
            if (p is Map && p['name'] != null) {
              final pid = int.tryParse(p['id']?.toString() ?? '0') ?? 0;
              // Nếu partner không phải chính user hiện tại
              final myPartnerId = odooApiClient.session?.partnerId;
              if (myPartnerId == null || pid != myPartnerId) {
                callerPartnerId = pid;
                callerName = p['name'].toString();
                callerAvatar = '/api/v1/mobile/avatar/res.partner/$pid?field=avatar_128';
                break;
              }
            }
          }
        }

        _incomingCallController.add({
          'channel_id': channelId,
          'caller_id': callerPartnerId,
          'caller_name': callerName,
          'caller_avatar': callerAvatar,
          'rtc_inviting_session_id': rtcInvitingSessionId,
        });
      }
    } catch (e) {
      debugPrint('[OdooBus] Error checking RTC invitation: $e');
    }
  }

  void _handleDisconnect() {
    _isConnected = false;
    _channel = null;
    _sub?.cancel();
    _sub = null;

    // Tự động kết nối lại với exponential backoff có trần 30s (không bỏ cuộc vĩnh viễn)
    _reconnectTimer?.cancel();
    if (_manualDisconnect || odooApiClient.session == null) return;
    _reconnectAttempts++;
    final exp = (_reconnectAttempts - 1).clamp(0, 4);
    final delaySeconds = (2 << exp).clamp(2, _maxBackoffSeconds);
    _reconnectTimer = Timer(Duration(seconds: delaySeconds), () {
      if (!_manualDisconnect && odooApiClient.session != null) {
        connect();
      }
    });
  }

  void disconnect() {
    _manualDisconnect = true;
    _reconnectTimer?.cancel();
    _reconnectAttempts = 0;
    _lastNotificationId = 0;
    _isConnected = false;
    _sub?.cancel();
    _sub = null;
    _channel?.sink.close();
    _channel = null;
    _subscribedChannels.clear();
  }

  void dispose() {
    disconnect();
    _peerNotificationController.close();
    _callEndedController.close();
    _incomingCallController.close();
    _muteNotificationController.close();
    _nicknameNotificationController.close();
    _callAcceptedController.close();
    _peerJoinedController.close();
    _channelActivityHintController.close();
  }
}
