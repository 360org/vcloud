import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:collection/collection.dart';
import '../../../core/api/odoo_api_client.dart';
import '../../../core/error/failure.dart';
import '../../../core/utils/app_lifecycle_manager.dart';
import '../../auth/application/auth_controller.dart';
import 'chat_v2_presence_controller.dart';
import 'chat_v2_read_state_controller.dart';
import '../data/chat_v2_realtime_service.dart';
import '../data/chat_v2_repository.dart';
import '../data/odoo_bus_service.dart';
import '../data/models/chat_v2_channel.dart';
import '../presentation/widgets/chat_v2_in_app_banner.dart';
import 'chat_v2_messages_controller.dart';

const int kInitialChannelsLimit = 30;
const int kPollingChannelsLimit = 20;
const int kLoadMoreChannelsLimit = 30;

enum ChatV2SyncStatus {
  synced,
  connecting,
  offline,
  serverTimeout,
  serverError,
}

ChatV2SyncStatus classifySyncError(Object error) {
  if (error is Failure) {
    final code = error.statusCode;
    if (code == 504 || code == 408) {
      return ChatV2SyncStatus.serverTimeout;
    }
    if (code != null && code >= 500 && code < 600) {
      return ChatV2SyncStatus.serverError;
    }
    if (error.cause != null) {
      return classifySyncError(error.cause!);
    }
  }
  if (error is TimeoutException) {
    return ChatV2SyncStatus.serverTimeout;
  }
  if (error is SocketException || error is HandshakeException) {
    return ChatV2SyncStatus.offline;
  }

  final errStr = error.toString().toLowerCase();
  if (errStr.contains('timeoutexception') ||
      errStr.contains('hết thời gian chờ') ||
      errStr.contains('timed out') ||
      errStr.contains('504') ||
      errStr.contains('408') ||
      errStr.contains('gateway timeout')) {
    return ChatV2SyncStatus.serverTimeout;
  }
  if (errStr.contains('500') ||
      errStr.contains('502') ||
      errStr.contains('503') ||
      errStr.contains('server_error') ||
      errStr.contains('internal server error') ||
      errStr.contains('bad gateway') ||
      errStr.contains('service unavailable')) {
    return ChatV2SyncStatus.serverError;
  }
  if (errStr.contains('socketexception') ||
      errStr.contains('handshakeexception') ||
      errStr.contains('failed host lookup') ||
      errStr.contains('network is unreachable') ||
      errStr.contains('connection refused') ||
      errStr.contains('connection reset') ||
      errStr.contains('connection closed')) {
    return ChatV2SyncStatus.offline;
  }
  return ChatV2SyncStatus.offline;
}

final chatV2SyncStatusProvider = StateProvider<ChatV2SyncStatus>((ref) {
  return ChatV2SyncStatus.synced;
});

final chatV2ChannelsProvider =
    AsyncNotifierProvider<ChatV2ChannelsNotifier, List<ChatV2Channel>>(
  ChatV2ChannelsNotifier.new,
);

class ChatV2ChannelLocalCache {
  static List<ChatV2Channel> _cached = const [];
  static final Map<String, ChatV2Channel> _pinnedDirectChannels = {};
  static const _storage = FlutterSecureStorage(
    aOptions: AndroidOptions(
      encryptedSharedPreferences: true,
      resetOnError: false,
    ),
  );
  static String _activeScope = '';

  static String _key(String base) => _activeScope.isEmpty ? base : '${_activeScope}_$base';

  static String get _storageKey => _key('pinned_direct_channels_v2');
  static String get _channelsCacheKey => _key('cached_channels_v3');
  static String get _unreadCacheKey => _key('cached_unread_count_v3');
  static String get _pinnedIdsKey => _key('user_pinned_channel_ids');
  static String get _mutedIdsKey => _key('user_muted_channel_ids');
  static String get _nicknamesKey => _key('user_channel_nicknames_v1');
  static bool _initialized = false;
  static bool _hasFullServerList = false;
  static int _unreadDeltaSinceMeta = 0;
  static List<String> _userPinnedOrder = [];
  static Set<String> _userPinnedIds = {};
  static Set<String> _userMutedIds = {};
  static Map<String, String> _customNicknames = {};

  static List<ChatV2Channel> get cached => _cached;
  static bool get hasFullServerList => _hasFullServerList;
  static int get unreadDeltaSinceMeta => _unreadDeltaSinceMeta;
  static void resetUnreadDeltaSinceMeta() {
    _unreadDeltaSinceMeta = 0;
  }
  static Timer? _channelsPersistTimer;
  static const Duration _persistDebounce = Duration(milliseconds: 500);
  static const int _maxPersistedChannels = 200;
  static final Set<String> _recentlyDeletedChannelIds = {};

  static void markMessageDeleted(String channelId) {
    if (channelId.isNotEmpty) {
      _recentlyDeletedChannelIds.add(channelId);
    }
  }

  static bool _shouldPreferLocalPreview(ChatV2Channel local, ChatV2Channel api) {
    if (_recentlyDeletedChannelIds.contains(local.id)) return false;
    if (local.lastMessage == null || local.lastMessage!.trim().isEmpty) return false;
    if (local.lastMessageDate == null) return false;
    if (api.lastMessageDate == null) return true;
    return local.lastMessageDate!.toUtc().isAfter(api.lastMessageDate!.toUtc());
  }

  static String? _mergeLastMessage(ChatV2Channel local, ChatV2Channel api) {
    if (api.lastMessage == null || api.lastMessage!.trim().isEmpty) {
      if (_recentlyDeletedChannelIds.contains(local.id)) return api.lastMessage;
      return local.lastMessage;
    }
    if (local.lastMessage == null || local.lastMessage!.trim().isEmpty) {
      return api.lastMessage;
    }
    if (_shouldPreferLocalPreview(local, api)) {
      return local.lastMessage;
    }
    return api.lastMessage;
  }

  static DateTime? _mergeLastMessageDate(ChatV2Channel local, ChatV2Channel api) {
    final isDeleted = _recentlyDeletedChannelIds.contains(local.id);
    final cachedFirst = isDeleted ? null : ChatV2MessageLocalCache.getLatestMessage(local.id);
    final cachedDate = cachedFirst?.createdAt;

    final localDate = cachedDate ?? local.lastMessageDate;
    if (api.lastMessageDate == null) return isDeleted ? null : localDate;
    if (local.lastMessage == null || local.lastMessage!.trim().isEmpty) {
      return api.lastMessageDate ?? localDate;
    }
    if (!isDeleted &&
        localDate != null &&
        localDate.toUtc().isAfter(api.lastMessageDate!.toUtc())) {
      return localDate;
    }
    return api.lastMessageDate;
  }

  static ChatV2Channel? getPinnedDirectChannel(String id) => _pinnedDirectChannels[id];

  static String get activeScope => _activeScope;

  static String computeScope({
    String? baseUrl,
    String? db,
    String? userId,
  }) {
    final session = odooApiClient.session;
    final resolvedBaseUrl = (baseUrl ??
            ((session?.baseUrl.isNotEmpty ?? false) ? session!.baseUrl : null) ??
            odooApiClient.baseUrl)
        .trim()
        .toLowerCase()
        .replaceFirst(RegExp(r'/+$'), '');
    final resolvedDb = (db ?? session?.db ?? '').trim();
    final resolvedUid = (userId ?? session?.uid.toString() ?? '').trim();
    if (resolvedDb.isEmpty && resolvedUid.isEmpty) return '';
    final safeBase = resolvedBaseUrl.replaceAll(RegExp(r'[^a-z0-9._-]'), '_');
    return '${safeBase}_${resolvedDb}_$resolvedUid';
  }

  static Future<void> init({String? baseUrl, String? db, String? userId}) async {
    final newScope = computeScope(baseUrl: baseUrl, db: db, userId: userId);

    if (_initialized && _activeScope == newScope) return;

    _activeScope = newScope;
    _cached = const [];
    _hasFullServerList = false;
    _pinnedDirectChannels.clear();
    _userPinnedOrder = [];
    _userPinnedIds = {};
    _userMutedIds = {};
    _customNicknames = {};
    _lastKnownUnread = 0;
    _unreadDeltaSinceMeta = 0;

    try {
      final nicknamesData = await _storage.read(key: _nicknamesKey);
      if (nicknamesData != null && nicknamesData.isNotEmpty) {
        final Map<String, dynamic> decoded = jsonDecode(nicknamesData);
        _customNicknames = decoded.map((k, v) => MapEntry(k.toString(), v.toString()));
      }

      final data = await _storage.read(key: _storageKey);
      if (data != null && data.isNotEmpty) {
        final dynamic decoded = jsonDecode(data);
        bool dirtyPinned = false;
        List<dynamic> pinnedItems = const [];
        if (decoded is Map<String, dynamic>) {
          final storedScope = decoded['scope']?.toString() ?? '';
          if (storedScope == _activeScope && decoded['channels'] is List) {
            pinnedItems = decoded['channels'] as List<dynamic>;
          } else {
            dirtyPinned = true;
          }
        } else if (decoded is List) {
          if (_activeScope.isEmpty) {
            pinnedItems = decoded;
          } else {
            dirtyPinned = true;
          }
        }
        for (final item in pinnedItems) {
          if (item is Map<String, dynamic>) {
            final ch = ChatV2Channel.fromJson(item);
            final isGroupOrInternal = ch.isGroup ||
                ch.channelType == 'channel' ||
                ch.channelType == 'group' ||
                ch.channelType == 'livechat' ||
                ch.isLivechat ||
                ch.memberCount > 2 ||
                ch.name.toLowerCase().contains('internal');
            if (isGroupOrInternal) {
              dirtyPinned = true;
            } else {
              _pinnedDirectChannels[ch.id] = ch;
            }
          }
        }
        if (dirtyPinned) {
          _saveToStorage();
        }
      }

      final channelsData = await _storage.read(key: _channelsCacheKey);
      if (channelsData != null && channelsData.isNotEmpty) {
        final List<dynamic> decoded = jsonDecode(channelsData);
        final loaded = <ChatV2Channel>[];
        for (final item in decoded) {
          if (item is Map<String, dynamic>) {
            final ch = ChatV2Channel.fromJson(item);
            // Dọn dẹp tên kênh bị ô nhiễm trong disk cache
            final cleanedName = ChatV2Channel.cleanChannelName(ch.name);
            loaded.add(ch.copyWith(name: cleanedName));
          }
        }
        if (loaded.isNotEmpty) {
          set(loaded, fromServerFullList: loaded.length > 1);
        }
      }

      final unreadData = await _storage.read(key: _unreadCacheKey);
      if (unreadData != null && unreadData.isNotEmpty) {
        _lastKnownUnread = int.tryParse(unreadData) ?? _lastKnownUnread;
      }

      final pinnedIdsData = await _storage.read(key: _pinnedIdsKey);
      if (pinnedIdsData != null && pinnedIdsData.isNotEmpty) {
        final List<dynamic> decoded = jsonDecode(pinnedIdsData);
        _userPinnedOrder = decoded.map((e) => e.toString()).toList();
        _userPinnedIds = _userPinnedOrder.toSet();
      }

      final mutedIdsData = await _storage.read(key: _mutedIdsKey);
      if (mutedIdsData != null && mutedIdsData.isNotEmpty) {
        final List<dynamic> decoded = jsonDecode(mutedIdsData);
        _userMutedIds = decoded.map((e) => e.toString()).toSet();
      }
    } catch (_) {}
    _initialized = true;
  }

  static VoidCallback? onCacheUpdated;

  static bool isUserPinned(String channelId) => _userPinnedIds.contains(channelId);

  static int getPinnedIndex(String channelId) {
    final idx = _userPinnedOrder.indexOf(channelId);
    return idx != -1 ? idx : 999999;
  }

  static void toggleUserPin(String channelId) {
    if (_userPinnedIds.contains(channelId)) {
      _userPinnedIds.remove(channelId);
      _userPinnedOrder.remove(channelId);
    } else {
      _userPinnedIds.add(channelId);
      if (!_userPinnedOrder.contains(channelId)) {
        _userPinnedOrder.add(channelId);
      }
    }
    _saveUserPinnedIds();
    // Force re-sort via set()
    set(_cached);
  }

  static Future<void> _saveUserPinnedIds() async {
    try {
      await _storage.write(key: _pinnedIdsKey, value: jsonEncode(_userPinnedOrder));
    } catch (_) {}
  }

  static bool isUserMuted(String channelId) => _userMutedIds.contains(channelId);

  static void setUserMuted(String channelId, bool isMuted) {
    if (isMuted) {
      _userMutedIds.add(channelId);
    } else {
      _userMutedIds.remove(channelId);
    }
    _saveUserMutedIds();
    final currentCached = List<ChatV2Channel>.from(_cached);
    final idx = currentCached.indexWhere((c) => c.id == channelId);
    if (idx != -1) {
      currentCached[idx] = currentCached[idx].copyWith(isMuted: isMuted);
      set(currentCached);
    } else {
      set(_cached);
    }
    if (_pinnedDirectChannels.containsKey(channelId)) {
      _pinnedDirectChannels[channelId] = _pinnedDirectChannels[channelId]!.copyWith(isMuted: isMuted);
      _saveToStorage();
    }
    onCacheUpdated?.call();
  }

  static void toggleUserMute(String channelId) {
    final nextMuted = !_userMutedIds.contains(channelId);
    setUserMuted(channelId, nextMuted);
  }

  static Future<void> _saveUserMutedIds() async {
    try {
      await _storage.write(key: _mutedIdsKey, value: jsonEncode(_userMutedIds.toList()));
    } catch (_) {}
  }

  static String? getCustomNickname(String channelId) => _customNicknames[channelId];

  static Future<void> setCustomNickname(String channelId, String nickname) async {
    final trimmed = nickname.trim();
    if (trimmed.isEmpty) {
      _customNicknames.remove(channelId);
    } else {
      _customNicknames[channelId] = trimmed;
    }
    await _storage.write(key: _nicknamesKey, value: jsonEncode(_customNicknames)).catchError((_) {});

    final currentCached = List<ChatV2Channel>.from(_cached);
    final idx = currentCached.indexWhere((c) => c.id == channelId);
    if (idx != -1) {
      final old = currentCached[idx];
      currentCached[idx] = old.copyWith(
        customNickname: trimmed.isNotEmpty ? trimmed : null,
        clearCustomNickname: trimmed.isEmpty,
      );
      set(currentCached);
    } else if (_pinnedDirectChannels.containsKey(channelId)) {
      final old = _pinnedDirectChannels[channelId]!;
      _pinnedDirectChannels[channelId] = old.copyWith(
        customNickname: trimmed.isNotEmpty ? trimmed : null,
        clearCustomNickname: trimmed.isEmpty,
      );
      _saveToStorage();
      onCacheUpdated?.call();
    }
  }

  static void pinDirectChannel(ChatV2Channel channel) {
    final lower = channel.name.trim().toLowerCase();
    final isNotDirect = channel.isGroup ||
        channel.channelType == 'group' ||
        channel.channelType == 'channel' ||
        channel.channelType == 'livechat' ||
        channel.isLivechat ||
        channel.memberCount > 2 ||
        lower == 'internal' ||
        lower.contains('tư vấn') ||
        lower.contains('hỗ trợ') ||
        lower.contains('cskh') ||
        lower.contains('support');
    if (isNotDirect) {
      if (_pinnedDirectChannels.containsKey(channel.id)) {
        _pinnedDirectChannels.remove(channel.id);
        _saveToStorage();
      }
      return;
    }
    _pinnedDirectChannels[channel.id] = channel;
    set(_cached.isNotEmpty ? _cached : [channel]);
    _saveToStorage();
    onCacheUpdated?.call();
  }

  static void removePinnedDirectChannel(String channelId) {
    if (_pinnedDirectChannels.containsKey(channelId)) {
      _pinnedDirectChannels.remove(channelId);
      _saveToStorage();
      onCacheUpdated?.call();
    }
  }

  static void updateChannel(ChatV2Channel channel, {bool addIfMissing = true}) {
    final currentCached = List<ChatV2Channel>.from(_cached);
    final idx = currentCached.indexWhere((c) => c.id == channel.id);
    if (idx != -1) {
      currentCached[idx] = channel;
      set(currentCached);
    } else if (addIfMissing) {
      currentCached.add(channel);
      set(currentCached);
    }
    _saveToStorage();
    onCacheUpdated?.call();
  }


  static void updateChannelLastMessage(
    String channelId, {
    required String lastMessage,
    required DateTime lastMessageDate,
    String? authorId,
    String? authorName,
    int? unreadCount,
    bool addIfMissing = true,
  }) {
    if (_pinnedDirectChannels.containsKey(channelId)) {
      final old = _pinnedDirectChannels[channelId]!;
      _pinnedDirectChannels[channelId] = old.copyWith(
        lastMessage: lastMessage,
        lastMessageDate: lastMessageDate,
        lastMessageAuthorId: authorId ?? old.lastMessageAuthorId,
        lastMessageAuthorName: authorName ?? old.lastMessageAuthorName,
        unreadCount: unreadCount ?? 0,
      );
    }
    final currentCached = List<ChatV2Channel>.from(_cached);
    final idx = currentCached.indexWhere((c) => c.id == channelId);
    if (idx != -1) {
      final old = currentCached[idx];
      currentCached[idx] = old.copyWith(
        lastMessage: lastMessage,
        lastMessageDate: lastMessageDate,
        lastMessageAuthorId: authorId ?? old.lastMessageAuthorId,
        lastMessageAuthorName: authorName ?? old.lastMessageAuthorName,
        unreadCount: unreadCount ?? (authorId != null ? 0 : old.unreadCount),
      );
      set(currentCached);
    } else if (addIfMissing) {
      final fallbackCh = _pinnedDirectChannels[channelId] ??
          ChatV2Channel(
            id: channelId,
            name: authorName != null && authorName.isNotEmpty ? authorName : 'Trò chuyện',
            channelType: 'chat',
            isGroup: false,
            memberCount: 2,
            lastMessage: lastMessage,
            lastMessageDate: lastMessageDate,
            lastMessageAuthorId: authorId,
            lastMessageAuthorName: authorName,
            unreadCount: unreadCount ?? 0,
          );
      currentCached.insert(0, fallbackCh);
      set(currentCached);
    } else if (_pinnedDirectChannels.containsKey(channelId)) {
      set(_cached);
    }
    _saveToStorage();
    onCacheUpdated?.call();
  }

  static void markChannelAsRead(String channelId) {
    bool wasUnread = false;
    if (_pinnedDirectChannels.containsKey(channelId)) {
      final old = _pinnedDirectChannels[channelId]!;
      if (old.unreadCount > 0) wasUnread = true;
      _pinnedDirectChannels[channelId] = old.copyWith(unreadCount: 0);
    }
    final currentCached = List<ChatV2Channel>.from(_cached);
    final idx = currentCached.indexWhere((c) => c.id == channelId);
    if (idx != -1) {
      if (currentCached[idx].unreadCount > 0) wasUnread = true;
      currentCached[idx] = currentCached[idx].copyWith(unreadCount: 0);
      if (wasUnread) {
        _unreadDeltaSinceMeta--;
      }
      set(currentCached);
    } else {
      if (wasUnread) {
        _unreadDeltaSinceMeta--;
      }
      if (_pinnedDirectChannels.containsKey(channelId)) {
        set(_cached);
      }
    }
    _saveToStorage();
    onCacheUpdated?.call();
  }

  static void markChannelAsUnread(String channelId) {
    bool wasRead = false;
    if (_pinnedDirectChannels.containsKey(channelId)) {
      final old = _pinnedDirectChannels[channelId]!;
      if (old.unreadCount <= 0) wasRead = true;
      _pinnedDirectChannels[channelId] = old.copyWith(
        unreadCount: old.unreadCount > 0 ? old.unreadCount : 1,
      );
    }
    final currentCached = List<ChatV2Channel>.from(_cached);
    final idx = currentCached.indexWhere((c) => c.id == channelId);
    if (idx != -1) {
      final count = currentCached[idx].unreadCount;
      if (count <= 0) wasRead = true;
      currentCached[idx] = currentCached[idx].copyWith(
        unreadCount: count > 0 ? count : 1,
      );
      if (wasRead) {
        _unreadDeltaSinceMeta++;
      }
      set(currentCached);
    } else {
      if (wasRead) {
        _unreadDeltaSinceMeta++;
      }
      if (_pinnedDirectChannels.containsKey(channelId)) {
        set(_cached);
      }
    }
    _saveToStorage();
    onCacheUpdated?.call();
  }

  static Future<void> _saveToStorage() async {
    try {
      final list = _pinnedDirectChannels.values.map((c) => c.toMap()).toList();
      await _storage.write(
        key: _storageKey,
        value: jsonEncode(<String, dynamic>{
          'scope': _activeScope,
          'channels': list,
        }),
      );
    } catch (_) {}
  }

  static void _saveCachedChannelsToStorage() {
    if (!_initialized) return;
    _channelsPersistTimer?.cancel();
    final scopeSnapshot = _activeScope;
    final keySnapshot = _channelsCacheKey;
    final unreadKeySnapshot = _unreadCacheKey;
    _channelsPersistTimer = Timer(_persistDebounce, () async {
      if (scopeSnapshot != _activeScope) return;
      try {
        final topChannels =
            _cached.take(_maxPersistedChannels).map((c) => c.toMap()).toList();
        await _storage.write(key: keySnapshot, value: jsonEncode(topChannels));
        if (_lastKnownUnread > 0) {
          await _storage.write(
              key: unreadKeySnapshot, value: _lastKnownUnread.toString());
        }
      } catch (_) {}
    });
  }

  static void saveUnreadCount(int unread) {
    _lastKnownUnread = unread;
    _storage.write(key: _unreadCacheKey, value: unread.toString()).catchError((_) {});
  }

  static void set(
    List<ChatV2Channel> channels, {
    bool fromServerFullList = false,
    bool mergeWithExisting = false,
  }) {
    if (fromServerFullList) {
      _hasFullServerList = true;
    }
    final map = <String, ChatV2Channel>{};
    final currentLocalMap = {for (final ch in _cached) ch.id: ch};

    for (final c in channels) {
      final cachedFirst = ChatV2MessageLocalCache.getLatestMessage(c.id);
      final cachedDate = cachedFirst?.createdAt;
      String? cachedContent;
      if (cachedDate != null && (c.lastMessageDate == null || cachedDate.toUtc().isAfter(c.lastMessageDate!.toUtc()))) {
        if (cachedFirst != null) {
          final contentLower = cachedFirst.content.toLowerCase().trim();
          final isVoice = cachedFirst.hasAudio ||
              contentLower.endsWith('.webm') ||
              contentLower.endsWith('.mp3') ||
              contentLower.endsWith('.m4a') ||
              contentLower.endsWith('.wav') ||
              contentLower.endsWith('.aac') ||
              contentLower.endsWith('.ogg') ||
              contentLower.endsWith('.opus') ||
              contentLower.endsWith('.flac') ||
              contentLower.endsWith('.amr') ||
              contentLower.startsWith('voice_') ||
              contentLower.contains('voice_') ||
              contentLower.contains('audio_') ||
              contentLower == '[ghi âm]' ||
              contentLower == 'ghi âm';
          final isImage = contentLower.endsWith('.png') ||
              contentLower.endsWith('.jpg') ||
              contentLower.endsWith('.jpeg') ||
              contentLower.endsWith('.gif') ||
              contentLower.endsWith('.webp') ||
              contentLower.endsWith('.svg') ||
              contentLower.endsWith('.bmp') ||
              contentLower.endsWith('.ico') ||
              contentLower.endsWith('.heic') ||
              contentLower.endsWith('.heif') ||
              contentLower.startsWith('scaled_') ||
              contentLower.startsWith('image_picker_') ||
              contentLower == '[hình ảnh]' ||
              contentLower == 'hình ảnh';
          final isDoc = contentLower.endsWith('.docx') ||
              contentLower.endsWith('.pdf') ||
              contentLower.endsWith('.xlsx') ||
              contentLower.endsWith('.xls') ||
              contentLower.endsWith('.doc') ||
              contentLower.endsWith('.zip') ||
              contentLower.endsWith('.txt') ||
              contentLower.endsWith('.md') ||
              contentLower.endsWith('.markdown') ||
              contentLower.endsWith('.csv') ||
              contentLower.endsWith('.json') ||
              contentLower.endsWith('.xml') ||
              contentLower.endsWith('.rar') ||
              contentLower.endsWith('.7z') ||
              contentLower.endsWith('.tar') ||
              contentLower.endsWith('.gz') ||
              contentLower.endsWith('.apk') ||
              contentLower.endsWith('.ipa') ||
              contentLower.endsWith('.sql') ||
              contentLower.endsWith('.log') ||
              contentLower.endsWith('.pptx') ||
              contentLower.endsWith('.ppt') ||
              contentLower == '[tập tin]' ||
              contentLower == 'tệp tin' ||
              contentLower == '[tài liệu]' ||
              contentLower == 'tài liệu';
          if (cachedFirst.content.isNotEmpty) {
            if (isVoice) {
              cachedContent = '[Ghi âm]';
            } else if (isImage) {
              cachedContent = '[Hình ảnh]';
            } else if (isDoc) {
              cachedContent = '[Tập tin]';
            } else {
              cachedContent = cachedFirst.content;
            }
          } else if (cachedFirst.attachments.isNotEmpty) {
            final att = cachedFirst.attachments.first;
            final attNameLower = att.name.toLowerCase().trim();
            final isAudioAtt = att.isAudio ||
                (att.mimetype != null && att.mimetype!.startsWith('audio/')) ||
                attNameLower.endsWith('.webm') ||
                attNameLower.endsWith('.mp3') ||
                attNameLower.endsWith('.m4a') ||
                attNameLower.endsWith('.wav') ||
                attNameLower.endsWith('.aac') ||
                attNameLower.endsWith('.ogg') ||
                attNameLower.endsWith('.opus') ||
                attNameLower.startsWith('voice_');
            final isImageAtt = att.isImage ||
                (att.mimetype != null && att.mimetype!.startsWith('image/')) ||
                attNameLower.endsWith('.png') ||
                attNameLower.endsWith('.jpg') ||
                attNameLower.endsWith('.jpeg') ||
                attNameLower.endsWith('.gif') ||
                attNameLower.endsWith('.webp') ||
                attNameLower.endsWith('.svg') ||
                attNameLower.endsWith('.bmp') ||
                attNameLower.endsWith('.ico') ||
                attNameLower.endsWith('.heic') ||
                attNameLower.startsWith('scaled_') ||
                attNameLower.startsWith('image_picker_');
            cachedContent = isAudioAtt
                ? '[Ghi âm]'
                : (isImageAtt ? '[Hình ảnh]' : '[Tập tin]');
          }
        }
      }

      final cleanName = ChatV2Channel.cleanChannelName(c.name);
      var resolvedChannel = c.copyWith(
        name: cleanName,
        lastMessageDate: cachedDate ?? c.lastMessageDate,
        lastMessage: cachedContent ?? c.lastMessage,
      );

      // ⚡ Instant Cache Preservation: Bảo vệ tin nhắn mới nhận từ Push Notification / Realtime.
      // Nếu localExisting có lastMessageDate mới hơn API trả về (do vừa nhận Push / Realtime),
      // giữ lại tin nhắn mới nhất đó để không bị lùi lại tin cũ do network lag từ API getChannels.
      final localExisting = currentLocalMap[c.id];
      if (localExisting != null) {
        if (resolvedChannel.members.isEmpty && localExisting.members.isNotEmpty) {
          resolvedChannel = resolvedChannel.copyWith(members: localExisting.members);
        }
        final localDate = localExisting.lastMessageDate;
        final apiDate = resolvedChannel.lastMessageDate;
        if (!_recentlyDeletedChannelIds.contains(c.id) &&
            localDate != null &&
            (apiDate == null || localDate.toUtc().isAfter(apiDate.toUtc()))) {
          resolvedChannel = resolvedChannel.copyWith(
            lastMessage: localExisting.lastMessage ?? resolvedChannel.lastMessage,
            lastMessageDate: localDate,
            lastMessageAuthorId: localExisting.lastMessageAuthorId ?? resolvedChannel.lastMessageAuthorId,
            lastMessageAuthorName: localExisting.lastMessageAuthorName ?? resolvedChannel.lastMessageAuthorName,
            unreadCount: (localExisting.unreadCount > resolvedChannel.unreadCount)
                ? localExisting.unreadCount
                : resolvedChannel.unreadCount,
          );
        } else if (!_recentlyDeletedChannelIds.contains(c.id) &&
            (resolvedChannel.lastMessage == null ||
                resolvedChannel.lastMessage!.trim().isEmpty) &&
            localExisting.lastMessage != null &&
            localExisting.lastMessage!.trim().isNotEmpty) {
          resolvedChannel = resolvedChannel.copyWith(
            lastMessage: localExisting.lastMessage,
            lastMessageAuthorId: localExisting.lastMessageAuthorId ?? resolvedChannel.lastMessageAuthorId,
            lastMessageAuthorName: localExisting.lastMessageAuthorName ?? resolvedChannel.lastMessageAuthorName,
          );
        }
      }

      map[c.id] = resolvedChannel;
    }

    // Bảo tồn các kênh chưa nằm trong payload mới:
    // - Khi mergeWithExisting == true (polling top 20, loadMore, search merge): giữ nguyên 100% kênh đã cuộn (#31..#90).
    // - Khi mergeWithExisting == false (build / pull-to-refresh): chỉ giữ lại kênh unread > 0 hoặc vừa nhắn < 24h.
    for (final entry in currentLocalMap.entries) {
      if (!map.containsKey(entry.key)) {
        final localCh = entry.value;
        if (mergeWithExisting ||
            localCh.unreadCount > 0 ||
            (localCh.lastMessageDate != null &&
                DateTime.now().difference(localCh.lastMessageDate!).inHours < 24)) {
          map[entry.key] = localCh;
        }
      }
    }
    bool cleanedPinned = false;
    for (final c in _pinnedDirectChannels.values) {
      if (map.containsKey(c.id)) {
        final existing = map[c.id]!;
        final isGroup = existing.isGroup ||
            existing.channelType == 'channel' ||
            existing.channelType == 'group' ||
            existing.channelType == 'livechat' ||
            existing.isLivechat ||
            existing.memberCount > 2 ||
            existing.name.toLowerCase() == 'internal';

        if (isGroup) {
          cleanedPinned = true;
          // Với kênh nhóm, tên từ API Odoo (existing.name) LUÔN là SSOT tuyệt đối
          map[c.id] = existing.copyWith(
            name: ChatV2Channel.cleanChannelName(existing.name),
            lastMessage: _mergeLastMessage(c, existing),
            lastMessageDate: _mergeLastMessageDate(c, existing),
          );
        } else {
          map[c.id] = existing.copyWith(
            name: ChatV2Channel.cleanChannelName(
              (c.name.isNotEmpty && c.name != 'Trò chuyện') ? c.name : existing.name,
            ),
            avatarUrl: (existing.avatarUrl != null && existing.avatarUrl!.isNotEmpty)
                ? existing.avatarUrl
                : c.avatarUrl,
            directPartnerId: (existing.directPartnerId != null && existing.directPartnerId!.isNotEmpty)
                ? existing.directPartnerId
                : c.directPartnerId,
            directPartnerName: (existing.directPartnerName != null && existing.directPartnerName!.isNotEmpty)
                ? existing.directPartnerName
                : c.directPartnerName,
            lastMessage: _mergeLastMessage(c, existing),
            lastMessageDate: _mergeLastMessageDate(c, existing),
          );
        }
      } else {
        final isGroup = c.isGroup ||
            c.channelType == 'channel' ||
            c.channelType == 'group' ||
            c.channelType == 'livechat' ||
            c.isLivechat ||
            c.memberCount > 2 ||
            c.name.toLowerCase().contains('internal');
        if (!isGroup) {
          map[c.id] = c;
        } else {
          cleanedPinned = true;
        }
      }
    }
    if (cleanedPinned) {
      _pinnedDirectChannels.removeWhere((id, ch) =>
          ch.isGroup ||
          ch.channelType == 'channel' ||
          ch.channelType == 'group' ||
          ch.channelType == 'livechat' ||
          ch.isLivechat ||
          ch.memberCount > 2 ||
          ch.name.toLowerCase().contains('internal'));
      _saveToStorage();
    }
    if (_customNicknames.isNotEmpty) {
      for (final entry in _customNicknames.entries) {
        if (map.containsKey(entry.key)) {
          final ch = map[entry.key]!;
          if (!ch.isGroup) {
            map[entry.key] = ch.copyWith(customNickname: entry.value);
          }
        }
      }
    }
    final merged = map.values.toList();
    merged.sort((a, b) {
      // Ghim lên đầu theo đúng thứ tự ghim cố định (1, 2, 3, 4, 5)
      final aPinned = _userPinnedIds.contains(a.id);
      final bPinned = _userPinnedIds.contains(b.id);
      if (aPinned && !bPinned) return -1;
      if (!aPinned && bPinned) return 1;
      if (aPinned && bPinned) {
        final idxA = _userPinnedOrder.indexOf(a.id);
        final idxB = _userPinnedOrder.indexOf(b.id);
        return (idxA != -1 ? idxA : 999999).compareTo(idxB != -1 ? idxB : 999999);
      }
      final da = (a.lastMessageDate ?? DateTime.fromMillisecondsSinceEpoch(0)).toUtc();
      final db = (b.lastMessageDate ?? DateTime.fromMillisecondsSinceEpoch(0)).toUtc();
      return db.compareTo(da);
    });
    _cached = List.unmodifiable(merged);
    _saveCachedChannelsToStorage();
    onCacheUpdated?.call();
  }

  static void archive(String channelId) {
    _cached = List.unmodifiable(_cached.where((c) => c.id != channelId).toList());
    _saveCachedChannelsToStorage();
    onCacheUpdated?.call();
  }

  static void remove(String channelId) {
    _pinnedDirectChannels.remove(channelId);
    _cached = List.unmodifiable(_cached.where((c) => c.id != channelId).toList());
    _saveToStorage();
    _saveCachedChannelsToStorage();
    onCacheUpdated?.call();
  }

  static void updateSingleChannel(ChatV2Channel updated) {
    final list = _cached.toList();
    final idx = list.indexWhere((c) => c.id == updated.id);
    if (idx != -1) {
      list[idx] = updated;
    } else {
      list.add(updated);
    }
    _cached = List.unmodifiable(list);
    _saveCachedChannelsToStorage();
    onCacheUpdated?.call();
  }

  static void clear() {
    _channelsPersistTimer?.cancel();
    _channelsPersistTimer = null;
    _recentlyDeletedChannelIds.clear();
    _pinnedDirectChannels.clear();
    _cached = const [];
    _userPinnedOrder = [];
    _userPinnedIds = {};
    _userMutedIds = {};
    _customNicknames = {};
    _lastKnownUnread = 0;
    _unreadDeltaSinceMeta = 0;
    _initialized = false;
    _hasFullServerList = false;
    // Ghi rỗng đúng khóa của phiên cũ TRƯỚC khi xóa _activeScope để không để sót dữ liệu trên đĩa
    _saveToStorage();
    unawaited(_storage.write(key: _channelsCacheKey, value: '[]').catchError((_) {}));
    if (_activeScope.isNotEmpty) {
      final oldUnreadKey = _unreadCacheKey;
      _storage.delete(key: oldUnreadKey).catchError((_) {});
    }
    _activeScope = '';
    onCacheUpdated?.call();
  }
}

class ChatV2ChannelsNotifier
    extends AsyncNotifier<List<ChatV2Channel>> {
  StreamSubscription? _wsMessageSub;
  StreamSubscription? _wsUpdateSub;
  StreamSubscription? _busMuteSub;
  StreamSubscription? _busNicknameSub;
  StreamSubscription? _busActivityHintSub;
  Timer? _pollingTimer;
  Timer? _debounceTimer;
  Timer? _activityHintDebounceTimer;
  Timer? _resumeRetryTimer;
  Timer? _foregroundResumeTimer;
  DateTime? _foregroundGraceUntil;
  int _resumeRetryAttempt = 0;
  bool _isResumeRefreshing = false;
  bool _pendingTrailingRefresh = false;
  bool _isUnreadTabActive = false;
  int? _lastSyncedMaxMessageId;
  int? _lastSyncedUnreadMetaCount;
  bool _isDisposed = false;
  bool _isLoadingMore = false;
  bool _hasMore = true;
  int _serverLoadedCount = 0;
  final Set<String> _serverLoadedIds = <String>{};
  final Set<String> _fetchedCategories = <String>{};
  ChatV2ChannelsMeta? _channelsMeta;
  bool _isLoadingUnread = false;
  bool _hasMoreUnread = true;
  int _unreadLoadedOffset = 0;
  bool _unreadFetched = false;

  bool get hasMore => _hasMore;
  bool get isLoadingMore => _isLoadingMore;
  int get serverLoadedCount => _serverLoadedCount;
  ChatV2ChannelsMeta? get channelsMeta => _channelsMeta;
  bool isCategoryFetched(String category) => _fetchedCategories.contains(category);
  bool get isLoadingUnread => _isLoadingUnread;
  bool get hasMoreUnread => _hasMoreUnread;
  bool get isUnreadFetched => _unreadFetched;

  void setUnreadTabActive(bool active) {
    _isUnreadTabActive = active;
  }

  void _subscribeVisibleChannelsToBus(Iterable<ChatV2Channel> channels) {
    try {
      final busService = ref.read(odooBusServiceProvider);
      final ids = channels
          .map((c) => int.tryParse(c.id))
          .whereType<int>()
          .where((id) => id > 0);
      busService.subscribeChannels(ids);
    } catch (_) {}
  }

  static Duration pollIntervalForBus({required bool isConnected}) =>
      isConnected ? const Duration(seconds: 25) : const Duration(seconds: 12);

  void _syncMetaFromRepo(ChatV2Repository repo) {
    try {
      final meta = repo.lastChannelsMeta;
      if (meta != null) {
        _channelsMeta = meta.mergeFrom(_channelsMeta);
        if (meta.unreadChannelsCount != null) {
          ChatV2ChannelLocalCache.resetUnreadDeltaSinceMeta();
        }
      }
    } catch (_) {}
  }

  @override
  Future<List<ChatV2Channel>> build() async {
    ref.keepAlive();
    _isDisposed = false;
    _pendingTrailingRefresh = false;
    _lastSyncedMaxMessageId = null;
    _lastSyncedUnreadMetaCount = null;
    _fetchedCategories.clear();
    _channelsMeta = null;
    _isLoadingUnread = false;
    _hasMoreUnread = true;
    _unreadLoadedOffset = 0;
    _unreadFetched = false;
    ref.onDispose(() {
      ChatV2ChannelLocalCache.onCacheUpdated = null;
      _isDisposed = true;
      _resumeRetryTimer?.cancel();
      _foregroundResumeTimer?.cancel();
      _activityHintDebounceTimer?.cancel();
      _busActivityHintSub?.cancel();
      _busMuteSub?.cancel();
      _busNicknameSub?.cancel();
      _wsUpdateSub?.cancel();
      _wsMessageSub?.cancel();
      _pollingTimer?.cancel();
      _debounceTimer?.cancel();
    });

    final authState = ref.watch(authControllerProvider);
    final repo = ref.read(chatV2RepositoryProvider);
    final realtime = ref.read(chatV2RealtimeServiceProvider);
    final busService = ref.read(odooBusServiceProvider);
    final syncStatusNotifier = ref.read(chatV2SyncStatusProvider.notifier);
    final presenceNotifier = ref.read(chatV2PresenceProvider.notifier);
    final inAppNotifier = ref.read(inAppNotificationProvider.notifier);
    final readStateNotifier = ref.read(chatV2ReadStateProvider.notifier);
    final lastSentTracker = ref.read(chatV2LastSentTrackerProvider.notifier);

    final currentUser = authState.valueOrNull;
    final meta = currentUser?.userMetadata;
    final hasVMobile = (meta?['has_v_mobile'] as bool?) ?? true;
    final currentBaseUrl = odooApiClient.baseUrl;
    final currentDb = odooApiClient.session?.db;
    final currentUid = currentUser?.id ?? odooApiClient.session?.uid.toString();

    _isDisposed = false;
    await ChatV2ChannelLocalCache.init(
      baseUrl: currentBaseUrl,
      db: currentDb,
      userId: currentUid,
    );
    await ChatV2MessageLocalCache.init(db: currentDb, userId: currentUid);

    ChatV2ChannelLocalCache.onCacheUpdated = () {
      if (!_isDisposed) {
        state = AsyncData(ChatV2ChannelLocalCache.cached);
      }
    };

    _wsMessageSub?.cancel();
    _wsMessageSub = realtime.onMessageReceived.listen((msg) {
      if (_isDisposed || msg.channelId.isEmpty) return;

      final current = state.valueOrNull ?? ChatV2ChannelLocalCache.cached;
      final chIndex = current.indexWhere((c) => c.id == msg.channelId);

      final currentUser = ref.read(authControllerProvider).valueOrNull;
      final meta = currentUser?.userMetadata;
      final partnerId = meta?['partner_id']?.toString() ?? meta?['partner']?['id']?.toString();
      final userId = currentUser?.id;
      final isMine = (partnerId != null && msg.authorId == partnerId) ||
          (userId != null && msg.authorId == userId);
      final isMuted = ChatV2ChannelLocalCache.isUserMuted(msg.channelId);

      if (!isMine && !isMuted) {
        HapticFeedback.heavyImpact();
        inAppNotifier.show(
          title: msg.authorName.isNotEmpty ? msg.authorName : 'Tin nhắn mới',
          body: msg.content.isNotEmpty ? msg.content : (msg.attachments.isNotEmpty ? '[Đính kèm]' : ''),
          channelId: msg.channelId,
        );
      }

      if (isMine) {
        readStateNotifier.markChannelAsRead(msg.channelId);
      } else {
        lastSentTracker.clear(msg.channelId);
        if (!isMuted) {
          readStateNotifier.markChannelAsUnread(msg.channelId);
        }
      }

      if (chIndex != -1) {
        final target = current[chIndex];
        final updatedChannel = target.copyWith(
          lastMessage: msg.content.isNotEmpty ? msg.content : (msg.attachments.isNotEmpty ? '[Đính kèm]' : null),
          lastMessageDate: msg.createdAt,
          lastMessageAuthorId: msg.authorId,
          lastMessageAuthorName: msg.authorName,
          unreadCount: isMine ? 0 : (target.unreadCount + 1),
        );

        final reordered = <ChatV2Channel>[
          updatedChannel,
          for (int i = 0; i < current.length; i++)
            if (i != chIndex) current[i],
        ];

        ChatV2ChannelLocalCache.set(reordered, mergeWithExisting: true);
        state = AsyncData(ChatV2ChannelLocalCache.cached);
      } else {
        _debounceTimer?.cancel();
        _debounceTimer = Timer(const Duration(milliseconds: 900), _executeResumeRefresh);
      }
    });

    _wsUpdateSub?.cancel();
    _wsUpdateSub = realtime.onChannelUpdated.listen((chId) {
      if (_isDisposed) return;
      _debounceTimer?.cancel();
      _debounceTimer = Timer(const Duration(milliseconds: 900), _executeResumeRefresh);
    });

    _busMuteSub?.cancel();
    busService.connect();
    _busMuteSub = busService.onMuteNotification.listen((data) {
      if (_isDisposed) return;
      final chId = data['channel_id']?.toString();
      final isMuted = data['is_muted'] == true;
      if (chId != null && chId.isNotEmpty) {
        ChatV2ChannelLocalCache.setUserMuted(chId, isMuted);
      }
    });

    _busNicknameSub?.cancel();
    _busNicknameSub = busService.onNicknameNotification.listen((data) {
      if (_isDisposed) return;
      final chId = data['channel_id']?.toString();
      final nickname = data['nickname']?.toString() ?? data['custom_channel_name']?.toString() ?? '';
      if (chId != null && chId.isNotEmpty) {
        ChatV2ChannelLocalCache.setCustomNickname(chId, nickname);
        final current = state.valueOrNull ?? ChatV2ChannelLocalCache.cached;
        final chIndex = current.indexWhere((c) => c.id == chId);
        if (chIndex != -1) {
          final target = current[chIndex];
          final partnerId = data['partner_id']?.toString();
          final updatedMembers = target.members.map((m) {
            final matchesPartner = partnerId != null && partnerId != '0' && m.partnerId?.toString() == partnerId;
            final isDirectOther = !target.isGroup && !m.isMe;
            if (matchesPartner || isDirectOther) {
              return m.copyWith(
                customChannelName: nickname,
                nickname: nickname,
              );
            }
            return m;
          }).toList();
          final updatedChannel = target.copyWith(
            customNickname: nickname.isNotEmpty ? nickname : null,
            clearCustomNickname: nickname.isEmpty,
            members: updatedMembers,
          );
          ChatV2ChannelLocalCache.updateSingleChannel(updatedChannel);
          state = AsyncData(ChatV2ChannelLocalCache.cached);
        }
      }
    });

    _busActivityHintSub?.cancel();
    _busActivityHintSub = busService.onChannelActivityHint.listen((_) {
      if (_isDisposed) return;
      _activityHintDebounceTimer?.cancel();
      _activityHintDebounceTimer = Timer(const Duration(milliseconds: 500), () {
        if (_isDisposed || state.isLoading) return;
        if (_isResumeRefreshing) {
          _pendingTrailingRefresh = true;
          return;
        }
        unawaited(_executeResumeRefresh());
      });
    });

    // Tự động phục hồi hoặc tạm dừng Polling Timer khi app Foreground / Background
    ref.listen<bool>(isAppForegroundProvider, (prev, isForeground) {
      if (isForeground && prev == false) {
        _foregroundResumeTimer?.cancel();
        _pollingTimer?.cancel();
        _resumeRetryTimer?.cancel();
        _foregroundGraceUntil = DateTime.now().add(const Duration(milliseconds: 400));
        _foregroundResumeTimer = Timer(const Duration(milliseconds: 400), () {
          _foregroundGraceUntil = null;
          if (_isDisposed || !ref.read(isAppForegroundProvider)) return;
          unawaited(busService.connect());
          unawaited(resumeRefresh());
        });
      } else if (isForeground) {
        resumeRefresh();
      } else {
        pausePolling();
      }
    });

    final cached = ChatV2ChannelLocalCache.cached;
    if (cached.isNotEmpty && ChatV2ChannelLocalCache.hasFullServerList) {
      final serverOnly = cached
          .where((c) => ChatV2ChannelLocalCache.getPinnedDirectChannel(c.id) == null)
          .toList();
      _serverLoadedIds
        ..clear()
        ..addAll(serverOnly.map((c) => c.id));
      _serverLoadedCount = _serverLoadedIds.length;
      if (hasVMobile) {
        _scheduleNextPoll();
        unawaited(_executeResumeRefresh().catchError((_) {}));
      }
      return cached;
    }

    if (!hasVMobile) {
      syncStatusNotifier.state = ChatV2SyncStatus.synced;
      return const [];
    }

    try {
      syncStatusNotifier.state = ChatV2SyncStatus.connecting;
      final page = await _fetchPageWithMeta(
        repo,
        limit: kInitialChannelsLimit,
        offset: 0,
      );
      final fresh = page.channels;
      if (fresh.isNotEmpty) {
        for (final f in fresh) {
          final pId = f.partnerId ?? f.directPartnerId;
          if (pId != null && pId.isNotEmpty && f.imStatus.isNotEmpty) {
            presenceNotifier.updatePresence(pId, f.imStatus);
          }
          if (f.members.isNotEmpty) {
            presenceNotifier.updateMembersPresence(f.members);
          }
        }
      }
      _serverLoadedIds
        ..clear()
        ..addAll(fresh.map((c) => c.id));
      _serverLoadedCount = fresh.length;
      _hasMore = _channelsMeta?.totalCount != null
          ? _serverLoadedCount < _channelsMeta!.totalCount!
          : fresh.length >= kInitialChannelsLimit;

      ChatV2ChannelLocalCache.set(fresh, fromServerFullList: true);
      _lastSyncedMaxMessageId = _channelsMeta?.maxMessageId;
      _lastSyncedUnreadMetaCount = _channelsMeta?.unreadChannelsCount;
      _subscribeVisibleChannelsToBus(fresh);
      syncStatusNotifier.state = ChatV2SyncStatus.synced;
      if (hasVMobile) {
        _scheduleNextPoll();
      }
      return ChatV2ChannelLocalCache.cached;
    } catch (e) {
      syncStatusNotifier.state = _isTransientError(e)
          ? classifySyncError(e)
          : ChatV2SyncStatus.synced;
      if (cached.isNotEmpty) {
        if (hasVMobile) {
          _scheduleNextPoll();
        }
        return cached;
      }
      _pollingTimer?.cancel();
      _pollingTimer = null;
      rethrow;
    }
  }

  Future<ChatV2ChannelsPageResult> _fetchPageWithMeta(
    ChatV2Repository repo, {
    required int limit,
    required int offset,
    bool strictLimit = false,
    bool compact = false,
  }) async {
    try {
      final page = await repo.getChannelsWithMeta(
        limit: limit,
        offset: offset,
        strictLimit: strictLimit,
        compact: compact,
        withMeta: true,
      );
      if (page.meta != null) {
        _channelsMeta = page.meta!.mergeFrom(_channelsMeta);
        if (page.meta!.unreadChannelsCount != null) {
          ChatV2ChannelLocalCache.resetUnreadDeltaSinceMeta();
        }
      }
      return page;
    } on UnimplementedError {
      final list = await repo.getChannels(
        limit: limit,
        offset: offset,
        strictLimit: strictLimit,
        compact: compact,
        withMeta: true,
      );
      _syncMetaFromRepo(repo);
      return ChatV2ChannelsPageResult(channels: list, meta: _channelsMeta);
    }
  }

  void _scheduleNextPoll() {
    if (_isDisposed) return;
    _pollingTimer?.cancel();
    final busService = ref.read(odooBusServiceProvider);
    final interval = pollIntervalForBus(isConnected: busService.isConnected);
    _pollingTimer = Timer(interval, () async {
      if (_isDisposed) return;
      try {
        final isForeground = ref.read(isAppForegroundProvider);
        if (isForeground && !state.isLoading && state.hasValue) {
          await _executeResumeRefresh();
        }
      } catch (_) {}
      if (!_isDisposed && ref.read(isAppForegroundProvider)) {
        _scheduleNextPoll();
      }
    });
  }

  bool _isTransientError(Object error) {
    final errStr = error.toString().toLowerCase();

    // 1. Non-transient errors (4xx client errors, auth failures, business validation) -> NO RETRY
    if (errStr.contains('401') ||
        errStr.contains('403') ||
        errStr.contains('404') ||
        errStr.contains('400') ||
        errStr.contains('422') ||
        errStr.contains('unauthorized') ||
        errStr.contains('access_denied') ||
        errStr.contains('multiple_tenants') ||
        errStr.contains('tenant_not_found') ||
        errStr.contains('invalid_credentials')) {
      return false;
    }

    // 2. Transient network/server errors (SocketException, Timeout, 5xx, Network loss) -> RETRY
    return true;
  }

  /// Tạm dừng hoàn toàn Polling Timer khi app đi vào background/paused
  void pausePolling() {
    _pollingTimer?.cancel();
    _pollingTimer = null;
    _debounceTimer?.cancel();
    _debounceTimer = null;
    _activityHintDebounceTimer?.cancel();
    _activityHintDebounceTimer = null;
    _resumeRetryTimer?.cancel();
    _resumeRetryTimer = null;
    _foregroundResumeTimer?.cancel();
    _foregroundResumeTimer = null;
    _foregroundGraceUntil = null;
    debugPrint('⏸️ [ChatV2ChannelsNotifier] Đã tạm dừng toàn bộ Polling do app vào Background');
  }

  Future<void> resumeRefresh() async {
    final authState = ref.read(authControllerProvider);
    final hasVMobile = (authState.valueOrNull?.userMetadata['has_v_mobile'] as bool?) ?? true;
    if (hasVMobile && !_isDisposed) {
      _scheduleNextPoll();
    }

    if (_foregroundGraceUntil != null && DateTime.now().isBefore(_foregroundGraceUntil!)) {
      // Đang trong cửa sổ 400ms khôi phục socket sau resume -> để _foregroundResumeTimer chạy
      return;
    }

    if (state.isLoading) {
      return;
    }
    if (_isResumeRefreshing) {
      // Đánh dấu trailing refresh để không bỏ sót tin nhắn mới vừa tới khi request trước đang chạy
      _pendingTrailingRefresh = true;
      return;
    }
    _resumeRetryTimer?.cancel();
    _resumeRetryAttempt = 0;
    await _executeResumeRefresh();
  }

  Future<void> _executeResumeRefresh() async {
    if (_isDisposed) return;
    _isResumeRefreshing = true;
    try {
      final repo = ref.read(chatV2RepositoryProvider);
      final page = await _fetchPageWithMeta(
        repo,
        limit: kPollingChannelsLimit,
        offset: 0,
        strictLimit: true,
        compact: true,
      );
      final fresh = page.channels;

      if (_isDisposed) return;

      if (fresh.isNotEmpty) {
        final presenceNotifier = ref.read(chatV2PresenceProvider.notifier);
        for (final f in fresh) {
          final pId = f.partnerId ?? f.directPartnerId;
          if (pId != null && pId.isNotEmpty && f.imStatus.isNotEmpty) {
            presenceNotifier.updatePresence(pId, f.imStatus);
          }
          if (f.members.isNotEmpty) {
            presenceNotifier.updateMembersPresence(f.members);
          }
        }
      }

      if (_serverLoadedCount > 0) {
        final newFromServer =
            fresh.where((c) => !_serverLoadedIds.contains(c.id)).length;
        _serverLoadedIds.addAll(fresh.map((c) => c.id));
        _serverLoadedCount += newFromServer;
      } else {
        _serverLoadedIds.addAll(fresh.map((c) => c.id));
        _serverLoadedCount = fresh.length;
      }

      ChatV2ChannelLocalCache.set(
        fresh,
        fromServerFullList: true,
        mergeWithExisting: true,
      );
      _subscribeVisibleChannelsToBus(fresh);
      state = AsyncData(ChatV2ChannelLocalCache.cached);

      // Phát hiện tin mới / kênh chưa đọc nằm ngoài top-20 (strict_limit=1 bỏ qua SQL boost unread)
      final newMaxMsgId = page.meta?.maxMessageId ?? _channelsMeta?.maxMessageId;
      final newUnreadMeta = page.meta?.unreadChannelsCount ?? _channelsMeta?.unreadChannelsCount;
      final maxMsgAdvanced = newMaxMsgId != null &&
          _lastSyncedMaxMessageId != null &&
          newMaxMsgId > _lastSyncedMaxMessageId!;
      final unreadMetaChanged = newUnreadMeta != null &&
          _lastSyncedUnreadMetaCount != null &&
          newUnreadMeta != _lastSyncedUnreadMetaCount!;
      if (newMaxMsgId != null) _lastSyncedMaxMessageId = newMaxMsgId;
      if (newUnreadMeta != null) _lastSyncedUnreadMetaCount = newUnreadMeta;

      if ((maxMsgAdvanced && (newUnreadMeta == null || newUnreadMeta > 0)) ||
          unreadMetaChanged ||
          (_isUnreadTabActive && (maxMsgAdvanced || unreadMetaChanged))) {
        unawaited(fetchUnreadChannels(force: true));
      }

      _resumeRetryAttempt = 0;
      ref.read(chatV2SyncStatusProvider.notifier).state = ChatV2SyncStatus.synced;
    } catch (e) {
      if (_isDisposed) return;

      if (!_isTransientError(e)) {
        // Lỗi 4xx/Auth không retry tự động
        ref.read(chatV2SyncStatusProvider.notifier).state = ChatV2SyncStatus.synced;
        return;
      }

      final hasCached = ChatV2ChannelLocalCache.cached.isNotEmpty ||
          (state.valueOrNull?.isNotEmpty ?? false);

      // Silent Retry tối đa 2 nhịp ngắn (2s, 4s):
      // Nếu đã có cache trong RAM -> giữ nguyên danh sách & trạng thái synced (không nháy banner giả).
      if (_resumeRetryAttempt < 2) {
        _resumeRetryAttempt++;
        final delays = [2, 4];
        final delaySeconds = delays[(_resumeRetryAttempt - 1).clamp(0, delays.length - 1)];
        if (!hasCached) {
          ref.read(chatV2SyncStatusProvider.notifier).state = ChatV2SyncStatus.connecting;
        }

        _resumeRetryTimer?.cancel();
        _resumeRetryTimer = Timer(Duration(seconds: delaySeconds), () {
          _executeResumeRefresh();
        });
      } else {
        ref.read(chatV2SyncStatusProvider.notifier).state = classifySyncError(e);
      }
    } finally {
      _isResumeRefreshing = false;
      if (_pendingTrailingRefresh && !_isDisposed) {
        _pendingTrailingRefresh = false;
        unawaited(Future<void>.microtask(_executeResumeRefresh));
      }
    }
  }

  Future<void> refresh({String? activeCategory}) async {
    _hasMore = true;
    _fetchedCategories.clear();
    _isLoadingUnread = false;
    _hasMoreUnread = true;
    _unreadLoadedOffset = 0;
    _unreadFetched = false;
    _resumeRetryTimer?.cancel();
    _resumeRetryAttempt = 0;
    ref.read(chatV2SyncStatusProvider.notifier).state = ChatV2SyncStatus.connecting;
    try {
      final repo = ref.read(chatV2RepositoryProvider);
      final normalizedCat = activeCategory?.trim();
      final shouldFetchActiveCat = normalizedCat != null &&
          normalizedCat.isNotEmpty &&
          normalizedCat != 'all' &&
          normalizedCat != 'unread';

      final pageFuture = _fetchPageWithMeta(
        repo,
        limit: kInitialChannelsLimit,
        offset: 0,
      );
      final categoryFuture = shouldFetchActiveCat
          ? repo
              .getChannels(filter: normalizedCat, limit: 50, offset: 0)
              .catchError((_) => <ChatV2Channel>[])
          : Future<List<ChatV2Channel>>.value(const <ChatV2Channel>[]);

      final (page, categoryExtra) = await (pageFuture, categoryFuture).wait;

      final fresh = page.channels;
      _serverLoadedIds
        ..clear()
        ..addAll(fresh.map((c) => c.id));
      _serverLoadedCount = fresh.length;
      _hasMore = _channelsMeta?.totalCount != null
          ? _serverLoadedCount < _channelsMeta!.totalCount!
          : fresh.length >= kInitialChannelsLimit;

      ChatV2ChannelLocalCache.set(fresh, fromServerFullList: true);
      _lastSyncedMaxMessageId = _channelsMeta?.maxMessageId;
      _lastSyncedUnreadMetaCount = _channelsMeta?.unreadChannelsCount;
      _subscribeVisibleChannelsToBus(fresh);
      if (shouldFetchActiveCat) {
        _fetchedCategories.add(normalizedCat);
        if (categoryExtra.isNotEmpty) {
          ChatV2ChannelLocalCache.set(
            categoryExtra,
            mergeWithExisting: true,
          );
        }
      }
      state = AsyncData(ChatV2ChannelLocalCache.cached);
      ref.read(chatV2SyncStatusProvider.notifier).state = ChatV2SyncStatus.synced;
    } catch (e) {
      final classified = _isTransientError(e)
          ? classifySyncError(e)
          : ChatV2SyncStatus.synced;
      if (state.hasValue && (state.valueOrNull?.isNotEmpty ?? false)) {
        // Đã có data trong bộ nhớ -> Giữ nguyên data cũ, chỉ bật banner tương ứng lỗi
        ref.read(chatV2SyncStatusProvider.notifier).state = classified;
      } else {
        ref.read(chatV2SyncStatusProvider.notifier).state = classified;
        state = AsyncError(e, StackTrace.current);
      }
    }
  }

  Future<void> loadMore() async {
    if (_isLoadingMore || !_hasMore || _isDisposed) return;
    _isLoadingMore = true;
    final startScope = ChatV2ChannelLocalCache.activeScope;
    final startToken = odooApiClient.session?.accessToken;
    try {
      final repo = ref.read(chatV2RepositoryProvider);
      final nextItems = await repo.getChannels(
        limit: kLoadMoreChannelsLimit,
        offset: _serverLoadedCount,
      );

      // Chống ghi lại cache cũ nếu người dùng đã đăng xuất hoặc đổi tài khoản trong lúc chờ HTTP
      if (_isDisposed ||
          ChatV2ChannelLocalCache.activeScope != startScope ||
          odooApiClient.session?.accessToken != startToken) {
        return;
      }

      if (nextItems.isEmpty || nextItems.length < kLoadMoreChannelsLimit) {
        _hasMore = false;
      }

      if (nextItems.isNotEmpty) {
        _serverLoadedIds.addAll(nextItems.map((c) => c.id));
        _serverLoadedCount += nextItems.length;
        ChatV2ChannelLocalCache.set(
          nextItems,
          mergeWithExisting: true,
        );
        state = AsyncData(ChatV2ChannelLocalCache.cached);
      }
    } catch (_) {
    } finally {
      _isLoadingMore = false;
    }
  }

  /// Nạp danh sách kênh có tin nhắn chưa đọc trực tiếp từ server (`filter=unread`) kèm phân trang.
  Future<void> fetchUnreadChannels({
    bool loadMore = false,
    bool force = false,
  }) async {
    if (_isDisposed || _isLoadingUnread) return;
    if (loadMore && !_hasMoreUnread) return;
    if (!loadMore && !force && _unreadFetched) return;

    final startScope = ChatV2ChannelLocalCache.activeScope;
    final startToken = odooApiClient.session?.accessToken;
    _isLoadingUnread = true;
    final offset = loadMore ? _unreadLoadedOffset : 0;
    try {
      final repo = ref.read(chatV2RepositoryProvider);
      final fetched = await repo.getChannels(
        filter: 'unread',
        limit: 50,
        offset: offset,
        compact: true,
      );

      if (_isDisposed ||
          ChatV2ChannelLocalCache.activeScope != startScope ||
          odooApiClient.session?.accessToken != startToken) {
        return;
      }

      _unreadFetched = true;
      _unreadLoadedOffset = offset + fetched.length;
      _hasMoreUnread = fetched.length >= 50;

      if (fetched.isNotEmpty) {
        ChatV2ChannelLocalCache.set(
          fetched,
          mergeWithExisting: true,
        );
        state = AsyncData(ChatV2ChannelLocalCache.cached);
      }
    } catch (_) {
    } finally {
      _isLoadingUnread = false;
    }
  }

  /// Tải bổ sung danh sách theo danh mục khi người dùng bấm chip lọc nhưng số kênh khớp trong RAM < badge server.
  Future<void> fetchCategoryChannels(String category) async {
    if (category == 'unread') {
      return fetchUnreadChannels();
    }
    if (_isDisposed ||
        category.isEmpty ||
        _fetchedCategories.contains(category)) {
      return;
    }
    _fetchedCategories.add(category);
    try {
      final repo = ref.read(chatV2RepositoryProvider);
      final extra = await repo.getChannels(
        filter: category,
        limit: 50,
        offset: 0,
      );
      if (_isDisposed || extra.isEmpty) return;
      ChatV2ChannelLocalCache.set(
        extra,
        mergeWithExisting: true,
      );
      state = AsyncData(ChatV2ChannelLocalCache.cached);
    } catch (_) {
      _fetchedCategories.remove(category);
    }
  }

  void syncFromCache() {
    if (!_isDisposed) {
      state = AsyncData(ChatV2ChannelLocalCache.cached);
    }
  }

  Future<void> archiveChannel(String channelId) async {
    try {
      await ref.read(chatV2RepositoryProvider).archiveChannel(channelId);
      ChatV2ChannelLocalCache.remove(channelId);
      final current = state.valueOrNull ?? ChatV2ChannelLocalCache.cached;
      final updated = current.where((c) => c.id != channelId).toList();
      ChatV2ChannelLocalCache.set(updated);
      state = AsyncData(updated);
      ref.invalidate(chatV2ArchivedChannelsProvider);
    } catch (_) {}
  }

  void updateLocalChannel(ChatV2Channel updated) {
    ChatV2ChannelLocalCache.updateSingleChannel(updated);
    state = AsyncData(ChatV2ChannelLocalCache.cached);
  }

  void updateChannelSnippet(
    String channelId, {
    required String lastMessage,
    required DateTime lastMessageDate,
    String? authorId,
    String? authorName,
  }) {
    ChatV2ChannelLocalCache.updateChannelLastMessage(
      channelId,
      lastMessage: lastMessage,
      lastMessageDate: lastMessageDate,
      authorId: authorId,
      authorName: authorName,
    );
    state = AsyncData(ChatV2ChannelLocalCache.cached);
  }

  Future<List<ChatV2Member>> fetchChannelMembers(String channelId) async {
    final members = await ref.read(chatV2RepositoryProvider).fetchChannelMembers(channelId);
    if (members.isNotEmpty) {
      ref.read(chatV2PresenceProvider.notifier).updateMembersPresence(members);
      final current = state.valueOrNull?.firstWhereOrNull((c) => c.id == channelId);
      if (current != null) {
        final otherMember = members.firstWhereOrNull((m) => !m.isMe);
        final updatedCh = current.copyWith(
          members: members,
          memberCount: members.length,
          partnerId: current.partnerId ?? otherMember?.id,
          directPartnerId: current.directPartnerId ?? otherMember?.id,
          directPartnerName: current.directPartnerName ?? otherMember?.name,
          directPartnerStatus: otherMember?.imStatus ?? current.directPartnerStatus,
          imStatus: otherMember?.imStatus ?? current.imStatus,
        );
        updateLocalChannel(updatedCh);
      }
    }
    return members;
  }

  Future<void> unarchiveChannel(String channelId) async {
    try {
      await ref.read(chatV2RepositoryProvider).unarchiveChannel(channelId);
      await refresh(); // Reload channels from API to get it back
      ref.invalidate(chatV2ArchivedChannelsProvider);
    } catch (_) {}
  }

  Future<void> markChannelAsUnread(String channelId) async {
    ChatV2ChannelLocalCache.markChannelAsUnread(channelId);
    state = AsyncData(ChatV2ChannelLocalCache.cached);
    ref.read(chatV2ReadStateProvider.notifier).markChannelAsUnread(channelId);
    try {
      await ref.read(chatV2RepositoryProvider).markAsUnread(channelId);
    } catch (_) {}
  }

  Future<void> leaveChannel(String channelId) async {
    try {
      await ref.read(chatV2RepositoryProvider).leaveChannel(channelId);
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[ChatV2ChannelsNotifier] leaveChannel backend error: $e');
      }
    }
    ChatV2ChannelLocalCache.remove(channelId);
    final current = state.valueOrNull ?? ChatV2ChannelLocalCache.cached;
    final updated = current.where((c) => c.id != channelId).toList();
    ChatV2ChannelLocalCache.set(updated);
    state = AsyncData(updated);
  }

  void togglePin(String channelId) {
    ChatV2ChannelLocalCache.toggleUserPin(channelId);
    state = AsyncData(ChatV2ChannelLocalCache.cached);
  }

  void toggleMute(String channelId) {
    ChatV2ChannelLocalCache.toggleUserMute(channelId);
    state = AsyncData(ChatV2ChannelLocalCache.cached);
  }

  Future<void> renameChannel(String channelId, String newName, {bool isGroup = true}) async {
    final trimmed = newName.trim();
    if (trimmed.isEmpty) return;

    if (!isGroup) {
      await ChatV2ChannelLocalCache.setCustomNickname(channelId, trimmed);
      state = AsyncData(ChatV2ChannelLocalCache.cached);
    } else {
      final current = state.valueOrNull ?? ChatV2ChannelLocalCache.cached;
      final idx = current.indexWhere((c) => c.id == channelId);
      if (idx != -1) {
        final old = current[idx];
        final updatedChannel = old.copyWith(name: trimmed);
        ChatV2ChannelLocalCache.updateSingleChannel(updatedChannel);
        state = AsyncData(ChatV2ChannelLocalCache.cached);
      }
    }

    try {
      await ref.read(chatV2RepositoryProvider).renameChannel(
        channelId: channelId,
        name: trimmed,
      );
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[ChatV2ChannelsNotifier] renameChannel backend error: $e');
      }
      if (isGroup) {
        final current = state.valueOrNull ?? ChatV2ChannelLocalCache.cached;
        final idx = current.indexWhere((c) => c.id == channelId);
        if (idx != -1) {
          final old = current[idx];
          ChatV2ChannelLocalCache.updateSingleChannel(old);
          state = AsyncData(ChatV2ChannelLocalCache.cached);
        }
        rethrow;
      }
    }
  }

  Future<String?> updateChannelAvatar(
    String channelId, {
    String? base64Image,
    bool isRemove = false,
  }) async {
    final res = await ref.read(chatV2RepositoryProvider).updateChannelAvatar(
      channelId: channelId,
      base64Image: base64Image,
      isRemove: isRemove,
    );
    final rawUrl = res['avatar_url'] as String?;
    final newUrl = rawUrl != null ? odooApiClient.resolveAvatarUrl(rawUrl) : null;

    final current = state.valueOrNull ?? ChatV2ChannelLocalCache.cached;
    final idx = current.indexWhere((c) => c.id == channelId);
    if (idx != -1) {
      final old = current[idx];
      final updatedChannel = old.copyWith(
        avatarUrl: newUrl,
        clearAvatar: isRemove || newUrl == null,
      );
      ChatV2ChannelLocalCache.updateSingleChannel(updatedChannel);
      state = AsyncData(ChatV2ChannelLocalCache.cached);
    }
    return newUrl;
  }

  Future<void> updateMemberNickname({
    required String channelId,
    int? memberId,
    int? partnerId,
    required String nickname,
  }) async {
    final trimmed = nickname.trim();
    // 1. Cập nhật local cache tức thì (Optimistic UI)
    await ChatV2ChannelLocalCache.setCustomNickname(channelId, trimmed);
    final current = state.valueOrNull ?? ChatV2ChannelLocalCache.cached;
    final idx = current.indexWhere((c) => c.id == channelId);
    if (idx != -1) {
      final target = current[idx];
      final updatedMembers = target.members.map((m) {
        final matchesPartner = partnerId != null && m.partnerId == partnerId;
        final matchesMember = memberId != null && int.tryParse(m.id) == memberId;
        final isDirectOther = !target.isGroup && !m.isMe;
        if (matchesPartner || matchesMember || isDirectOther) {
          return m.copyWith(
            customChannelName: trimmed,
            nickname: trimmed,
          );
        }
        return m;
      }).toList();
      final updatedChannel = target.copyWith(
        customNickname: trimmed.isNotEmpty ? trimmed : null,
        clearCustomNickname: trimmed.isEmpty,
        members: updatedMembers,
      );
      ChatV2ChannelLocalCache.updateSingleChannel(updatedChannel);
      state = AsyncData(ChatV2ChannelLocalCache.cached);
    } else {
      state = AsyncData(ChatV2ChannelLocalCache.cached);
    }

    // 2. Gửi request đồng bộ lên Odoo Backend API
    try {
      await ref.read(chatV2RepositoryProvider).updateMemberNickname(
        channelId: channelId,
        memberId: memberId,
        partnerId: partnerId,
        nickname: trimmed,
      );
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[ChatV2ChannelsNotifier] updateMemberNickname backend error: $e');
      }
      rethrow;
    }
  }

  /// Mở hoặc khởi tạo kênh chat hỗ trợ CSKH / Kỹ thuật
  /// Tầng 1: Kiểm tra kênh CSKH hoặc 1-1 hiện có trong Local Cache (0ms)
  /// Tầng 2: Gọi POST /api/v1/mobile/chat/direct lên Backend để lấy/tạo kênh
  Future<String> openDirectChatWithSupport({int? cskhPartnerId}) async {
    final channels = state.valueOrNull ?? ChatV2ChannelLocalCache.cached;
    ChatV2Channel? existingSupportChannel;

    // 1. Ưu tiên tìm Kênh Thảo Luận CSKH Portal chuyên dụng đã có trong cache
    for (final ch in channels) {
      if (ch.isCskhChannel ||
          ch.name.contains('[CSKH]') ||
          ch.name.contains('Chăm Sóc Khách Hàng 360')) {
        existingSupportChannel = ch;
        break;
      }
    }

    // 2. Fallback tìm kênh 1-1 nếu có chỉ định đích danh cskhPartnerId
    if (existingSupportChannel == null) {
      for (final ch in channels) {
        if (ch.isGroup) continue;
        if (ch.channelType == 'chat' || ch.channelType == 'direct') {
          if (cskhPartnerId != null) {
            final pId = ch.directPartnerId ?? ch.partnerId;
            if (pId == cskhPartnerId.toString()) {
              existingSupportChannel = ch;
              break;
            }
          }
        }
      }
    }

    if (existingSupportChannel != null) {
      return existingSupportChannel.id;
    }

    final body = <String, dynamic>{};
    if (cskhPartnerId != null) {
      body['partner_id'] = cskhPartnerId;
    }

    final res = await odooApiClient.post(
      '/api/v1/mobile/chat/direct',
      body: body,
    );

    final map = (res is Map && res['data'] is Map)
        ? res['data']
        : (res is Map && res['result'] is Map ? res['result'] : res);

    if (map is! Map) {
      throw Exception('Phản hồi tạo chat không hợp lệ');
    }

    final channelId = map['id']?.toString() ?? map['channel_id']?.toString();
    if (channelId == null || channelId.isEmpty) {
      throw Exception('Phản hồi tạo chat thiếu channel ID');
    }

    final name = (map['name'] as String?) ?? 'Chăm Sóc Khách Hàng 360';
    final targetPid = map['partner_id']?.toString() ?? cskhPartnerId?.toString();
    final isGroup = map['is_group'] == true || map['channel_type'] == 'group';
    final channelType = (map['channel_type'] as String?) ?? (isGroup ? 'group' : 'chat');
    final isCskh = map['is_cskh_channel'] == true ||
        name.contains('Chăm Sóc Khách Hàng') ||
        name.contains('[CSKH]');
    final avatarUrl = map['avatar_url'] as String?;

    final directCh = ChatV2Channel(
      id: channelId,
      name: name,
      channelType: channelType,
      isGroup: isGroup,
      isCskhChannel: isCskh,
      avatarUrl: avatarUrl,
      memberCount: (map['member_count'] as num?)?.toInt() ?? 2,
      directPartnerId: isGroup ? null : targetPid,
      directPartnerName: isGroup ? null : name,
    );
    ChatV2ChannelLocalCache.pinDirectChannel(directCh);
    ChatV2ChannelLocalCache.updateChannel(directCh);
    ref.invalidateSelf();

    return channelId;
  }
}

final chatV2ArchivedChannelsProvider = FutureProvider.autoDispose<List<ChatV2Channel>>((ref) async {
  final repo = ref.read(chatV2RepositoryProvider);
  return repo.getChannels(showArchived: true, limit: 100);
});

int _lastKnownUnread = 0;

final chatV2TotalUnreadProvider = Provider<int>((ref) {
  ref.keepAlive();

  final channelsState = ref.watch(chatV2ChannelsProvider);
  final readNotifier = ref.watch(chatV2ReadStateProvider.notifier);
  ref.watch(chatV2ReadStateProvider);

  final currentUser = ref.watch(authControllerProvider).valueOrNull;
  final meta = currentUser?.userMetadata;
  final currentUserName = (meta?['name'] ??
          meta?['display_name'] ??
          meta?['partner_name'] ??
          meta?['partner']?['name']) as String?;
  final currentPartnerId = meta?['partner_id']?.toString() ??
      meta?['partner']?['id']?.toString();
  final currentUserId = currentUser?.id;
  final lastSentMap = ref.watch(chatV2LastSentTrackerProvider);

  return channelsState.maybeWhen(
    data: (channels) {
      final ramUnread = channels.where((c) {
        final cachedFirst = ChatV2MessageLocalCache.getLatestMessage(c.id);
        final effectiveLastMsg = (c.lastMessage != null && c.lastMessage!.isNotEmpty)
            ? c.lastMessage
            : cachedFirst?.content;

        // Kênh chưa có tin nhắn nào thì không tính vào badge chưa đọc
        if (effectiveLastMsg == null || effectiveLastMsg.trim().isEmpty) {
          return false;
        }

        final isFirstMsgMine = cachedFirst?.isMine ?? false;
        final lastSentText = lastSentMap[c.id];
        final isMineFromTracker = lastSentText != null &&
            c.lastMessage?.trim() == lastSentText.trim();

        final isMine = isFirstMsgMine ||
            isMineFromTracker ||
            c.isLastMessageFromMe(
              currentUserName: currentUserName,
              currentPartnerId: currentPartnerId,
              currentUserId: currentUserId,
            );

        return !isMine &&
            readNotifier.isChannelUnread(
              channelId: c.id,
              serverUnreadCount: c.unreadCount,
              lastMessageDate: c.lastMessageDate,
            );
      }).length;

      final serverMetaUnread =
          ref.read(chatV2ChannelsProvider.notifier).channelsMeta?.unreadChannelsCount;
      final int totalUnread;
      if (serverMetaUnread != null) {
        final adjustedServerUnread =
            (serverMetaUnread + ChatV2ChannelLocalCache.unreadDeltaSinceMeta)
                .clamp(0, 1 << 30);
        totalUnread =
            ramUnread > adjustedServerUnread ? ramUnread : adjustedServerUnread;
      } else {
        totalUnread = ramUnread;
      }

      _lastKnownUnread = totalUnread;
      ChatV2ChannelLocalCache.saveUnreadCount(totalUnread);
      return totalUnread;
    },
    orElse: () => _lastKnownUnread,
  );
});
