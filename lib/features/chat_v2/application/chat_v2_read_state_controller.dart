import 'dart:async';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/chat_v2_repository.dart';
import 'chat_v2_channels_controller.dart';

/// Quản lý trạng thái đã đọc / chưa đọc của từng cuộc trò chuyện
final chatV2ReadStateProvider =
    NotifierProvider<ChatV2ReadStateNotifier, Map<String, DateTime>>(
  ChatV2ReadStateNotifier.new,
);

class ChatV2ReadStateNotifier extends Notifier<Map<String, DateTime>> {
  static final Map<String, DateTime> _memoryCache = {};
  static final Set<String> _serverAnchoredChannels = {};

  /// Xóa sạch bộ nhớ đệm trạng thái đã đọc trong RAM khi logout / switch user (Protocol V2.1).
  static void clearMemoryCache() {
    _memoryCache.clear();
    _serverAnchoredChannels.clear();
  }

  @override
  Map<String, DateTime> build() {
    return _memoryCache;
  }

  /// Đánh dấu kênh đã được xem.
  /// Ưu tiên [lastMessageDate] từ server làm mốc so sánh để triệt tiêu lệch đồng hồ thiết bị vs server.
  void markChannelAsRead(String channelId, {DateTime? lastMessageDate}) {
    final anchor = lastMessageDate ?? DateTime.now();
    if (lastMessageDate != null) {
      _serverAnchoredChannels.add(channelId);
    } else {
      _serverAnchoredChannels.remove(channelId);
    }
    final updated = {
      ...state,
      channelId: anchor,
    };
    _memoryCache[channelId] = anchor;
    state = updated;

    // Cập nhật tức thì local cache channels
    ChatV2ChannelLocalCache.markChannelAsRead(channelId);

    // Đồng bộ lên Odoo Backend (background)
    unawaited(() async {
      try {
        await ref.read(chatV2RepositoryProvider).markAsRead(channelId);
      } catch (_) {}
    }());
  }

  /// Đánh dấu kênh chưa đọc (chuyển sang trạng thái chưa đọc)
  void markChannelAsUnread(String channelId) {
    final epoch = DateTime.fromMillisecondsSinceEpoch(0);
    _serverAnchoredChannels.remove(channelId);
    _memoryCache[channelId] = epoch;
    state = {
      ...state,
      channelId: epoch,
    };
    ChatV2ChannelLocalCache.markChannelAsUnread(channelId);
  }

  /// Kiểm tra xem kênh có tin nhắn chưa đọc hay không
  bool isChannelUnread({
    required String channelId,
    required int serverUnreadCount,
    required DateTime? lastMessageDate,
  }) {
    final lastSeen = state[channelId] ?? _memoryCache[channelId];

    // 1. Ưu tiên Local State: Nếu đã click xem trong phiên làm việc này
    if (lastSeen != null) {
      if (lastMessageDate != null) {
        final isServerAnchor = _serverAnchoredChannels.contains(channelId);
        // Nếu mốc seen lấy từ server -> so sánh trực tiếp (không bị lệch đồng hồ điện thoại).
        // Nếu fallback lấy từ DateTime.now() local -> giữ buffer 2s như cũ.
        final threshold = isServerAnchor
            ? lastSeen.toUtc()
            : lastSeen.toUtc().add(const Duration(seconds: 2));
        if (lastMessageDate.toUtc().isAfter(threshold)) {
          return true;
        }
      } else if (lastSeen.millisecondsSinceEpoch == 0 && serverUnreadCount > 0) {
        return true;
      }
      // Nếu tin nhắn cuối đã cũ hơn hoặc bằng thời điểm mình xem -> Chắc chắn ĐÃ ĐỌC
      return false;
    }

    // 2. Nếu chưa từng click xem trong phiên này, tin cậy vào Server
    if (serverUnreadCount > 0) return true;

    return false;
  }
}

/// Quản lý tin nhắn cuối do chính mình gửi đi trong phiên làm việc
final chatV2LastSentTrackerProvider =
    NotifierProvider<ChatV2LastSentTrackerNotifier, Map<String, String>>(
  ChatV2LastSentTrackerNotifier.new,
);

class ChatV2LastSentTrackerNotifier extends Notifier<Map<String, String>> {
  @override
  Map<String, String> build() => {};

  void recordSent(String channelId, String messageText) {
    state = {
      ...state,
      channelId: messageText,
    };
  }

  void clear(String channelId) {
    if (state.containsKey(channelId)) {
      final copy = Map<String, String>.from(state)..remove(channelId);
      state = copy;
    }
  }
}
