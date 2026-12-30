import 'dart:async';
import 'dart:convert';
import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'dart:io';
import 'package:path_provider/path_provider.dart';

import '../../../core/api/odoo_api_client.dart';
import '../../../core/utils/app_lifecycle_manager.dart';
import '../../auth/application/auth_controller.dart';
import '../../../core/utils/local_attachment_cache.dart';
import '../domain/models/chat_v2_poll_model.dart';
import '../data/chat_v2_realtime_service.dart';
import '../data/chat_v2_repository.dart';
import '../data/odoo_bus_service.dart';
import '../data/models/chat_v2_message.dart';
import '../data/models/chat_v2_reaction.dart';
import '../presentation/widgets/chat_v2_message_item.dart';
import 'chat_v2_channels_controller.dart';
import 'chat_v2_read_state_controller.dart';

final chatV2MessagesProvider = AutoDisposeAsyncNotifierProviderFamily<
    ChatV2MessagesNotifier, List<ChatV2Message>, String>(
  ChatV2MessagesNotifier.new,
);

final chatV2ChannelAccessDeniedProvider =
    StateProvider.autoDispose.family<bool, String>((ref, channelId) => false);

final chatV2PinnedMessagesProvider = AutoDisposeAsyncNotifierProviderFamily<
    ChatV2PinnedMessagesNotifier, List<ChatV2Message>, String>(
  ChatV2PinnedMessagesNotifier.new,
);

class ChatV2PinnedMessagesNotifier
    extends AutoDisposeFamilyAsyncNotifier<List<ChatV2Message>, String> {
  @override
  FutureOr<List<ChatV2Message>> build(String arg) async {
    final channelId = arg;
    final repo = ref.watch(chatV2RepositoryProvider);
    final user = ref.watch(authControllerProvider).valueOrNull;
    final meta = user?.userMetadata;
    final partnerId = meta?['partner_id']?.toString() ??
        meta?['partner']?['id']?.toString();
    final userId = user?.id;

    try {
      final list = await repo.getPinnedMessages(
        channelId,
        currentPartnerId: partnerId,
        currentUserId: userId,
      );
      return list;
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[ChatV2PinnedMessagesNotifier] build error: $e');
      }
      return const [];
    }
  }

  void updatePinned(List<ChatV2Message> list) {
    state = AsyncData(list);
  }

  void addOrUpdatePin(ChatV2Message message) {
    final current = state.valueOrNull ?? [];
    final filtered = current.where((m) => m.id != message.id).toList();
    state = AsyncData([message, ...filtered]);
  }

  void removePin(String messageId) {
    final current = state.valueOrNull ?? [];
    state = AsyncData(current.where((m) => m.id != messageId).toList());
  }
}

class ChatV2MessageLocalCache {
  static final Map<String, Map<String, ChatV2Message>> _cache = {};
  static final Map<String, Map<String, int>> _insertSeq = {};
  static int _seqCounter = 0;
  static final Map<String, Timer> _persistTimers = {};
  static bool _initialized = false;
  static Directory? _cacheDir;
  static String _activeScope = '';
  static const int _maxEagerChannelsOnStartup = 30;
  static const Duration _persistDebounce = Duration(milliseconds: 400);

  /// Kiểm tra tin nhắn tạm temp_* đã quá hạn (TTL 5 phút) để dọn dẹp khỏi cache
  static bool isStaleTempMessage(
    ChatV2Message m, {
    Duration ttl = const Duration(minutes: 5),
  }) {
    if (!m.id.startsWith('temp_')) return false;
    final now = DateTime.now();
    final created = m.createdAt;
    if (created != null) {
      return now.difference(created) > ttl;
    }
    final parts = m.id.split('_');
    final ts = int.tryParse(parts.last);
    if (ts != null && ts > 1000000000000) {
      return now.difference(DateTime.fromMillisecondsSinceEpoch(ts)) > ttl;
    }
    return false;
  }

  static Future<void> init({String? db, String? userId}) async {
    final session = odooApiClient.session;
    final currentDb = db ?? session?.db ?? '';
    final currentUid = userId ?? session?.uid.toString() ?? '';
    final newScope = currentDb.isNotEmpty ? '${currentDb}_$currentUid' : 'global';

    if (_initialized && _activeScope == newScope) return;

    _activeScope = newScope;
    _cache.clear();

    if (kIsWeb) {
      _initialized = true;
      return;
    }
    try {
      final stopwatch = Stopwatch()..start();
      final docDir = await getApplicationDocumentsDirectory();
      _cacheDir = Directory('${docDir.path}/chat_v2_messages/$_activeScope');
      if (!await _cacheDir!.exists()) {
        await _cacheDir!.create(recursive: true);
      }

      final entities = await _cacheDir!.list().toList();
      final jsonFiles = entities
          .whereType<File>()
          .where((f) => f.path.endsWith('.json'))
          .toList();
      // Chỉ nạp sẵn 30 kênh hoạt động gần nhất khi mở app để giảm RAM và tăng tốc khởi động
      if (jsonFiles.length > _maxEagerChannelsOnStartup) {
        final modifiedByPath = <String, DateTime>{};
        for (final f in jsonFiles) {
          try {
            modifiedByPath[f.path] = (await f.stat()).modified;
          } catch (_) {
            modifiedByPath[f.path] = DateTime.fromMillisecondsSinceEpoch(0);
          }
        }
        jsonFiles.sort((a, b) {
          final ma = modifiedByPath[a.path] ?? DateTime.fromMillisecondsSinceEpoch(0);
          final mb = modifiedByPath[b.path] ?? DateTime.fromMillisecondsSinceEpoch(0);
          return mb.compareTo(ma);
        });
      }
      final eagerFiles = jsonFiles.take(_maxEagerChannelsOnStartup);
      int totalMessagesLoaded = 0;
      for (final file in eagerFiles) {
        final channelId = file.path.split(RegExp(r'[/\\]')).last.replaceAll('.json', '');
        try {
          final content = await file.readAsString();
          final List<dynamic> jsonList = jsonDecode(content);
          final messages = jsonList
              .map((e) => ChatV2Message.fromMap(e as Map<String, dynamic>, currentUserId: null))
              .where((m) => !isStaleTempMessage(m))
              .toList();

          final map = <String, ChatV2Message>{};
          for (final m in messages.take(_maxMessagesPerChannel)) {
            map[m.id] = m;
          }
          _cache[channelId] = map;
          totalMessagesLoaded += map.length;
          if (messages.length < jsonList.length) {
            _persist(channelId);
          }
        } catch (e) {
          debugPrint('Error loading chat messages for channel $channelId: $e');
        }
      }
      stopwatch.stop();
      debugPrint('🕒 [PERF] ChatV2MessageLocalCache.init() loaded $totalMessagesLoaded messages for $_activeScope in ${stopwatch.elapsedMilliseconds}ms');
      _initialized = true;
    } catch (e) {
      debugPrint('Error init ChatV2MessageLocalCache: $e');
    }
  }

  /// Lazy-load cache đĩa cho 1 kênh cụ thể nếu chưa nằm trong top 30 đã nạp sẵn khi khởi động
  static Future<void> ensureChannelLoaded(String channelId) async {
    if (!_initialized || _cacheDir == null || kIsWeb) return;
    if (_cache.containsKey(channelId)) return;
    final file = File('${_cacheDir!.path}/$channelId.json');
    if (!await file.exists()) return;
    try {
      final content = await file.readAsString();
      final List<dynamic> jsonList = jsonDecode(content);
      final messages = jsonList
          .map((e) => ChatV2Message.fromMap(e as Map<String, dynamic>, currentUserId: null))
          .where((m) => !isStaleTempMessage(m))
          .toList();
      final map = <String, ChatV2Message>{};
      for (final m in messages.take(_maxMessagesPerChannel)) {
        map[m.id] = m;
      }
      _cache[channelId] = map;
    } catch (e) {
      debugPrint('Error lazy-loading chat messages for channel $channelId: $e');
    }
  }

  /// Trả về tin nhắn mới nhất của kênh bằng quét tuyến tính O(N) — không copy/sort toàn bộ danh sách
  static ChatV2Message? getLatestMessage(String channelId) {
    final map = _cache[channelId];
    if (map == null || map.isEmpty) return null;
    ChatV2Message? latest;
    DateTime? latestTime;
    for (final m in map.values) {
      if (isStaleTempMessage(m)) continue;
      final t = m.createdAt ?? DateTime.fromMillisecondsSinceEpoch(0);
      if (latest == null || t.isAfter(latestTime!)) {
        latest = m;
        latestTime = t;
      }
    }
    return latest;
  }

  static List<ChatV2Message>? get(String channelId) {
    final map = _cache[channelId];
    if (map == null || map.isEmpty) return null;
    final seqMap = _insertSeq[channelId];
    return map.values.where((m) => !isStaleTempMessage(m)).toList()..sort((a, b) {
      final aTime = a.createdAt ?? DateTime.fromMillisecondsSinceEpoch(0);
      final bTime = b.createdAt ?? DateTime.fromMillisecondsSinceEpoch(0);
      final cmp = bTime.compareTo(aTime);
      if (cmp != 0) return cmp;
      return (seqMap?[b.id] ?? 0).compareTo(seqMap?[a.id] ?? 0);
    });
  }

  static void _persist(String channelId) {
    if (!_initialized || _cacheDir == null || kIsWeb) return;
    _persistTimers[channelId]?.cancel();
    _persistTimers[channelId] = Timer(_persistDebounce, () async {
      _persistTimers.remove(channelId);
      if (!_initialized || _cacheDir == null || kIsWeb) return;
      try {
        final messages = (get(channelId) ?? []).where((m) => !isStaleTempMessage(m)).toList();
        final file = File('${_cacheDir!.path}/$channelId.json');
        final jsonStr = jsonEncode(messages.map((m) => m.toMap()).toList());
        await file.writeAsString(jsonStr);
      } catch (e) {
        debugPrint('Error persisting chat messages: $e');
      }
    });
  }

  static void _enforceChannelCap(String channelId, Map<String, ChatV2Message> map) {
    if (map.length <= _maxMessagesPerChannel) return;
    final seqMap = _insertSeq[channelId];
    final sorted = map.values.toList()
      ..sort((a, b) {
        final cmp = (b.createdAt ?? DateTime.fromMillisecondsSinceEpoch(0))
            .compareTo(a.createdAt ?? DateTime.fromMillisecondsSinceEpoch(0));
        if (cmp != 0) return cmp;
        return (seqMap?[b.id] ?? 0).compareTo(seqMap?[a.id] ?? 0);
      });
    final keepIds = sorted.take(_maxMessagesPerChannel).map((m) => m.id).toSet();
    map.removeWhere((id, _) => !keepIds.contains(id));
    seqMap?.removeWhere((id, _) => !keepIds.contains(id));
  }

  static const int _maxMessagesPerChannel = 200;

  static void set(String channelId, List<ChatV2Message> messages, {bool persist = true}) {
    final map = <String, ChatV2Message>{};
    for (final m in messages) {
      if (!isStaleTempMessage(m)) {
        map[m.id] = m;
      }
    }
    // Keep only the most recent _maxMessagesPerChannel messages (by createdAt descending)
    final sorted = map.values.toList()
      ..sort((a, b) => (b.createdAt ?? DateTime.fromMillisecondsSinceEpoch(0))
          .compareTo(a.createdAt ?? DateTime.fromMillisecondsSinceEpoch(0)));
    final trimmed = sorted.take(_maxMessagesPerChannel).toList();
    final trimmedMap = <String, ChatV2Message>{};
    for (final m in trimmed) {
      trimmedMap[m.id] = m;
    }
    _cache[channelId] = trimmedMap;
    if (persist) _persist(channelId);
  }

  static void prepend(String channelId, ChatV2Message msg, {bool persist = true}) {
    final map = _cache[channelId];
    final seqMap = _insertSeq.putIfAbsent(channelId, () => <String, int>{});
    seqMap[msg.id] = ++_seqCounter;
    if (map == null) {
      _cache[channelId] = {msg.id: msg};
    } else {
      final next = {msg.id: msg, ...map};
      _enforceChannelCap(channelId, next);
      _cache[channelId] = next;
    }
    if (persist) _persist(channelId);
  }

  static void append(String channelId, ChatV2Message msg, {bool persist = true}) {
    final map = _cache.putIfAbsent(channelId, () => <String, ChatV2Message>{});
    final seqMap = _insertSeq.putIfAbsent(channelId, () => <String, int>{});
    seqMap[msg.id] = ++_seqCounter;
    map[msg.id] = msg;
    _enforceChannelCap(channelId, map);
    if (persist) _persist(channelId);
  }

  static void removeMessage(String channelId, String messageId, {bool persist = true}) {
    final map = _cache[channelId];
    if (map != null && map.containsKey(messageId)) {
      map.remove(messageId);
      _insertSeq[channelId]?.remove(messageId);
      if (persist) _persist(channelId);
    }
  }

  static void remove(String channelId) {
    _persistTimers.remove(channelId)?.cancel();
    _cache.remove(channelId);
    _insertSeq.remove(channelId);
    final dir = _cacheDir;
    if (_initialized && dir != null && !kIsWeb) {
      unawaited(() async {
        try {
          final file = File('${dir.path}/$channelId.json');
          if (await file.exists()) await file.delete();
        } catch (_) {}
      }());
    }
  }

  static void clear() {
    for (final timer in _persistTimers.values) {
      timer.cancel();
    }
    _persistTimers.clear();
    _cache.clear();
    _insertSeq.clear();
    _initialized = false;
    _activeScope = '';
    final oldDir = _cacheDir;
    _cacheDir = null;
    if (oldDir != null && !kIsWeb) {
      unawaited(() async {
        try {
          if (!await oldDir.exists()) return;
          Directory target = oldDir;
          try {
            final trashPath =
                '${oldDir.path}.trash_${DateTime.now().microsecondsSinceEpoch}';
            target = await oldDir.rename(trashPath);
          } catch (_) {}
          if (await target.exists()) {
            await target.delete(recursive: true);
          }
        } catch (_) {}
      }());
    }
  }
}

class ChatV2MessagesNotifier
    extends AutoDisposeFamilyAsyncNotifier<List<ChatV2Message>, String> {
  Timer? _pollingTimer;
  Timer? _busActivityDebounceTimer;
  StreamSubscription? _wsSub;
  StreamSubscription? _busNicknameSub;
  StreamSubscription? _busActivityHintSub;
  DateTime _lastActiveTime = DateTime.now();
  bool _isDisposed = false;

  @override
  FutureOr<List<ChatV2Message>> build(String arg) async {
    debugPrint('🟢 [TRACE] ChatV2MessagesNotifier.build() START - channel: $arg');
    _isDisposed = false;
    _lastActiveTime = DateTime.now();
    final channelId = arg;
    final repo = ref.watch(chatV2RepositoryProvider);
    final user = ref.watch(authControllerProvider).valueOrNull;
    final realtime = ref.watch(chatV2RealtimeServiceProvider);
    final busService = ref.watch(odooBusServiceProvider);

    final currentDb = odooApiClient.session?.db;
    final currentUid = user?.id ?? odooApiClient.session?.uid.toString();
    await ChatV2MessageLocalCache.init(db: currentDb, userId: currentUid);
    await ChatV2MessageLocalCache.ensureChannelLoaded(channelId);

    final meta = user?.userMetadata;
    final partnerId = meta?['partner_id']?.toString() ??
        meta?['partner']?['id']?.toString();
    final userId = user?.id;

    // Tự động đánh dấu đã đọc an toàn ngầm
    unawaited(repo.markAsRead(channelId).catchError((_) {}));

    // Lắng nghe tin nhắn Realtime qua WebSocket
    _wsSub?.cancel();
    _wsSub = realtime.onMessageReceived.listen((newMsg) {
      if (newMsg.channelId == channelId) {
        _lastActiveTime = DateTime.now();
        ChatV2MessageLocalCache.prepend(channelId, newMsg);
        final currentList = state.valueOrNull ?? const [];
        if (!currentList.any((m) => m.id == newMsg.id)) {
          final merged = _mergeMessages(currentList, [newMsg]);
          state = AsyncData(merged);
        }
        _scheduleNextPoll(const Duration(milliseconds: 2000));
      }
    });

    // Lắng nghe sự kiện cập nhật Biệt danh realtime từ Odoo Bus
    _busNicknameSub?.cancel();
    _busNicknameSub = busService.onNicknameNotification.listen((data) {
      if (_isDisposed) return;
      final chId = data['channel_id']?.toString();
      if (chId != channelId) return;

      final pId = data['partner_id']?.toString();
      final nickname = data['nickname']?.toString() ?? data['custom_channel_name']?.toString() ?? '';
      if (nickname.isEmpty && (pId == null || pId == '0')) return;

      final currentList = state.valueOrNull ?? const [];
      if (currentList.isEmpty) return;

      bool changed = false;
      final updatedList = currentList.map((m) {
        final matchAuthor = pId != null && pId != '0' && m.authorId == pId;
        final isDirectOther = !m.isMine && (pId == null || pId == '0');
        if (matchAuthor || isDirectOther) {
          if (nickname.isNotEmpty && m.authorName != nickname) {
            changed = true;
            return m.copyWith(authorName: nickname);
          }
        }
        return m;
      }).toList();

      if (changed) {
        ChatV2MessageLocalCache.set(channelId, updatedList);
        state = AsyncData(updatedList);
      }
    });

    // Đăng ký kênh đang mở lên Odoo Bus WebSocket & lắng nghe gợi ý tin nhắn mới realtime
    final parsedChannelId = int.tryParse(channelId);
    if (parsedChannelId != null && parsedChannelId > 0) {
      busService.subscribeChannel(parsedChannelId);
    }
    _busActivityHintSub?.cancel();
    _busActivityHintSub = busService.onChannelActivityHint.listen((hintChannelId) {
      if (_isDisposed) return;
      if (hintChannelId != null && parsedChannelId != null && hintChannelId != parsedChannelId) {
        return;
      }
      if (!ref.read(isAppForegroundProvider)) return;
      if (ref.read(chatV2ChannelAccessDeniedProvider(channelId))) return;
      _busActivityDebounceTimer?.cancel();
      _busActivityDebounceTimer = Timer(const Duration(milliseconds: 150), () {
        if (_isDisposed) return;
        unawaited(triggerImmediateFetch());
        _scheduleNextPoll();
      });
    });

    // Tự động phục hồi hoặc dừng Polling khi Foreground / Background
    ref.listen<bool>(isAppForegroundProvider, (prev, isForeground) {
      if (isForeground) {
        _lastActiveTime = DateTime.now();
        triggerImmediateFetch();
        _scheduleNextPoll();
      } else {
        _pollingTimer?.cancel();
        _pollingTimer = null;
      }
    });

    _scheduleNextPoll();

    ref.onDispose(() {
      _isDisposed = true;
      _wsSub?.cancel();
      _wsSub = null;
      _busNicknameSub?.cancel();
      _busNicknameSub = null;
      _busActivityHintSub?.cancel();
      _busActivityHintSub = null;
      _busActivityDebounceTimer?.cancel();
      _busActivityDebounceTimer = null;
      _pollingTimer?.cancel();
      _pollingTimer = null;
    });

    // SWR Cache: Nếu đã có tin nhắn trong Memory Cache -> Trả về tức thì 0.001s
    final cached = ChatV2MessageLocalCache.get(channelId);
    if (cached != null && cached.isNotEmpty) {
      unawaited(() async {
        try {
          debugPrint('🟢 [TRACE] ChatV2MessagesNotifier.build SWR getMessages() START');
          final fresh = await repo.getMessages(
            channelId,
            currentPartnerId: partnerId,
            currentUserId: userId,
          );
          debugPrint('🔴 [TRACE] ChatV2MessagesNotifier.build SWR getMessages() END');

          final currentList = state.valueOrNull ?? cached;
          final merged = _mergeMessages(currentList, fresh);

          if (_hasDifferences(currentList, merged)) {
            ChatV2MessageLocalCache.set(channelId, merged);
            state = AsyncData(merged);
            if (merged.isNotEmpty) {
              final topMsg = merged.first;
              ChatV2ChannelLocalCache.updateChannelLastMessage(
                channelId,
                lastMessage: topMsg.content.isNotEmpty
                    ? topMsg.content
                    : (topMsg.attachments.isNotEmpty ? '[Đính kèm]' : ''),
                lastMessageDate: topMsg.createdAt ?? DateTime.now(),
                authorId: topMsg.authorId,
                authorName: topMsg.authorName,
                unreadCount: 0,
                addIfMissing: true,
              );
            }
          }
        } catch (e, st) {
          final errStr = e.toString().toLowerCase();
          if (e is ChatV2AccessDeniedException || errStr.contains('access denied') || errStr.contains('forbidden')) {
            ref.read(chatV2ChannelAccessDeniedProvider(channelId).notifier).state = true;
          }
          debugPrint('❌ [ERROR] ChatV2MessagesNotifier.build SWR: $e\n$st');
        }
      }().catchError((_) {}));
      debugPrint('🔴 [TRACE] ChatV2MessagesNotifier.build() END (Returned Cached)');
      return cached;
    }

    if (ref.read(chatV2ChannelAccessDeniedProvider(channelId))) {
      return const [];
    }

    debugPrint('🟢 [TRACE] ChatV2MessagesNotifier.build Initial getMessages() START');
    try {
      final fresh = await repo.getMessages(
        channelId,
        currentPartnerId: partnerId,
        currentUserId: userId,
      );
      debugPrint('🔴 [TRACE] ChatV2MessagesNotifier.build Initial getMessages() END');
      final sortedFresh = fresh.map((m) {
        final replyInfo = ChatV2ReplyCache.get(m.id);
        return m.copyWith(
          parentId: m.parentId ?? replyInfo?['parent_id'],
          parentBody: m.parentBody ?? replyInfo?['parent_body'],
          parentAuthorName: m.parentAuthorName ?? replyInfo?['parent_author_name'],
        );
      }).toList()..sort(_compareMessagesDescending);
      ChatV2MessageLocalCache.set(channelId, sortedFresh);
      if (sortedFresh.isNotEmpty) {
        final topMsg = sortedFresh.first;
        ChatV2ChannelLocalCache.updateChannelLastMessage(
          channelId,
          lastMessage: topMsg.content.isNotEmpty
              ? topMsg.content
              : (topMsg.attachments.isNotEmpty ? '[Đính kèm]' : ''),
          lastMessageDate: topMsg.createdAt ?? DateTime.now(),
          authorId: topMsg.authorId,
          authorName: topMsg.authorName,
          unreadCount: 0,
          addIfMissing: true,
        );
      }
      debugPrint('🔴 [TRACE] ChatV2MessagesNotifier.build() END (Returned Fresh)');
      return sortedFresh;
    } catch (e) {
      final errStr = e.toString().toLowerCase();
      if (e is ChatV2AccessDeniedException || errStr.contains('access denied') || errStr.contains('forbidden')) {
        debugPrint('⚠️ [ChatV2MessagesNotifier] Access denied to channel $channelId: $e');
        ref.read(chatV2ChannelAccessDeniedProvider(channelId).notifier).state = true;
        return const [];
      }
      if (e.toString().contains('channel_not_found')) {
        ChatV2ChannelLocalCache.remove(channelId);
        ChatV2MessageLocalCache.remove(channelId);
      }
      rethrow;
    }
  }

  static int _compareMessagesDescending(ChatV2Message a, ChatV2Message b) {
    final aTime = a.createdAt ??
        (a.id.startsWith('temp_')
            ? DateTime.now()
            : DateTime.fromMillisecondsSinceEpoch(0));
    final bTime = b.createdAt ??
        (b.id.startsWith('temp_')
            ? DateTime.now()
            : DateTime.fromMillisecondsSinceEpoch(0));
    final timeComp = bTime.compareTo(aTime);
    if (timeComp != 0) return timeComp;

    // Fallback: nếu cùng mốc thời gian, tin nhắn ID lớn hơn (mới hơn) đứng trước
    final aId = int.tryParse(a.id);
    final bId = int.tryParse(b.id);
    if (aId != null && bId != null) {
      return bId.compareTo(aId);
    }
    return b.id.compareTo(a.id);
  }

  @visibleForTesting
  static List<ChatV2Message> mergeMessagesForTest(
    List<ChatV2Message> currentList,
    List<ChatV2Message> freshList,
  ) => _mergeMessages(currentList, freshList);

  static List<ChatV2Message> _mergeMessages(
    List<ChatV2Message> currentList,
    List<ChatV2Message> freshList,
  ) {
    if (freshList.isEmpty) return currentList;
    if (currentList.isEmpty) {
      final sortedFresh = freshList.map((m) {
        final replyInfo = ChatV2ReplyCache.get(m.id);
        return m.copyWith(
          parentId: m.parentId ?? replyInfo?['parent_id'],
          parentBody: m.parentBody ?? replyInfo?['parent_body'],
          parentAuthorName: m.parentAuthorName ?? replyInfo?['parent_author_name'],
        );
      }).toList()..sort(_compareMessagesDescending);
      return sortedFresh;
    }

    // Bảo vệ optimistic updates: giữ lại các tin nhắn tạm (temp_*) còn hạn và chưa đồng bộ xong
    final pendingTempMessages = currentList
        .where((m) =>
            m.id.startsWith('temp_') &&
            !ChatV2MessageLocalCache.isStaleTempMessage(m))
        .toList();

    final currentIds = currentList.map((m) => m.id).toSet();
    final freshById = {for (final m in freshList) m.id: m};

    // 1. Tìm các tin nhắn mới tinh từ server (chưa có trong currentList)
    final brandNew = freshList.where((m) => !currentIds.contains(m.id)).map((m) {
      final replyInfo = ChatV2ReplyCache.get(m.id);
      return m.copyWith(
        parentId: m.parentId ?? replyInfo?['parent_id'],
        parentBody: m.parentBody ?? replyInfo?['parent_body'],
        parentAuthorName: m.parentAuthorName ?? replyInfo?['parent_author_name'],
      );
    }).toList();

    // 2. Cập nhật các tin nhắn hiện có mà không làm mất các tin nhắn cũ đã loadMore
    final updatedExisting = currentList.where((m) => !m.id.startsWith('temp_')).map((m) {
      final fresh = freshById[m.id];
      if (fresh != null) {
        final replyInfo = ChatV2ReplyCache.get(fresh.id);
        final mergedAtts = fresh.attachments.isNotEmpty
            ? fresh.attachments
            : m.attachments;
        final mergedPinnedAt = fresh.pinnedAt ?? m.pinnedAt;
        return fresh.copyWith(
          attachments: mergedAtts,
          parentId: fresh.parentId ?? m.parentId ?? replyInfo?['parent_id'],
          parentBody: fresh.parentBody ?? m.parentBody ?? replyInfo?['parent_body'],
          parentAuthorName: fresh.parentAuthorName ?? m.parentAuthorName ?? replyInfo?['parent_author_name'],
          pinnedAt: mergedPinnedAt,
        );
      }
      return m; // Giữ nguyên các trang tin nhắn cũ đã tải về
    }).toList();

    final serverMessages = [...updatedExisting, ...brandNew];

    // Khử trùng lặp: loại bỏ temp_* nếu tin thật tương ứng đã có trên server
    final validTempMessages = <ChatV2Message>[];
    for (final temp in pendingTempMessages) {
      final isDuplicated = serverMessages.any((sm) {
        if (sm.id == temp.id) return true;
        if (temp.content.isNotEmpty &&
            sm.content == temp.content &&
            (sm.isMine || sm.authorId == temp.authorId)) {
          if (temp.createdAt != null && sm.createdAt != null) {
            return sm.createdAt!.difference(temp.createdAt!).abs() <=
                const Duration(minutes: 5);
          }
          return true;
        }
        return false;
      });
      if (!isDuplicated) {
        validTempMessages.add(temp);
      }
    }

    // 3. Khử trùng lặp và sắp xếp giảm dần theo thời gian (createdAt desc)
    // Sắp xếp cả tin nhắn tạm theo timestamp thực tế, không ép cố định lên index 0
    final Map<String, ChatV2Message> messageMap = {};
    for (final msg in [...serverMessages, ...validTempMessages]) {
      messageMap[msg.id.toString()] = msg;
    }
    final sortedList = messageMap.values.toList()
      ..sort(_compareMessagesDescending);

    return sortedList;
  }

  static bool _hasDifferences(List<ChatV2Message> a, List<ChatV2Message> b) {
    if (a.length != b.length) return true;
    for (int i = 0; i < a.length; i++) {
      final ma = a[i];
      final mb = b[i];
      if (ma.id != mb.id ||
          ma.content != mb.content ||
          ma.status != mb.status ||
          ma.attachments.length != mb.attachments.length) {
        return true;
      }
    }
    return false;
  }

  /// Cơ chế Adaptive Polling: 2.5s khi vừa có tin nhắn (hoạt động tích cực), 6s khi phòng chat rảnh rỗi
  void _scheduleNextPoll([Duration? customDelay]) {
    if (_isDisposed) return;
    _pollingTimer?.cancel();

    final Duration delay;
    if (customDelay != null) {
      delay = customDelay;
    } else {
      final timeSinceActive = DateTime.now().difference(_lastActiveTime);
      delay = timeSinceActive < const Duration(seconds: 45)
          ? const Duration(milliseconds: 2500)
          : const Duration(seconds: 6);
    }

    _pollingTimer = Timer(delay, () async {
      if (_isDisposed) return;
      final isForeground = ref.read(isAppForegroundProvider);
      if (isForeground && !state.isLoading && state.hasValue) {
        if (ref.read(chatV2ChannelAccessDeniedProvider(arg))) return;
        try {
          final repo = ref.read(chatV2RepositoryProvider);
          final user = ref.read(authControllerProvider).valueOrNull;
          final meta = user?.userMetadata;
          final partnerId = meta?['partner_id']?.toString() ??
              meta?['partner']?['id']?.toString();
          final userId = user?.id;

          final latest = await repo.getMessages(
            arg,
            currentPartnerId: partnerId,
            currentUserId: userId,
          );
          if (!_isDisposed && latest.isNotEmpty) {
            final currentList = state.valueOrNull ?? const [];
            final merged = _mergeMessages(currentList, latest);

            if (_hasDifferences(currentList, merged)) {
              _lastActiveTime = DateTime.now();
              ChatV2MessageLocalCache.set(arg, merged);
              state = AsyncData(merged);
              if (merged.isNotEmpty) {
                final topMsg = merged.first;
                ChatV2ChannelLocalCache.updateChannelLastMessage(
                  arg,
                  lastMessage: topMsg.content.isNotEmpty
                      ? topMsg.content
                      : (topMsg.attachments.isNotEmpty ? '[Đính kèm]' : ''),
                  lastMessageDate: topMsg.createdAt ?? DateTime.now(),
                  authorId: topMsg.authorId,
                  authorName: topMsg.authorName,
                  unreadCount: 0,
                  addIfMissing: true,
                );
              }
            }
          }
        } catch (e) {
          final errStr = e.toString().toLowerCase();
          if (e is ChatV2AccessDeniedException || errStr.contains('access denied') || errStr.contains('forbidden')) {
            ref.read(chatV2ChannelAccessDeniedProvider(arg).notifier).state = true;
          }
        }
      }
      if (!_isDisposed && ref.read(isAppForegroundProvider)) {
        _scheduleNextPoll();
      }
    });
  }

  /// Kích hoạt fetch tin nhắn mới ngay lập tức khi nhận FCM Foreground Push.
  /// Thay vì chờ nhịp polling, method này bắn HTTP GET ngay để Chat UI
  /// đồng bộ tức thì với Push Notification đã hiển thị trên màn hình.
  /// ponytail: fetch thay vì delta-insert vì FCM payload chỉ có metadata (message_id, channel_id),
  /// không đủ trường để dựng ChatV2Message hoàn chỉnh. Nâng cấp khi backend bổ sung full payload.
  Future<void> triggerImmediateFetch() async {
    _lastActiveTime = DateTime.now();
    final channelId = arg;
    final repo = ref.read(chatV2RepositoryProvider);
    final user = ref.read(authControllerProvider).valueOrNull;
    final meta = user?.userMetadata;
    final partnerId = meta?['partner_id']?.toString() ??
        meta?['partner']?['id']?.toString();
    final userId = user?.id;

    try {
      final latest = await repo.getMessages(
        channelId,
        currentPartnerId: partnerId,
        currentUserId: userId,
      );
      if (latest.isNotEmpty) {
        final currentList = state.valueOrNull ?? const [];
        final merged = _mergeMessages(currentList, latest);
        if (_hasDifferences(currentList, merged)) {
          ChatV2MessageLocalCache.set(channelId, merged);
          state = AsyncData(merged);
          if (merged.isNotEmpty) {
            final topMsg = merged.first;
            ChatV2ChannelLocalCache.updateChannelLastMessage(
              channelId,
              lastMessage: topMsg.content.isNotEmpty
                  ? topMsg.content
                  : (topMsg.attachments.isNotEmpty ? '[Đính kèm]' : ''),
              lastMessageDate: topMsg.createdAt ?? DateTime.now(),
              authorId: topMsg.authorId,
              authorName: topMsg.authorName,
              unreadCount: 0,
              addIfMissing: true,
            );
          }
        }
      }
      _scheduleNextPoll(const Duration(milliseconds: 1500));
    } catch (e) {
      debugPrint('⚡ [FCM TRIGGER] triggerImmediateFetch error: $e');
    }
  }

  bool _isLoadingMore = false;
  bool get isLoadingMore => _isLoadingMore;

  Future<void> loadMore() async {
    if (_isLoadingMore) return;

    final currentMessages = state.valueOrNull ?? [];
    if (currentMessages.isEmpty) return;

    // Tin nhắn cũ nhất nằm ở cuối danh sách vì danh sách đã được sắp xếp giảm dần theo thời gian (hoặc ID)
    final oldestMessage = currentMessages.last;
    // Bỏ qua temp messages
    if (oldestMessage.id.startsWith('temp_')) return;

    _isLoadingMore = true;
    try {
      final channelId = arg;
      final repo = ref.read(chatV2RepositoryProvider);
      final user = ref.read(authControllerProvider).valueOrNull;

      final meta = user?.userMetadata;
      final partnerId = meta?['partner_id']?.toString() ??
          meta?['partner']?['id']?.toString();
      final userId = user?.id;

      final moreMessages = await repo.getMessages(
        channelId,
        currentPartnerId: partnerId,
        currentUserId: userId,
        beforeId: oldestMessage.id,
      );

      if (moreMessages.isNotEmpty) {
        final newMessages = _mergeMessages(currentMessages, moreMessages);
        ChatV2MessageLocalCache.set(channelId, newMessages);
        state = AsyncData(newMessages);
      }
    } catch (e) {
      // Ignore or handle error
    } finally {
      _isLoadingMore = false;
    }
  }

  /// Nạp sâu các trang tin nhắn cũ (tối đa 10 trang) cho đến khi tìm thấy [messageId].
  /// Trả về true nếu tin nhắn đã sẵn sàng trong state, false nếu không tìm thấy sau khi nạp hết.
  /// ponytail: giới hạn 10 trang (~350 tin nhắn) để tránh nghẽn mạng và tràn RAM.
  Future<bool> ensureMessageLoaded(String messageId) async {
    if (messageId.isEmpty || messageId == 'quote') return false;

    var current = state.valueOrNull ?? [];
    if (current.any((m) => m.id == messageId)) {
      return true;
    }

    const maxPages = 10;
    for (var i = 0; i < maxPages; i++) {
      final beforeCount = current.length;
      await loadMore();
      current = state.valueOrNull ?? [];
      if (current.any((m) => m.id == messageId)) {
        return true;
      }
      if (current.length <= beforeCount) {
        break;
      }
    }
    return false;
  }

  Future<void> sendMessage(
    String text, {
    List<int>? attachmentIds,
    List<int>? partnerIds,
    List<Map<String, dynamic>>? mentionedPartners,
    String? parentId,
    String? parentBody,
    String? parentAuthorName,
  }) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty && (attachmentIds == null || attachmentIds.isEmpty)) {
      return;
    }

    final channelId = arg;
    final repo = ref.read(chatV2RepositoryProvider);
    final user = ref.read(authControllerProvider).valueOrNull;

    final meta = user?.userMetadata;
    final partnerId = meta?['partner_id']?.toString() ??
        meta?['partner']?['id']?.toString();
    final userId = user?.id;
    final userName = meta?['name']?.toString() ?? 'Tôi';

    // Tạo tin nhắn tạm (optimistic update) với trạng thái sent ngay lập tức (1 tick)
    final tempId = 'temp_${DateTime.now().millisecondsSinceEpoch}';
    final tempMsg = ChatV2Message(
      id: tempId,
      channelId: channelId,
      content: trimmed,
      authorId: partnerId ?? userId,
      authorName: userName,
      createdAt: DateTime.now(),
      isMine: true,
      status: 'sent',
      parentId: parentId,
      parentBody: parentBody,
      parentAuthorName: parentAuthorName,
      partnerIds: partnerIds ?? const [],
    );

    if (parentId != null) {
      ChatV2ReplyCache.set(
        tempId,
        parentId: parentId,
        parentBody: parentBody,
        parentAuthorName: parentAuthorName,
      );
    }

    final previousState = state.valueOrNull ?? const [];
    state = AsyncData([tempMsg, ...previousState]);
    ChatV2MessageLocalCache.prepend(channelId, tempMsg);

    try {
      final sentMsg = await repo.sendMessage(
        channelId,
        trimmed,
        attachmentIds: attachmentIds,
        partnerIds: partnerIds,
        mentionedPartners: mentionedPartners,
        currentPartnerId: partnerId,
        currentUserId: userId,
        authorName: userName,
        parentId: parentId,
        parentBody: parentBody,
        parentAuthorName: parentAuthorName,
      );

      final resolvedSentMsg = sentMsg.copyWith(
        isMine: true,
        status: 'sent',
        parentId: sentMsg.parentId ?? parentId,
        parentBody: sentMsg.parentBody ?? parentBody,
        parentAuthorName: sentMsg.parentAuthorName ?? parentAuthorName,
      );

      if (parentId != null) {
        ChatV2ReplyCache.set(
          resolvedSentMsg.id,
          parentId: parentId,
          parentBody: parentBody,
          parentAuthorName: parentAuthorName,
        );
      }

      // Cập nhật lại tin nhắn trong danh sách
      final currentList = state.valueOrNull ?? const [];
      final updatedList = currentList.map((m) {
        if (m.id == tempId) {
          return resolvedSentMsg;
        }
        return m;
      }).toList();

      // Nếu không tìm thấy tempId để thay thế, đưa vào
      if (!updatedList.any((m) => m.id == resolvedSentMsg.id)) {
        updatedList.removeWhere((m) => m.id == tempId);
        updatedList.add(resolvedSentMsg);
      }

      final sortedUpdatedList = _mergeMessages([], updatedList);
      ChatV2MessageLocalCache.set(channelId, sortedUpdatedList);
      state = AsyncData(sortedUpdatedList);

      // Báo sự kiện realtime an toàn
      try {
        ref.read(chatV2RealtimeServiceProvider).notifyMessageSent(channelId, resolvedSentMsg);
      } catch (_) {}

      try {
        ref.read(chatV2LastSentTrackerProvider.notifier).recordSent(channelId, trimmed);
      } catch (_) {}

      try {
        ref.read(chatV2ReadStateProvider.notifier).markChannelAsRead(channelId);
      } catch (_) {}

      try {
        ChatV2ChannelLocalCache.updateChannelLastMessage(
          channelId,
          lastMessage: trimmed,
          lastMessageDate: DateTime.now(),
          authorId: partnerId ?? userId,
          authorName: userName,
          unreadCount: 0,
        );
      } catch (_) {}

      _lastActiveTime = DateTime.now();
      _scheduleNextPoll(const Duration(milliseconds: 1500));

      // Channel list will auto-update via WebSocket (onChannelUpdated / onMessageReceived)
      // ref.invalidate(chatV2ChannelsProvider);
    } catch (e, st) {
      debugPrint('❌ [ERROR] ChatV2MessagesNotifier.sendMessage failed: $e\n$st');
      // Đánh dấu tin nhắn lỗi
      final currentList = state.valueOrNull ?? const [];
      state = AsyncData(
        currentList.map((m) {
          if (m.id == tempId) {
            return m.copyWith(status: 'error');
          }
          return m;
        }).toList(),
      );
    }
  }

  final Map<String, UploadCancelToken> _uploadCancelTokens = {};

  void _updateMessageProgress(String messageId, double progress) {
    final currentList = state.valueOrNull;
    if (currentList == null) return;
    final idx = currentList.indexWhere((m) => m.id == messageId);
    if (idx == -1) return;
    final updated = List<ChatV2Message>.from(currentList);
    updated[idx] = updated[idx].copyWith(uploadProgress: progress);
    state = AsyncData(updated);
  }

  void cancelUpload(String messageId) {
    _uploadCancelTokens.remove(messageId)?.cancel();
    deleteTempMessage(messageId);
  }

  Future<void> sendImage({
    required String filename,
    required Uint8List bytes,
    String? filePath,
    int? fileSize,
    String? mimetype,
    String? caption,
  }) async {
    await sendAttachment(
      filename: filename,
      bytes: bytes,
      filePath: filePath,
      fileSize: fileSize,
      mimetype: mimetype ?? 'image/jpeg',
      caption: caption,
    );
  }

  Future<void> sendFile({
    required String filename,
    required Uint8List bytes,
    String? filePath,
    int? fileSize,
    String? mimetype,
    String? caption,
  }) async {
    await sendAttachment(
      filename: filename,
      bytes: bytes,
      filePath: filePath,
      fileSize: fileSize,
      mimetype: mimetype ?? 'application/octet-stream',
      caption: caption,
    );
  }

  Future<void> sendAttachment({
    required String filename,
    required Uint8List bytes,
    required String mimetype,
    String? filePath,
    int? fileSize,
    String? caption,
  }) async {
    final channelId = arg;
    final repo = ref.read(chatV2RepositoryProvider);
    final user = ref.read(authControllerProvider).valueOrNull;

    final meta = user?.userMetadata;
    final partnerId = meta?['partner_id']?.toString() ??
        meta?['partner']?['id']?.toString();
    final userId = user?.id;
    final userName = meta?['name']?.toString() ?? 'Tôi';

    // 1. Optimistic message cập nhật ngay lập tức lên UI
    final tempId = 'temp_att_${DateTime.now().millisecondsSinceEpoch}';
    if (bytes.isNotEmpty) {
      ChatV2AttachmentImage.cacheBytes(tempId, bytes);
      LocalAttachmentCache.save(filename, bytes);
      LocalAttachmentCache.save(tempId, bytes);
    }

    final effectiveSize = fileSize ?? (bytes.isNotEmpty ? bytes.length : null);
    final tempMsg = ChatV2Message(
      id: tempId,
      channelId: channelId,
      content: (caption != null && caption.isNotEmpty) ? caption : filename,
      authorId: partnerId ?? userId,
      authorName: userName,
      createdAt: DateTime.now(),
      isMine: true,
      status: 'pending',
      uploadProgress: 0.0,
      attachments: [
        ChatV2Attachment(
          id: tempId,
          name: filename,
          mimetype: mimetype,
          fileSize: effectiveSize,
          bytes: bytes.isNotEmpty ? bytes : null,
          filePath: filePath,
        ),
      ],
    );

    final cancelToken = UploadCancelToken();
    _uploadCancelTokens[tempId] = cancelToken;

    final previousState = state.valueOrNull ?? const [];
    state = AsyncData([tempMsg, ...previousState]);
    ChatV2MessageLocalCache.prepend(channelId, tempMsg);

    double lastReportedProgress = 0.0;
    void onProgress(int sent, int total) {
      if (total <= 0) return;
      final ratio = (sent / total).clamp(0.0, 1.0);
      if (ratio - lastReportedProgress >= 0.02 || ratio >= 1.0) {
        lastReportedProgress = ratio;
        _updateMessageProgress(tempId, ratio);
      }
    }

    try {
      // 2. Upload attachment lên Odoo backend qua multipart/form-data
      final att = await repo.uploadAttachment(
        filename: filename,
        bytes: bytes,
        filePath: filePath,
        mimetype: mimetype,
        onProgress: onProgress,
        cancelToken: cancelToken,
      );

      final attIdInt = int.tryParse(att.id);
      if (attIdInt == null) {
        throw Exception('ID đính kèm tệp không hợp lệ.');
      }
      final attachedWithBytes = att.copyWith(
        bytes: bytes.isNotEmpty ? bytes : null,
        filePath: filePath,
        fileSize: att.fileSize ?? effectiveSize,
      );
      if (bytes.isNotEmpty) {
        ChatV2AttachmentImage.cacheBytes(att.id.toString(), bytes);
        ChatV2AttachmentImage.cacheBytes(filename, bytes);
        LocalAttachmentCache.save(att.id, bytes);
        LocalAttachmentCache.save(filename, bytes);
      }

      // 3. Gửi tin nhắn với attachment ID vào Odoo Chatter
      final bodyText = (caption != null && caption.isNotEmpty) ? caption : '';
      final sentMsg = await repo.sendMessage(
        channelId,
        bodyText,
        attachmentIds: [attIdInt],
        currentPartnerId: partnerId,
        currentUserId: userId,
        authorName: userName,
      );

      if (bytes.isNotEmpty) {
        ChatV2AttachmentImage.cacheBytes(sentMsg.id.toString(), bytes);
        LocalAttachmentCache.save(sentMsg.id, bytes);
      }

      // 4. Cập nhật state với tin nhắn đã gửi thành công
      final currentList = (state.valueOrNull ?? []).where((m) => m.id != tempId).toList();
      currentList.insert(0, sentMsg.copyWith(
        isMine: true,
        status: 'sent',
        attachments: [attachedWithBytes],
        clearUploadProgress: true,
      ));

      ChatV2MessageLocalCache.set(channelId, currentList);
      state = AsyncData(currentList);

      final lowerName = filename.toLowerCase();
      final isVoiceAtt = mimetype.startsWith('audio/') ||
          lowerName.endsWith('.webm') ||
          lowerName.endsWith('.mp3') ||
          lowerName.endsWith('.m4a') ||
          lowerName.endsWith('.wav') ||
          lowerName.endsWith('.aac') ||
          lowerName.endsWith('.ogg') ||
          lowerName.startsWith('voice_') ||
          lowerName.contains('voice_');

      final cleanForTracker = mimetype.startsWith('image/')
          ? ((caption != null && caption.isNotEmpty) ? caption : '[Hình ảnh]')
          : (isVoiceAtt
              ? ((caption != null && caption.isNotEmpty) ? caption : '[Ghi âm]')
              : ((caption != null && caption.isNotEmpty) ? caption : '[Tệp tin]'));
      ref.read(chatV2LastSentTrackerProvider.notifier).recordSent(channelId, cleanForTracker);
      ref.read(chatV2ReadStateProvider.notifier).markChannelAsRead(channelId);

      ChatV2ChannelLocalCache.updateChannelLastMessage(
        channelId,
        lastMessage: cleanForTracker,
        lastMessageDate: DateTime.now(),
        authorId: partnerId ?? userId,
        authorName: userName,
        unreadCount: 0,
      );
    } on UploadCancelledException {
      deleteTempMessage(tempId);
    } catch (e) {
      if (cancelToken.isCancelled) {
        deleteTempMessage(tempId);
        return;
      }
      debugPrint('❌ [ERROR] sendAttachment error: $e');
      final currentList = state.valueOrNull ?? const [];
      final hasTemp = currentList.any((m) => m.id == tempId);
      if (hasTemp) {
        state = AsyncData(
          currentList.map((m) {
            if (m.id == tempId) {
              return m.copyWith(status: 'error', clearUploadProgress: true);
            }
            return m;
          }).toList(),
        );
      }
    } finally {
      _uploadCancelTokens.remove(tempId);
    }
  }

  Future<void> sendBatchImages({
    required List<({String filename, Uint8List bytes, String? mimetype})> files,
    String? caption,
  }) async {
    if (files.isEmpty) return;
    if (files.length == 1) {
      final f = files.first;
      await sendImage(
        filename: f.filename,
        bytes: f.bytes,
        mimetype: f.mimetype,
        caption: caption,
      );
      return;
    }

    final channelId = arg;
    final repo = ref.read(chatV2RepositoryProvider);
    final user = ref.read(authControllerProvider).valueOrNull;

    final meta = user?.userMetadata;
    final partnerId = meta?['partner_id']?.toString() ??
        meta?['partner']?['id']?.toString();
    final userId = user?.id;
    final userName = meta?['name']?.toString() ?? 'Tôi';

    // 1. Optimistic message gom nhiều ảnh
    final tempId = 'temp_batch_${DateTime.now().millisecondsSinceEpoch}';
    final tempAttachments = <ChatV2Attachment>[];

    for (var i = 0; i < files.length; i++) {
      final f = files[i];
      final attId = '${tempId}_$i';
      ChatV2AttachmentImage.cacheBytes(attId, f.bytes);
      LocalAttachmentCache.save(f.filename, f.bytes);
      LocalAttachmentCache.save(attId, f.bytes);
      tempAttachments.add(ChatV2Attachment(
        id: attId,
        name: f.filename,
        mimetype: f.mimetype ?? 'image/jpeg',
        bytes: f.bytes,
      ));
    }

    final tempMsg = ChatV2Message(
      id: tempId,
      channelId: channelId,
      content: (caption != null && caption.isNotEmpty) ? caption : '',
      authorId: partnerId ?? userId,
      authorName: userName,
      createdAt: DateTime.now(),
      isMine: true,
      status: 'pending',
      uploadProgress: 0.0,
      attachments: tempAttachments,
    );

    final cancelToken = UploadCancelToken();
    _uploadCancelTokens[tempId] = cancelToken;

    final previousState = state.valueOrNull ?? const [];
    state = AsyncData([tempMsg, ...previousState]);
    ChatV2MessageLocalCache.prepend(channelId, tempMsg);

    double lastReportedProgress = 0.0;
    void onProgress(int sent, int total) {
      if (total <= 0) return;
      final ratio = (sent / total).clamp(0.0, 1.0);
      if (ratio - lastReportedProgress >= 0.02 || ratio >= 1.0) {
        lastReportedProgress = ratio;
        _updateMessageProgress(tempId, ratio);
      }
    }

    try {
      // 2. Upload batch qua multipart/form-data với timeout động theo dung lượng
      final uploadedAtts = await repo.uploadAttachmentsBatch(
        files: files,
        onProgress: onProgress,
        cancelToken: cancelToken,
      );

      final attIds = uploadedAtts
          .map((a) => int.tryParse(a.id))
          .whereType<int>()
          .toList();

      if (attIds.isEmpty) {
        throw Exception('Không có tệp đính kèm nào được tải lên thành công.');
      }

      // Ghép lại bytes vào attachments đã upload để hiển thị mượt
      final attachedWithBytes = <ChatV2Attachment>[];
      for (var i = 0; i < uploadedAtts.length; i++) {
        final att = uploadedAtts[i];
        final originalBytes = (i < files.length) ? files[i].bytes : null;
        if (originalBytes != null) {
          ChatV2AttachmentImage.cacheBytes(att.id, originalBytes);
          LocalAttachmentCache.save(att.id, originalBytes);
        }
        attachedWithBytes.add(att.copyWith(bytes: originalBytes));
      }

      // 3. Gửi 1 tin nhắn duy nhất chứa toàn bộ attachment_ids
      final bodyText = (caption != null && caption.isNotEmpty) ? caption : '';
      final sentMsg = await repo.sendMessage(
        channelId,
        bodyText,
        attachmentIds: attIds,
        currentPartnerId: partnerId,
        currentUserId: userId,
        authorName: userName,
      );

      // 4. Cập nhật state thành công
      final currentList = (state.valueOrNull ?? []).where((m) => m.id != tempId).toList();
      currentList.insert(
        0,
        sentMsg.copyWith(
          isMine: true,
          status: 'sent',
          attachments: attachedWithBytes,
          clearUploadProgress: true,
        ),
      );

      ChatV2MessageLocalCache.set(channelId, currentList);
      state = AsyncData(currentList);

      final cleanForTracker = (caption != null && caption.isNotEmpty)
          ? caption
          : '[${files.length} Hình ảnh]';
      ref.read(chatV2LastSentTrackerProvider.notifier).recordSent(channelId, cleanForTracker);
      ref.read(chatV2ReadStateProvider.notifier).markChannelAsRead(channelId);

      ChatV2ChannelLocalCache.updateChannelLastMessage(
        channelId,
        lastMessage: cleanForTracker,
        lastMessageDate: DateTime.now(),
        authorId: partnerId ?? userId,
        authorName: userName,
        unreadCount: 0,
      );
    } on UploadCancelledException {
      deleteTempMessage(tempId);
    } catch (e) {
      if (cancelToken.isCancelled) {
        deleteTempMessage(tempId);
        return;
      }
      debugPrint('❌ [ERROR] sendBatchImages error: $e');
      final currentList = state.valueOrNull ?? const [];
      final hasTemp = currentList.any((m) => m.id == tempId);
      if (hasTemp) {
        final updatedList = currentList.map((m) {
          if (m.id == tempId) {
            return m.copyWith(status: 'error', clearUploadProgress: true);
          }
          return m;
        }).toList();
        ChatV2MessageLocalCache.set(channelId, updatedList);
        state = AsyncData(updatedList);
      }
    } finally {
      _uploadCancelTokens.remove(tempId);
    }
  }

  Future<void> retryMessage(String messageId) async {
    final currentList = state.valueOrNull ?? const [];
    final msg = currentList.firstWhereOrNull((m) => m.id == messageId);
    if (msg == null) return;

    // Chuyển lại trạng thái thành pending
    final pendingList = currentList.map((m) {
      if (m.id == messageId) {
        return m.copyWith(status: 'pending');
      }
      return m;
    }).toList();
    state = AsyncData(pendingList);

    final imageAttachments = msg.attachments.where((a) => a.isImage).toList();
    if (imageAttachments.isNotEmpty) {
      final files = <({String filename, Uint8List bytes, String? mimetype})>[];
      for (final att in imageAttachments) {
        final bytes = att.bytes ??
            (att.id.isNotEmpty ? ChatV2AttachmentImage.imageCache[att.id] : null) ??
            (att.name.isNotEmpty ? LocalAttachmentCache.get(att.name) : null);
        if (bytes != null && bytes.isNotEmpty) {
          files.add((
            filename: att.name,
            bytes: bytes,
            mimetype: att.mimetype ?? 'image/jpeg',
          ));
        }
      }

      if (files.isNotEmpty) {
        final filteredList = (state.valueOrNull ?? []).where((m) => m.id != messageId).toList();
        state = AsyncData(filteredList);
        await sendBatchImages(
          files: files,
          caption: msg.content.isNotEmpty ? msg.content : null,
        );
        return;
      }
    }

    if (msg.attachments.isNotEmpty) {
      final att = msg.attachments.first;
      final bytes = att.bytes ??
          (att.id.isNotEmpty ? ChatV2AttachmentImage.imageCache[att.id] : null) ??
          (att.name.isNotEmpty ? LocalAttachmentCache.get(att.name) : null) ??
          Uint8List(0);
      final filePath = att.filePath;
      if ((filePath != null && filePath.isNotEmpty) || bytes.isNotEmpty) {
        final filteredList = (state.valueOrNull ?? []).where((m) => m.id != messageId).toList();
        state = AsyncData(filteredList);
        await sendAttachment(
          filename: att.name,
          bytes: bytes,
          filePath: filePath,
          fileSize: att.fileSize,
          mimetype: att.mimetype ?? 'application/octet-stream',
          caption: (msg.content.isNotEmpty && msg.content != att.name)
              ? msg.content
              : null,
        );
        return;
      }
    }

    final filtered = (state.valueOrNull ?? []).where((m) => m.id != messageId).toList();
    state = AsyncData(filtered);
    await sendMessage(msg.content, parentId: msg.parentId);
  }

  void deleteTempMessage(String messageId) {
    _uploadCancelTokens.remove(messageId)?.cancel();
    final channelId = arg;
    final currentList = (state.valueOrNull ?? []).where((m) => m.id != messageId).toList();
    ChatV2MessageLocalCache.set(channelId, currentList);
    state = AsyncData(currentList);
  }

  Future<void> editMessage(String messageId, String newBody) async {
    final channelId = arg;
    final repo = ref.read(chatV2RepositoryProvider);
    try {
      await repo.editMessage(messageId, newBody);
      // Update locally
      final current = state.valueOrNull ?? [];
      final idx = current.indexWhere((m) => m.id == messageId);
      if (idx != -1) {
        final newMsg = current[idx].copyWith(content: newBody);
        final nextList = List<ChatV2Message>.from(current);
        nextList[idx] = newMsg;
        state = AsyncData(nextList);
        ChatV2MessageLocalCache.set(channelId, nextList);
      }
    } catch (e) {
      rethrow;
    }
  }

  Future<void> deleteMessage(String messageId) async {
    final channelId = arg;
    final repo = ref.read(chatV2RepositoryProvider);
    try {
      final res = await repo.deleteMessage(messageId);
      // Update locally
      final current = state.valueOrNull ?? [];
      final idx = current.indexWhere((m) => m.id == messageId);
      final isRecalled = res != null &&
          (res['recalled'] == true ||
              (res['body']?.toString().contains('thu hồi') == true));

      if (idx != -1) {
        final nextList = List<ChatV2Message>.from(current);
        if (isRecalled) {
          const recalledBody = '<i>Bạn đã gỡ tin nhắn</i>';
          final old = nextList[idx];
          nextList[idx] = old.copyWith(
            content: 'Bạn đã gỡ tin nhắn',
            rawBody: recalledBody,
            attachments: const [],
          );
          ChatV2ChannelLocalCache.updateChannelLastMessage(
            channelId,
            lastMessage: 'Bạn đã gỡ tin nhắn',
            lastMessageDate: old.createdAt ?? DateTime.now(),
          );
        } else {
          ChatV2ChannelLocalCache.markMessageDeleted(channelId);
          nextList.removeAt(idx);
          ChatV2MessageLocalCache.removeMessage(channelId, messageId, persist: false);
          if (nextList.isNotEmpty) {
            final latest = nextList.first;
            final snippetText = latest.content.isNotEmpty
                ? latest.content
                : (latest.attachments.isNotEmpty
                    ? (latest.attachments.every((a) => a.isImage)
                        ? '[Hình ảnh]'
                        : '[Đính kèm]')
                    : '');
            ChatV2ChannelLocalCache.updateChannelLastMessage(
              channelId,
              lastMessage: snippetText,
              lastMessageDate: latest.createdAt ?? DateTime.now(),
              authorId: latest.authorId,
              authorName: latest.authorName,
            );
          } else {
            ChatV2ChannelLocalCache.updateChannelLastMessage(
              channelId,
              lastMessage: '',
              lastMessageDate: DateTime.now(),
            );
          }
        }
        state = AsyncData(nextList);
        ChatV2MessageLocalCache.set(channelId, nextList);

        // Đồng bộ channels provider để ChatV2ListScreen re-render tức thì
        try {
          final updatedSnippet = isRecalled
              ? 'Bạn đã gỡ tin nhắn'
              : (nextList.isNotEmpty
                  ? (nextList.first.content.isNotEmpty
                      ? nextList.first.content
                      : (nextList.first.attachments.isNotEmpty
                          ? (nextList.first.attachments.every((a) => a.isImage)
                              ? '[Hình ảnh]'
                              : '[Đính kèm]')
                          : ''))
                  : '');
          final updatedDate = isRecalled
              ? DateTime.now()
              : (nextList.isNotEmpty ? (nextList.first.createdAt ?? DateTime.now()) : DateTime.now());
          final authorId = isRecalled ? null : (nextList.isNotEmpty ? nextList.first.authorId : null);
          final authorName = isRecalled ? null : (nextList.isNotEmpty ? nextList.first.authorName : null);

          ref.read(chatV2ChannelsProvider.notifier).updateChannelSnippet(
            channelId,
            lastMessage: updatedSnippet,
            lastMessageDate: updatedDate,
            authorId: authorId,
            authorName: authorName,
          );
        } catch (_) {}
      } else {
        if (!isRecalled) {
          ChatV2MessageLocalCache.removeMessage(channelId, messageId);
        }
      }

      // Đồng bộ gỡ ghim nếu tin nhắn bị xóa/thu hồi đang được ghim
      try {
        ref.read(chatV2PinnedMessagesProvider(channelId).notifier).removePin(messageId);
      } catch (_) {}
    } catch (e) {
      rethrow;
    }
  }

  Future<void> sendPoll({
    required String question,
    required List<String> options,
    bool allowMultiple = false,
  }) async {
    final channelId = arg;
    final repo = ref.read(chatV2RepositoryProvider);
    final user = ref.read(authControllerProvider).valueOrNull;

    final meta = user?.userMetadata;
    final partnerId = meta?['partner_id']?.toString() ??
        meta?['partner']?['id']?.toString();
    final userId = user?.id;
    final userName = meta?['name']?.toString() ?? 'Tôi';

    final sentMsg = await repo.sendPoll(
      channelId: channelId,
      question: question,
      options: options,
      allowMultiple: allowMultiple,
      currentPartnerId: partnerId,
      currentUserId: userId,
      authorName: userName,
    );

    final currentList = state.valueOrNull ?? const [];
    final updatedList = [sentMsg, ...currentList.where((m) => m.id != sentMsg.id)];
    ChatV2MessageLocalCache.set(channelId, updatedList);
    state = AsyncData(updatedList);

    ref.read(chatV2LastSentTrackerProvider.notifier).recordSent(channelId, '📊 [Bình chọn] $question');
    ref.read(chatV2ReadStateProvider.notifier).markChannelAsRead(channelId);

    final pinned = ChatV2ChannelLocalCache.getPinnedDirectChannel(channelId);
    if (pinned != null) {
      ChatV2ChannelLocalCache.pinDirectChannel(pinned.copyWith(
        lastMessage: '📊 [Bình chọn] $question',
        lastMessageDate: DateTime.now(),
      ));
    }

    // ref.invalidate(chatV2ChannelsProvider);
  }

  Future<void> votePoll(String messageId, int optionId) async {
    final channelId = arg;
    final repo = ref.read(chatV2RepositoryProvider);
    final user = ref.read(authControllerProvider).valueOrNull;

    final meta = user?.userMetadata;
    final partnerIdStr = meta?['partner_id']?.toString() ??
        meta?['partner']?['id']?.toString();
    final partnerId = int.tryParse(partnerIdStr ?? '');
    final partnerName = meta?['name']?.toString() ?? 'Tôi';

    // 1. Optimistic Update locally
    final currentList = state.valueOrNull ?? const [];
    final targetMsg = currentList.firstWhereOrNull((m) => m.id == messageId);
    if (targetMsg != null && targetMsg.isPollMessage && targetMsg.poll != null) {
      final currentPoll = targetMsg.poll!;
      final updatedOptions = <ChatV2PollOption>[];
      final isMulti = currentPoll.allowMultiple;
      final alreadyVoted = currentPoll.options.firstWhereOrNull((o) => o.id == optionId)?.hasVoted(partnerId) ?? false;

      for (final opt in currentPoll.options) {
        if (opt.id == optionId) {
          final newVoters = List<int>.from(opt.voterIds);
          final newNames = List<String>.from(opt.voterNames);
          if (alreadyVoted) {
            final idx = newVoters.indexOf(partnerId!);
            if (idx >= 0) {
              newVoters.removeAt(idx);
              if (idx < newNames.length) newNames.removeAt(idx);
            }
          } else if (partnerId != null) {
            newVoters.add(partnerId);
            newNames.add(partnerName);
          }
          updatedOptions.add(opt.copyWith(
            voterIds: newVoters,
            voterNames: newNames,
            voteCount: newVoters.length,
          ));
        } else {
          if (!isMulti && !alreadyVoted && partnerId != null) {
            // Remove user from other options
            final newVoters = List<int>.from(opt.voterIds);
            final newNames = List<String>.from(opt.voterNames);
            final idx = newVoters.indexOf(partnerId);
            if (idx >= 0) {
              newVoters.removeAt(idx);
              if (idx < newNames.length) newNames.removeAt(idx);
            }
            updatedOptions.add(opt.copyWith(
              voterIds: newVoters,
              voterNames: newNames,
              voteCount: newVoters.length,
            ));
          } else {
            updatedOptions.add(opt);
          }
        }
      }

      final newTotalVotes = updatedOptions.fold(0, (sum, o) => sum + o.voteCount);
      final newPoll = ChatV2Poll(
        id: currentPoll.id,
        question: currentPoll.question,
        options: updatedOptions,
        allowMultiple: currentPoll.allowMultiple,
        creatorId: currentPoll.creatorId,
        creatorName: currentPoll.creatorName,
        totalVotes: newTotalVotes,
        totalVoters: updatedOptions.map((o) => o.voterIds).expand((x) => x).toSet().length,
      );

      final newBody = newPoll.toMessageHtml();
      final updatedMsg = targetMsg.copyWith(
        content: newBody,
        rawBody: newBody,
      );

      final optimisticList = currentList.map((m) => m.id == messageId ? updatedMsg : m).toList();
      state = AsyncData(optimisticList);
      ChatV2MessageLocalCache.set(channelId, optimisticList);
    }

    try {
      final updatedPoll = await repo.votePoll(messageId: messageId, optionId: optionId);
      if (updatedPoll != null) {
        final newBody = updatedPoll.toMessageHtml();
        final freshList = (state.valueOrNull ?? const []).map((m) {
          if (m.id == messageId) {
            return m.copyWith(
              content: newBody,
              rawBody: newBody,
            );
          }
          return m;
        }).toList();
        state = AsyncData(freshList);
        ChatV2MessageLocalCache.set(channelId, freshList);
      }
    } catch (e) {
      if (kDebugMode) {
        debugPrint('Vote poll error: $e');
      }
    }
  }

  Future<void> toggleReaction(String messageId, String emoji) async {
    final channelId = arg;
    final repo = ref.read(chatV2RepositoryProvider);
    final user = ref.read(authControllerProvider).valueOrNull;

    final meta = user?.userMetadata;
    final partnerIdStr = meta?['partner_id']?.toString() ??
        meta?['partner']?['id']?.toString();
    final partnerId = int.tryParse(partnerIdStr ?? '');
    final partnerName = meta?['name']?.toString() ?? 'Tôi';

    // 1. Optimistic Update locally
    final currentList = state.valueOrNull ?? const [];
    final targetMsg = currentList.firstWhereOrNull((m) => m.id == messageId);
    if (targetMsg != null && partnerId != null) {
      final currentReactions = List<ChatV2Reaction>.from(targetMsg.reactions);
      final existingIndex = currentReactions.indexWhere((r) => r.content == emoji);

      if (existingIndex >= 0) {
        // Có reaction này rồi
        final r = currentReactions[existingIndex];
        if (r.hasMe) {
          // Bỏ reaction
          final newCount = r.count - 1;
          if (newCount <= 0) {
            currentReactions.removeAt(existingIndex);
          } else {
            final newPartners = List<dynamic>.from(r.partners)..removeWhere((p) => p['id'] == partnerId);
            currentReactions[existingIndex] = r.copyWith(count: newCount, partners: newPartners, hasMe: false);
          }
        } else {
          // Thêm reaction mình vào list đã có người thả
          final newPartners = List<dynamic>.from(r.partners)..add({'id': partnerId, 'name': partnerName});
          currentReactions[existingIndex] = r.copyWith(count: r.count + 1, partners: newPartners, hasMe: true);
        }
      } else {
        // Chưa ai thả emoji này, tạo mới
        currentReactions.add(ChatV2Reaction(
          content: emoji,
          count: 1,
          partners: [{'id': partnerId, 'name': partnerName}],
          hasMe: true,
        ));
      }

      final updatedMsg = targetMsg.copyWith(reactions: currentReactions);
      final optimisticList = currentList.map((m) => m.id == messageId ? updatedMsg : m).toList();
      state = AsyncData(optimisticList);
      ChatV2MessageLocalCache.set(channelId, optimisticList);
    }

    // 2. Network Call
    try {
      final updatedReactions = await repo.toggleReaction(messageId: messageId, content: emoji);
      if (updatedReactions != null) {
        final freshList = (state.valueOrNull ?? const []).map((m) {
          if (m.id == messageId) {
            return m.copyWith(reactions: updatedReactions);
          }
          return m;
        }).toList();
        state = AsyncData(freshList);
        ChatV2MessageLocalCache.set(channelId, freshList);
      }
    } catch (e) {
      if (kDebugMode) {
        debugPrint('Toggle reaction error: $e');
      }
    }
  }

  Future<bool> togglePinMessage(String messageId) async {
    final channelId = arg;
    final repo = ref.read(chatV2RepositoryProvider);
    final currentList = state.valueOrNull ?? const [];

    // Tìm targetMsg trong currentList hoặc từ pinnedMessagesProvider
    ChatV2Message? targetMsg = currentList.firstWhereOrNull((m) => m.id == messageId);
    final pinnedNotifier = ref.read(chatV2PinnedMessagesProvider(channelId).notifier);
    final currentPinnedList = ref.read(chatV2PinnedMessagesProvider(channelId)).valueOrNull ?? const [];
    targetMsg ??= currentPinnedList.firstWhereOrNull((m) => m.id == messageId);

    if (targetMsg == null) return false;

    // 1. Optimistic Update locally
    final isCurrentlyPinned = targetMsg.isPinned;
    final updatedMsg = targetMsg.copyWith(
      pinnedAt: isCurrentlyPinned ? null : DateTime.now().toIso8601String(),
      clearPinnedAt: isCurrentlyPinned,
    );

    if (currentList.any((m) => m.id == messageId)) {
      final optimisticList = currentList.map((m) => m.id == messageId ? updatedMsg : m).toList();
      state = AsyncData(optimisticList);
      ChatV2MessageLocalCache.set(channelId, optimisticList);
    }

    if (isCurrentlyPinned) {
      pinnedNotifier.removePin(messageId);
    } else {
      pinnedNotifier.addOrUpdatePin(updatedMsg);
    }

    // 2. Network Call with rollback on failure
    try {
      final isPinned = await repo.togglePinMessage(
        channelId: channelId,
        messageId: messageId,
        pinned: !isCurrentlyPinned,
      );
      final verifiedMsg = targetMsg.copyWith(
        pinnedAt: isPinned ? (targetMsg.pinnedAt ?? DateTime.now().toIso8601String()) : null,
        clearPinnedAt: !isPinned,
      );

      final latestList = state.valueOrNull ?? [];
      if (latestList.any((m) => m.id == messageId)) {
        final confirmedList = latestList.map((m) => m.id == messageId ? verifiedMsg : m).toList();
        state = AsyncData(confirmedList);
        ChatV2MessageLocalCache.set(channelId, confirmedList);
      }

      if (isPinned) {
        final pinTimestamp = verifiedMsg.pinnedAt ?? DateTime.now().toIso8601String();
        final pinnedWithTime = verifiedMsg.copyWith(pinnedAt: pinTimestamp);
        pinnedNotifier.addOrUpdatePin(pinnedWithTime);
      } else {
        pinnedNotifier.removePin(messageId);
      }

      final cachedList = ChatV2MessageLocalCache.get(channelId);
      if (cachedList != null && cachedList.any((m) => m.id == messageId)) {
        final updatedCache = cachedList.map((m) => m.id == messageId ? verifiedMsg : m).toList();
        ChatV2MessageLocalCache.set(channelId, updatedCache);
      }
      return isPinned;
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[ChatV2MessagesNotifier] togglePinMessage error: $e');
      }
      // Rollback on failure
      state = AsyncData(currentList);
      ChatV2MessageLocalCache.set(channelId, currentList);
      pinnedNotifier.updatePinned(currentPinnedList);
      rethrow;
    }
  }

  /// Tạo Ticket trực tiếp từ phòng chat qua endpoint chuyên biệt của Odoo Discuss
  /// và kích hoạt đồng bộ tin nhắn mới để hiển thị thẻ Ticket từ hệ thống.
  Future<Map<String, dynamic>> createTicketFromChat(String title) async {
    final trimmed = title.trim();
    if (trimmed.isEmpty) {
      throw ArgumentError('Tiêu đề ticket không được để trống');
    }
    final repo = ref.read(chatV2RepositoryProvider);
    final res = await repo.createTicketFromChat(
      channelId: arg,
      title: trimmed,
    );
    _lastActiveTime = DateTime.now();
    _scheduleNextPoll(const Duration(milliseconds: 350));
    return res;
  }
}

