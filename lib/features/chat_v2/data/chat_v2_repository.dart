import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/odoo_api_client.dart';
import '../../../core/error/failure.dart';
import '../application/chat_v2_channels_controller.dart';
import '../domain/models/chat_v2_inbox_item.dart';
import '../domain/models/chat_v2_poll_model.dart';
import 'models/chat_v2_channel.dart';
import 'models/chat_v2_message.dart';
import 'models/chat_v2_reaction.dart';

class ChatV2ChannelsMeta {
  const ChatV2ChannelsMeta({
    this.totalCount,
    this.unreadChannelsCount,
    this.categoryCounts = const {},
    this.maxMessageId,
    this.serverTime,
    this.availableCategories = const [],
    this.categoryLabels = const {},
  });

  final int? totalCount;
  final int? unreadChannelsCount;
  final Map<String, int> categoryCounts;
  final int? maxMessageId;
  final String? serverTime;
  final List<String> availableCategories;
  final Map<String, String> categoryLabels;

  ChatV2ChannelsMeta mergeFrom(ChatV2ChannelsMeta? previous) {
    if (previous == null) return this;
    return ChatV2ChannelsMeta(
      totalCount: totalCount ?? previous.totalCount,
      unreadChannelsCount: unreadChannelsCount ?? previous.unreadChannelsCount,
      categoryCounts: categoryCounts.isNotEmpty ? categoryCounts : previous.categoryCounts,
      maxMessageId: maxMessageId ?? previous.maxMessageId,
      serverTime: serverTime ?? previous.serverTime,
      availableCategories: availableCategories.isNotEmpty
          ? availableCategories
          : previous.availableCategories,
      categoryLabels: Map.unmodifiable({
        ...previous.categoryLabels,
        ...categoryLabels,
      }),
    );
  }

  factory ChatV2ChannelsMeta.fromMap(Map<String, dynamic> map) {
    final cats = <String, int>{};
    final rawCats = map['category_counts'];
    if (rawCats is Map) {
      rawCats.forEach((k, v) {
        final parsed = _parseInt(v);
        if (parsed != null) {
          cats[k.toString()] = parsed;
        }
      });
    }
    final labels = <String, String>{};
    final rawLabels = map['category_labels'];
    if (rawLabels is Map) {
      rawLabels.forEach((k, v) {
        final key = k.toString().trim();
        final val = v?.toString().trim() ?? '';
        if (key.isNotEmpty && key != 'ai_chat' && val.isNotEmpty) {
          labels[key] = val;
        }
      });
    }
    final available = <String>[];
    final rawAvailable = map['available_categories'];
    if (rawAvailable is List) {
      for (final item in rawAvailable) {
        final String key;
        if (item is Map) {
          key = (item['key'] ?? item['id'] ?? item['category'] ?? '')
              .toString()
              .trim();
          final itemLabel = item['label']?.toString().trim();
          if (key.isNotEmpty &&
              key != 'ai_chat' &&
              itemLabel != null &&
              itemLabel.isNotEmpty) {
            labels[key] = itemLabel;
          }
        } else {
          key = item?.toString().trim() ?? '';
        }
        if (key.isNotEmpty && key != 'ai_chat' && !available.contains(key)) {
          available.add(key);
        }
      }
    }
    return ChatV2ChannelsMeta(
      totalCount: _parseInt(map['total_count']),
      unreadChannelsCount: _parseInt(map['unread_channels_count']),
      categoryCounts: Map.unmodifiable(cats),
      maxMessageId: _parseInt(map['max_message_id']),
      serverTime: map['server_time']?.toString(),
      availableCategories: List.unmodifiable(available),
      categoryLabels: Map.unmodifiable(labels),
    );
  }

  static int? _parseInt(Object? value) {
    if (value == null || value == false) return null;
    if (value is num) return value.toInt();
    return int.tryParse(value.toString());
  }
}

class ChatV2ChannelsPageResult {
  const ChatV2ChannelsPageResult({
    required this.channels,
    this.meta,
  });

  final List<ChatV2Channel> channels;
  final ChatV2ChannelsMeta? meta;
}

class ChatV2AccessDeniedException implements Exception {
  final String message;
  const ChatV2AccessDeniedException([this.message = 'Bạn không có quyền truy cập tin nhắn của cuộc trò chuyện này']);

  @override
  String toString() => message;
}

final chatV2RepositoryProvider = Provider<ChatV2Repository>((ref) {
  return ChatV2Repository(odooApiClient);
});

class ChatV2Repository {
  ChatV2Repository(this._client);

  final OdooApiClient _client;

  static final Set<String> _resolvedAttachmentMsgIds = <String>{};
  static final Set<String> _resolvedParentMsgIds = <String>{};
  static final Map<String, List<ChatV2Attachment>> _cachedAttachmentsByMsgId = <String, List<ChatV2Attachment>>{};
  static const int _maxStaticCacheEntries = 500;
  static int? _lastChannelsCount;
  static String? _lastChannelsChecksum;
  ChatV2ChannelsMeta? _lastChannelsMeta;

  static void _rememberResolvedId(Set<String> target, String id) {
    if (target.length >= _maxStaticCacheEntries && !target.contains(id)) {
      target.remove(target.first);
    }
    target.add(id);
  }

  static void _putCachedAttachments(String msgId, List<ChatV2Attachment> atts) {
    _cachedAttachmentsByMsgId.remove(msgId);
    while (_cachedAttachmentsByMsgId.length >= _maxStaticCacheEntries) {
      _cachedAttachmentsByMsgId.remove(_cachedAttachmentsByMsgId.keys.first);
    }
    _cachedAttachmentsByMsgId[msgId] = atts;
  }

  ChatV2ChannelsMeta? get lastChannelsMeta => _lastChannelsMeta;

  /// Xóa sạch bộ nhớ đệm Chat V2 trong RAM khi logout / switch user (Protocol V2.1).
  static void clearCache() {
    _resolvedAttachmentMsgIds.clear();
    _resolvedParentMsgIds.clear();
    _cachedAttachmentsByMsgId.clear();
    _lastChannelsCount = null;
    _lastChannelsChecksum = null;
  }

  String resolveUrl(String path, {String? accessToken}) =>
      _client.authenticatedUrl(path, accessToken: accessToken);

  String? resolveAvatarUrl(String? path, {String? accessToken}) =>
      _client.resolveAvatarUrl(path, accessToken: accessToken);

  /// Phân giải response từ /api/v1/mobile/chat/channels:
  /// Tương thích ngược 100% cả khi server trả List [...] cũ lẫn Map {"channels": [...], "meta": {...}} mới.
  static ChatV2ChannelsPageResult parseChannelsResponse(dynamic data) {
    final List<dynamic> list;
    ChatV2ChannelsMeta? meta;

    if (data is List) {
      list = data;
    } else if (data is Map && data['channels'] is List) {
      list = data['channels'] as List;
      if (data['meta'] is Map) {
        meta = ChatV2ChannelsMeta.fromMap(Map<String, dynamic>.from(data['meta'] as Map));
      }
    } else if (data is Map && data['error'] != null) {
      // ponytail: backend trả error payload với HTTP 200 (proxy/nginx ghi đè status) → bộc lộ lỗi rõ ràng
      final errorMsg = data['message']?.toString() ?? data['error'].toString();
      debugPrint('🚨 [ChatV2Repository.getChannels] Backend error: $errorMsg');
      throw Exception('Lỗi tải danh sách chat: $errorMsg');
    } else {
      debugPrint('⚠️ [ChatV2Repository.getChannels] Unexpected response type: ${data.runtimeType}');
      list = const [];
    }

    final channels = list
        .whereType<Map>()
        .map((e) => ChatV2Channel.fromMap(Map<String, dynamic>.from(e)))
        .toList();

    // Sắp xếp kênh có tin nhắn mới nhất / hoạt động gần nhất lên đầu
    channels.sort((ChatV2Channel a, ChatV2Channel b) {
      final da = a.lastMessageDate ?? DateTime.fromMillisecondsSinceEpoch(0);
      final db = b.lastMessageDate ?? DateTime.fromMillisecondsSinceEpoch(0);
      return db.compareTo(da);
    });

    return ChatV2ChannelsPageResult(channels: channels, meta: meta);
  }

  Future<ChatV2ChannelsPageResult> getChannelsWithMeta({
    int? limit,
    int? offset,
    String? search,
    String? filter,
    bool showArchived = false,
    bool strictLimit = false,
    bool compact = false,
    bool withMeta = true,
    int? afterMsgId,
    String? since,
  }) async {
    final queryParams = <String, Object?>{};
    if (limit != null) queryParams['limit'] = limit.toString();
    if (offset != null) queryParams['offset'] = offset.toString();
    if (search != null && search.trim().isNotEmpty) queryParams['search'] = search.trim();
    if (filter != null && filter.trim().isNotEmpty) queryParams['filter'] = filter.trim();
    if (showArchived) queryParams['show_archived'] = '1';
    if (strictLimit) queryParams['strict_limit'] = '1';
    if (compact) queryParams['compact'] = '1';
    if (withMeta) queryParams['with_meta'] = '1';
    if (afterMsgId != null && afterMsgId > 0) queryParams['after_msg_id'] = afterMsgId.toString();
    if (since != null && since.trim().isNotEmpty) queryParams['since'] = since.trim();

    final dynamic data = await _client.get(
      '/api/v1/mobile/chat/channels',
      query: queryParams,
    ).timeout(const Duration(seconds: 25));

    if (kDebugMode) {
      if (data is List) {
        // Chỉ in log khi số lượng hoặc kênh đầu tiên có sự thay đổi để chống spam terminal khi polling
        final firstSummary = data.isNotEmpty && data.first is Map
            ? '${data.first['id']}:${data.first['last_message_date']}'
            : '';
        if (_lastChannelsCount != data.length || _lastChannelsChecksum != firstSummary) {
          _lastChannelsCount = data.length;
          _lastChannelsChecksum = firstSummary;
          debugPrint('✅ [ChatV2Repository.getChannels] Channels count: ${data.length} (updated)');
        }
      } else if (data is Map) {
        final rawList = data['channels'];
        final count = rawList is List ? rawList.length : 0;
        final firstSummary = rawList is List && rawList.isNotEmpty && rawList.first is Map
            ? '${rawList.first['id']}:${rawList.first['last_message_date']}'
            : '';
        if (_lastChannelsCount != count || _lastChannelsChecksum != firstSummary) {
          _lastChannelsCount = count;
          _lastChannelsChecksum = firstSummary;
          debugPrint('✅ [ChatV2Repository.getChannels] Channels count: $count (meta=${data['meta'] != null})');
        }
      } else {
        debugPrint('🚨 [ChatV2Repository.getChannels] Unexpected type: ${data.runtimeType} = $data');
      }
    }

    final parsed = parseChannelsResponse(data);
    if (parsed.meta != null) {
      _lastChannelsMeta = parsed.meta;
    }
    return parsed;
  }

  Future<List<ChatV2Channel>> getChannels({
    int? limit,
    int? offset,
    String? search,
    String? filter,
    bool showArchived = false,
    bool strictLimit = false,
    bool compact = false,
    bool withMeta = false,
    int? afterMsgId,
    String? since,
  }) async {
    final result = await getChannelsWithMeta(
      limit: limit,
      offset: offset,
      search: search,
      filter: filter,
      showArchived: showArchived,
      strictLimit: strictLimit,
      compact: compact,
      withMeta: withMeta,
      afterMsgId: afterMsgId,
      since: since,
    );
    return result.channels;
  }

  Future<ChatV2Channel?> getChannel(String channelId) async {
    final cid = int.tryParse(channelId);
    if (cid == null || cid <= 0) return null;

    try {
      final dynamic data = await _client.get('/api/v1/mobile/chat/channels/$channelId');
      if (data is Map) {
        return ChatV2Channel.fromMap(Map<String, dynamic>.from(data));
      }
    } catch (_) {}
    return null;
  }

  /// Tạo hoặc lấy kênh chat 1-1 trực tiếp với đối tác qua API /api/v1/mobile/chat/direct
  Future<String?> getOrCreateDirectChannel(int partnerId) async {
    final dynamic res = await _client.post(
      '/api/v1/mobile/chat/direct',
      body: {'partner_id': partnerId},
    );
    final dynamic map = (res is Map && res['data'] is Map)
        ? res['data']
        : (res is Map && res['result'] is Map ? res['result'] : res);

    if (map is Map) {
      return map['id']?.toString() ?? map['channel_id']?.toString();
    }
    return null;
  }

  bool _isChannelNotFoundError(Object error) {
    if (error is Failure && error.statusCode == 404) return true;
    final errStr = error.toString().toLowerCase();
    return errStr.contains('channel_not_found') ||
        errStr.contains('not_found') ||
        errStr.contains('not found');
  }

  Future<List<ChatV2Message>> getMessages(
    String channelId, {
    String? currentPartnerId,
    String? currentUserId,
    int limit = 35,
    String? beforeId,
    String? search,
  }) async {
    final cid = int.tryParse(channelId);
    if (cid == null || cid <= 0) return const [];

    dynamic data;
    final queryParams = <String, dynamic>{'limit': limit.toString()};
    if (beforeId != null && beforeId.isNotEmpty) {
      queryParams['before_id'] = beforeId;
    }
    if (search != null && search.trim().isNotEmpty) {
      queryParams['search'] = search.trim();
    }

    try {
      data = await _client.get(
        '/api/v1/mobile/chat/channels/$channelId/messages',
        query: queryParams,
      );
    } catch (e) {
      final errStr = e.toString().toLowerCase();
      if (errStr.contains('access denied') || errStr.contains('forbidden')) {
        debugPrint('[ChatV2Repository] getMessages: Access denied to channel $channelId');
        throw const ChatV2AccessDeniedException();
      }
      if (_isChannelNotFoundError(e)) {
        debugPrint('[ChatV2Repository] getMessages: Channel $channelId not found (removing cached channel)');
        ChatV2ChannelLocalCache.remove(channelId);
        return const [];
      }
      // Retry 1 lần nếu gặp lỗi mạng tạm thời
      try {
        data = await _client.get(
          '/api/v1/mobile/chat/channels/$channelId/messages',
          query: queryParams,
        );
      } catch (retryErr) {
        final retryErrStr = retryErr.toString().toLowerCase();
        if (retryErrStr.contains('access denied') || retryErrStr.contains('forbidden')) {
          debugPrint('[ChatV2Repository] getMessages retry: Access denied to channel $channelId');
          throw const ChatV2AccessDeniedException();
        }
        if (_isChannelNotFoundError(retryErr)) {
          debugPrint('[ChatV2Repository] getMessages retry: Channel $channelId not found (removing cached channel)');
          ChatV2ChannelLocalCache.remove(channelId);
          return const [];
        }
        rethrow;
      }
    }

    final List<dynamic> list;
    if (data is Map && data['messages'] is List) {
      list = data['messages'] as List;
    } else if (data is List) {
      list = data;
    } else {
      list = const [];
    }

    final List<ChatV2Message> messages = list
        .whereType<Map>()
        .map((m) {
          var msg = ChatV2Message.fromMap(
            Map<String, dynamic>.from(m),
            currentPartnerId: currentPartnerId,
            currentUserId: currentUserId,
          );

          // Nạp thông tin trích dẫn Reply từ bộ đệm Reply Cache nếu backend chưa có
          final replyInfo = ChatV2ReplyCache.get(msg.id);
          if (replyInfo != null) {
            msg = msg.copyWith(
              parentId: msg.parentId ?? replyInfo['parent_id'],
              parentBody: msg.parentBody ?? replyInfo['parent_body'],
              parentAuthorName: msg.parentAuthorName ?? replyInfo['parent_author_name'],
            );
          }

          if (msg.attachments.isEmpty && _cachedAttachmentsByMsgId.containsKey(msg.id)) {
            return msg.copyWith(attachments: _cachedAttachmentsByMsgId[msg.id]!);
          }
          return msg;
        })
        .toList();

    // Tự động phân giải thông tin tin nhắn trả lời (Reply Parent) nếu thiếu metadata từ backend
    final msgMap = {for (final m in messages) m.id: m};
    for (int i = 0; i < messages.length; i++) {
      final msg = messages[i];
      if (msg.parentId != null && (msg.parentBody == null || msg.parentAuthorName == null)) {
        final parent = msgMap[msg.parentId];
        if (parent != null) {
          final parentContent = parent.content.isNotEmpty
              ? parent.content
              : (parent.attachments.isNotEmpty ? parent.attachments.first.name : 'Đính kèm');
          messages[i] = msg.copyWith(
            parentBody: msg.parentBody ?? parentContent,
            parentAuthorName: msg.parentAuthorName ?? parent.authorName,
          );
        }
      }
    }

    // Tự động quét và nạp attachments cho các tin nhắn gửi từ Web Odoo hoặc app thiếu đính kèm
    final targetRpcMsgIds = messages
        .where((m) =>
            (m.content.isEmpty || m.isImageFilename || m.isDocumentFilename || m.hasImageAttachment) &&
            !_resolvedAttachmentMsgIds.contains(m.id))
        .map((m) => int.tryParse(m.id))
        .whereType<int>()
        .toList();

    if (targetRpcMsgIds.isNotEmpty) {
      try {
        final dynamic readRes = await _client.post(
          '/web/dataset/call_kw/mail.message/read',
          body: {
            'jsonrpc': '2.0',
            'method': 'call',
            'params': {
              'model': 'mail.message',
              'method': 'read',
              'args': [targetRpcMsgIds, ['id', 'attachment_ids', 'parent_id']],
              'kwargs': {},
            },
          },
          auth: true,
        );

        final rawResult = readRes is Map ? readRes['result'] : null;
        if (rawResult is List) {
          final attMap = <String, List<int>>{};
          final allAttIds = <int>[];
          for (final item in rawResult) {
            if (item is Map) {
              final mId = item['id'].toString();

              // Xử lý Many2one parent_id từ Odoo native ORM: [id, name]
              final pIdRaw = item['parent_id'];
              if (pIdRaw is List && pIdRaw.isNotEmpty) {
                final pId = pIdRaw[0].toString();
                final pName = pIdRaw.length > 1 ? pIdRaw[1].toString() : '';
                String? author;
                String? body;
                if (pName.contains(': ')) {
                  final parts = pName.split(': ');
                  final candidateAuthor = parts[0].trim();
                  if (candidateAuthor != 'Tin nhắn' &&
                      candidateAuthor != 'Tin nhắn mới' &&
                      candidateAuthor != 'Message') {
                    author = candidateAuthor;
                  }
                  body = parts.sublist(1).join(': ').trim();
                } else if (pName.trim().isNotEmpty && pName.trim() != 'Tin nhắn') {
                  body = pName.trim();
                }

                final cleanBody = ChatV2Message.formatReplyPreviewBody(body);
                if (cleanBody.isNotEmpty && cleanBody != '...') {
                  ChatV2ReplyCache.set(mId, parentId: pId, parentAuthorName: author, parentBody: cleanBody);
                  final idx = messages.indexWhere((m) => m.id == mId);
                  if (idx != -1) {
                    messages[idx] = messages[idx].copyWith(
                      parentId: messages[idx].parentId ?? pId,
                      parentAuthorName: messages[idx].parentAuthorName ?? author,
                      parentBody: messages[idx].parentBody ?? cleanBody,
                    );
                  }
                }
              }

              if (item['attachment_ids'] is List) {
                final aIds = (item['attachment_ids'] as List)
                    .map((a) => a is int ? a : int.tryParse(a.toString()))
                    .whereType<int>()
                    .toList();
                if (aIds.isNotEmpty) {
                  attMap[mId] = aIds;
                  allAttIds.addAll(aIds);
                }
              }
            }
          }

          if (allAttIds.isNotEmpty) {
            final dynamic attDetailsRes = await _client.post(
              '/web/dataset/call_kw/ir.attachment/read',
              body: {
                'jsonrpc': '2.0',
                'method': 'call',
                'params': {
                  'model': 'ir.attachment',
                  'method': 'read',
                  'args': [allAttIds, ['id', 'name', 'mimetype', 'file_size']],
                  'kwargs': {},
                },
              },
              auth: true,
            );

            final attDetailsList = attDetailsRes is Map ? attDetailsRes['result'] : null;
            final attachmentObjects = <int, ChatV2Attachment>{};
            if (attDetailsList is List) {
              for (final attItem in attDetailsList) {
                if (attItem is Map && attItem['id'] != null) {
                  final aid = attItem['id'] as int;
                  final aName = (attItem['name'] ?? 'file').toString();
                  final aMime = attItem['mimetype']?.toString();
                  final aSize = attItem['file_size'] is int ? attItem['file_size'] as int : null;
                  final isImg = aMime?.startsWith('image/') == true ||
                      aName.endsWith('.png') ||
                      aName.endsWith('.jpg') ||
                      aName.endsWith('.jpeg') ||
                      aName.endsWith('.webp') ||
                      aName.endsWith('.gif');
                  attachmentObjects[aid] = ChatV2Attachment(
                    id: aid.toString(),
                    name: aName,
                    mimetype: aMime,
                    fileSize: aSize,
                    url: isImg ? '/web/image/$aid' : '/api/v1/mobile/attachments/$aid/download',
                    downloadUrl: '/api/v1/mobile/attachments/$aid/download',
                  );
                }
              }
            }

            for (int i = 0; i < messages.length; i++) {
              final msg = messages[i];
              if (attMap.containsKey(msg.id)) {
                final targetAttIds = attMap[msg.id]!;
                final attachedList = targetAttIds
                    .map((aid) => attachmentObjects[aid] ?? ChatV2Attachment(
                          id: aid.toString(),
                          name: msg.isDocumentFilename ? msg.content : 'file',
                          url: '/api/v1/mobile/attachments/$aid/download',
                          downloadUrl: '/api/v1/mobile/attachments/$aid/download',
                          mimetype: 'application/octet-stream',
                        ))
                    .toList();
                messages[i] = msg.copyWith(attachments: attachedList);
                _putCachedAttachments(msg.id, attachedList);
              }
            }
          }
        }
        for (final mid in targetRpcMsgIds) {
          final midStr = mid.toString();
          _rememberResolvedId(_resolvedAttachmentMsgIds, midStr);
          _rememberResolvedId(_resolvedParentMsgIds, midStr);
        }
      } catch (_) {}
    }

    // Tự động phân giải thông tin tin nhắn trả lời (Reply Parent) nếu thiếu metadata từ backend
    final updatedMsgMap = {for (final m in messages) m.id: m};
    for (int i = 0; i < messages.length; i++) {
      final msg = messages[i];
      if (msg.parentId != null && (msg.parentBody == null || msg.parentAuthorName == null)) {
        final parent = updatedMsgMap[msg.parentId];
        if (parent != null) {
          final parentContent = parent.content.isNotEmpty
              ? parent.content
              : (parent.attachments.isNotEmpty ? parent.attachments.first.name : 'Đính kèm');
          messages[i] = msg.copyWith(
            parentBody: msg.parentBody ?? parentContent,
            parentAuthorName: msg.parentAuthorName ?? parent.authorName,
          );
        }
      }
    }

    return messages;
  }

  /// Lấy toàn bộ lịch sử media (ảnh, tài liệu, liên kết) của phòng chat từ backend O(1).
  Future<ChatV2ChannelMediaResult> getChannelMedia(
    String channelId, {
    String type = 'all',
    int limit = 50,
    int offset = 0,
  }) async {
    final cid = int.tryParse(channelId);
    if (cid == null || cid <= 0) return const ChatV2ChannelMediaResult();

    try {
      final dynamic data = await _client.get(
        '/api/v1/mobile/chat/channels/$channelId/media',
        query: {
          'type': type,
          'limit': limit.toString(),
          'offset': offset.toString(),
        },
      );

      if (data is Map) {
        return ChatV2ChannelMediaResult.fromMap(
          Map<String, dynamic>.from(data),
          type: type,
        );
      }
      return const ChatV2ChannelMediaResult();
    } catch (e) {
      debugPrint('[ChatV2Repository] getChannelMedia error: $e');
      return const ChatV2ChannelMediaResult();
    }
  }

  Future<ChatV2Attachment> uploadAttachment({
    required String filename,
    required Uint8List bytes,
    String? filePath,
    String? mimetype,
    String? resModel,
    int? resId,
    void Function(int sentBytes, int totalBytes)? onProgress,
    UploadCancelToken? cancelToken,
  }) async {
    final dynamic data = await _client.uploadMultipart(
      '/api/v1/mobile/attachments/upload',
      files: <MultipartUploadFile>[
        MultipartUploadFile(
          field: 'file',
          filename: filename,
          filePath: filePath,
          bytes: bytes,
          mimetype: mimetype,
        ),
      ],
      fields: <String, String>{
        if (resModel != null && resModel.isNotEmpty) 'res_model': resModel,
        if (resId != null) 'res_id': resId.toString(),
      },
      onProgress: onProgress,
      cancelToken: cancelToken,
    );

    if (data is Map) {
      final rawMap = data['attachment'] is Map
          ? Map<String, dynamic>.from(data['attachment'] as Map)
          : Map<String, dynamic>.from(data);
      return ChatV2Attachment.fromMap(rawMap);
    }
    throw Exception('Phản hồi upload tệp không hợp lệ từ máy chủ.');
  }

  Future<List<ChatV2Attachment>> uploadAttachmentsBatch({
    required List<({String filename, Uint8List bytes, String? mimetype})> files,
    String? resModel,
    int? resId,
    void Function(int sentBytes, int totalBytes)? onProgress,
    UploadCancelToken? cancelToken,
  }) async {
    if (files.isEmpty) return [];

    // 1. Gọi API batch endpoint qua multipart/form-data
    try {
      final dynamic data = await _client.uploadMultipart(
        '/api/v1/mobile/attachments/upload-batch',
        files: files
            .map(
              (f) => MultipartUploadFile(
                field: 'files',
                filename: f.filename,
                bytes: f.bytes,
                mimetype: f.mimetype,
              ),
            )
            .toList(),
        fields: <String, String>{
          if (resModel != null && resModel.isNotEmpty) 'res_model': resModel,
          if (resId != null) 'res_id': resId.toString(),
        },
        onProgress: onProgress,
        cancelToken: cancelToken,
      );

      if (data is Map && data['attachments'] is List) {
        return (data['attachments'] as List)
            .map((item) => ChatV2Attachment.fromMap(Map<String, dynamic>.from(item as Map)))
            .toList();
      }
    } on UploadCancelledException {
      rethrow;
    } catch (e) {
      if (cancelToken?.isCancelled == true) {
        throw const UploadCancelledException();
      }
      if (e.toString().contains('413') || e.toString().contains('vượt quá')) {
        rethrow;
      }
      if (kDebugMode) {
        debugPrint('[ChatV2Repository] Batch upload fallback to parallel: $e');
      }
    }

    // 2. Fallback dự phòng song song nếu server chưa có upload-batch
    final fallbackList = await Future.wait(
      files.map(
        (f) => uploadAttachment(
          filename: f.filename,
          bytes: f.bytes,
          mimetype: f.mimetype,
          resModel: resModel,
          resId: resId,
          cancelToken: cancelToken,
        ),
      ),
    );
    return fallbackList;
  }

  Future<ChatV2Message> sendMessage(
    String channelId,
    String body, {
    List<int>? attachmentIds,
    List<int>? partnerIds,
    List<Map<String, dynamic>>? mentionedPartners,
    String? currentPartnerId,
    String? currentUserId,
    String authorName = 'Tôi',
    String? parentId,
    String? parentBody,
    String? parentAuthorName,
  }) async {
    final cid = int.tryParse(channelId);
    if (cid == null || cid <= 0) {
      throw Exception('Mã phòng trò chuyện không hợp lệ: $channelId');
    }

    final payload = <String, dynamic>{
      'channel_id': int.tryParse(channelId) ?? channelId,
      'body': body,
    };
    if (attachmentIds != null && attachmentIds.isNotEmpty) {
      payload['attachment_ids'] = attachmentIds;
    }
    if (partnerIds != null && partnerIds.isNotEmpty) {
      payload['partner_ids'] = partnerIds;
    }
    if (mentionedPartners != null && mentionedPartners.isNotEmpty) {
      payload['mentioned_partners'] = mentionedPartners;
    }
    if (parentId != null && parentId.isNotEmpty) {
      payload['parent_id'] = int.tryParse(parentId) ?? parentId;
    }

    final dynamic data = await _client.post(
      '/api/v1/mobile/chat/messages',
      body: payload,
    );

    if (data is Map) {
      final parsed = ChatV2Message.fromMap(
        Map<String, dynamic>.from(data),
        currentPartnerId: currentPartnerId,
        currentUserId: currentUserId,
      );
      if (parentId != null) {
        return parsed.copyWith(
          parentId: parentId,
          parentBody: parsed.parentBody ?? parentBody,
          parentAuthorName: parsed.parentAuthorName ?? parentAuthorName,
        );
      }
      return parsed;
    }

    return ChatV2Message(
      id: DateTime.now().millisecondsSinceEpoch.toString(),
      channelId: channelId,
      content: body,
      authorId: currentPartnerId,
      authorName: authorName,
      createdAt: DateTime.now(),
      isMine: true,
      status: 'sent',
      parentId: parentId,
      parentBody: parentBody,
      parentAuthorName: parentAuthorName,
    );
  }

  Future<void> markAsRead(String channelId) async {
    try {
      await _client.post('/api/v1/mobile/chat/channels/$channelId/mark-read');
    } catch (_) {
      try {
        await _client.post('/api/v1/mobile/chat/channels/$channelId/seen');
      } catch (_) {}
    }
  }

  Future<void> editMessage(String messageId, String newBody) async {
    final msgIdInt = int.tryParse(messageId);
    try {
      await _client.post(
        '/api/v1/mobile/chat/messages/$messageId/edit',
        body: {'body': newBody},
      );
    } catch (e) {
      // Fallback 1: Odoo ORM JSON-RPC call_kw mail.message/write
      if (msgIdInt != null) {
        try {
          await _client.post(
            '/web/dataset/call_kw/mail.message/write',
            body: {
              'jsonrpc': '2.0',
              'method': 'call',
              'params': {
                'model': 'mail.message',
                'method': 'write',
                'args': [[msgIdInt], {'body': newBody}],
                'kwargs': {},
              },
            },
            auth: true,
          );
          return;
        } catch (_) {}
      }
      rethrow;
    }
  }

  Future<Map<String, dynamic>?> deleteMessage(String messageId) async {
    final msgIdInt = int.tryParse(messageId);
    try {
      final dynamic res = await _client.post(
        '/api/v1/mobile/chat/messages/$messageId/delete',
        body: {},
      );
      if (res is Map<String, dynamic>) {
        return res;
      } else if (res is Map) {
        return Map<String, dynamic>.from(res);
      }
      return {'status': 'success', 'deleted': true};
    } catch (e) {
      // Fallback 1: Odoo ORM JSON-RPC call_kw mail.message/unlink
      if (msgIdInt != null) {
        try {
          await _client.post(
            '/web/dataset/call_kw/mail.message/unlink',
            body: {
              'jsonrpc': '2.0',
              'method': 'call',
              'params': {
                'model': 'mail.message',
                'method': 'unlink',
                'args': [[msgIdInt]],
                'kwargs': {},
              },
            },
            auth: true,
          );
          return {'status': 'success', 'deleted': true, 'recalled': false};
        } catch (_) {
          // Fallback 2: Clear body to recall message if unlink is restricted
          try {
            await _client.post(
              '/web/dataset/call_kw/mail.message/write',
              body: {
                'jsonrpc': '2.0',
                'method': 'call',
                'params': {
                  'model': 'mail.message',
                  'method': 'write',
                  'args': [[msgIdInt], {'body': '<i>Tin nhắn đã được thu hồi</i>'}],
                  'kwargs': {},
                },
              },
              auth: true,
            );
            return {
              'status': 'success',
              'deleted': false,
              'recalled': true,
              'body': '<i>Tin nhắn đã được thu hồi</i>',
            };
          } catch (_) {}
        }
      }
      rethrow;
    }
  }

  Future<List<ChatV2Message>> getPinnedMessages(
    String channelId, {
    String? currentPartnerId,
    String? currentUserId,
  }) async {
    final cid = int.tryParse(channelId);
    if (cid == null || cid <= 0) return const [];
    try {
      final dynamic data = await _client.get(
        '/api/v1/mobile/chat/channels/$channelId/pinned-messages',
      ).timeout(const Duration(seconds: 15));

      final List<dynamic> list;
      if (data is Map && data['messages'] is List) {
        list = data['messages'] as List;
      } else if (data is List) {
        list = data;
      } else {
        list = const [];
      }

      final partnerId = currentPartnerId ?? _client.session?.partnerId.toString();
      final userId = currentUserId ?? _client.session?.uid.toString();

      return list
          .whereType<Map>()
          .map((e) => ChatV2Message.fromMap(
                Map<String, dynamic>.from(e),
                currentPartnerId: partnerId,
                currentUserId: userId,
              ))
          .toList();
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[ChatV2Repository] getPinnedMessages error for $channelId: $e');
      }
      return const [];
    }
  }

  Future<ChatV2Message> sendPoll({
    required String channelId,
    required String question,
    required List<String> options,
    bool allowMultiple = false,
    String? currentPartnerId,
    String? currentUserId,
    String authorName = 'Tôi',
  }) async {
    final body = ChatV2Poll.buildMessageBody(
      question: question,
      options: options,
      allowMultiple: allowMultiple,
      creatorId: int.tryParse(currentPartnerId ?? ''),
      creatorName: authorName,
    );

    return sendMessage(
      channelId,
      body,
      currentPartnerId: currentPartnerId,
      currentUserId: currentUserId,
      authorName: authorName,
    );
  }

  Future<ChatV2Poll?> votePoll({
    required String messageId,
    required int optionId,
  }) async {
    try {
      final dynamic data = await _client.post(
        '/api/v1/mobile/chat/messages/$messageId/poll/vote',
        body: {'option_id': optionId},
      );

      if (data is Map && data['poll'] is Map) {
        return ChatV2Poll.fromJson(Map<String, dynamic>.from(data['poll'] as Map));
      }
    } catch (e) {
      if (kDebugMode) {
        debugPrint('Vote poll error for message $messageId: $e');
      }
      rethrow;
    }
    return null;
  }

  Future<void> leaveChannel(String channelId) async {
    final chIdInt = int.tryParse(channelId);
    try {
      await _client.post(
        '/api/v1/mobile/chat/channels/$channelId/leave',
        body: {},
      );
    } catch (_) {
      try {
        await _client.post(
          '/api/v1/mobile/chat/channels/$channelId/archive',
          body: {},
        );
      } catch (_) {
        if (chIdInt != null) {
          try {
            await _client.post(
              '/web/dataset/call_kw/discuss.channel/action_unfollow',
              body: {
                'jsonrpc': '2.0',
                'method': 'call',
                'params': {
                  'model': 'discuss.channel',
                  'method': 'action_unfollow',
                  'args': [[chIdInt]],
                  'kwargs': {},
                },
              },
              auth: true,
            );
          } catch (_) {}
        }
      }
    }
  }

  Future<void> archiveChannel(String channelId) async {
    await _client.post('/api/v1/mobile/chat/channels/$channelId/archive');
  }

  Future<void> unarchiveChannel(String channelId) async {
    await _client.post('/api/v1/mobile/chat/channels/$channelId/unarchive');
  }

  Future<bool> muteChannel(String channelId, {bool mute = true, int minutes = -1, int? duration}) async {
    final effectiveMinutes = duration ?? minutes;
    try {
      final res = await _client.post(
        '/api/v1/mobile/chat/channels/$channelId/mute',
        body: {'mute': mute, 'minutes': effectiveMinutes, 'duration': effectiveMinutes},
      );
      if (res is Map && res['is_muted'] != null) {
        return res['is_muted'] == true;
      }
      return mute;
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[ChatV2Repository] muteChannel error: $e');
      }
      return mute;
    }
  }

  Future<List<ChatV2Member>> fetchChannelMembers(String channelId) async {
    final chIdInt = int.tryParse(channelId);
    if (chIdInt == null) return [];
    try {
      final res = await _client
          .get('/api/v1/mobile/chat/channels/$chIdInt/members')
          .timeout(const Duration(seconds: 10));
      if (res is Map && res['members'] is List) {
        return (res['members'] as List)
            .map((m) => ChatV2Member.fromJson(m))
            .where((m) => m.name.isNotEmpty)
            .toList();
      } else if (res is List) {
        return res
            .map((m) => ChatV2Member.fromJson(m))
            .where((m) => m.name.isNotEmpty)
            .toList();
      }
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[ChatV2Repository] fetchChannelMembers error for $channelId: $e');
      }
    }
    return [];
  }

  Future<Map<String, dynamic>> addChannelMembers({
    required String channelId,
    required List<int> partnerIds,
  }) async {
    final cid = int.tryParse(channelId);
    if (cid == null || cid <= 0) {
      throw Exception('Mã phòng trò chuyện không hợp lệ: $channelId');
    }
    if (partnerIds.isEmpty) {
      return {'status': 'empty_selection', 'member_count': 0};
    }

    final dynamic data = await _client.post(
      '/api/v1/mobile/chat/channels/$cid/members/add',
      body: {'partner_ids': partnerIds},
    );

    if (data is Map) {
      return Map<String, dynamic>.from(data);
    }
    return {'status': 'success'};
  }

  Future<List<ChatV2Reaction>?> toggleReaction({
    required String messageId,
    required String content,
  }) async {
    try {
      final dynamic data = await _client.post(
        '/api/v1/mobile/chat/reaction',
        body: {
          'message_id': messageId,
          'content': content,
        },
      );
      if (data is Map && data['reactions'] is List) {
        return (data['reactions'] as List)
            .map((e) => ChatV2Reaction.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList();
      }
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[ChatV2Repository] toggleReaction error for $messageId: $e');
      }
    }
    return null;
  }

  Future<void> markAsUnread(String channelId) async {
    final cid = int.tryParse(channelId) ?? 0;
    try {
      await _client.post(
        '/api/v1/mobile/chat/channels/$channelId/mark-unread',
        body: {'channel_id': cid},
      );
    } catch (_) {
      try {
        await _client.post(
          '/api/v1/mobile/chat/channels/$channelId/unread',
          body: {},
        );
      } catch (e) {
        if (kDebugMode) {
          debugPrint('[ChatV2Repository] markAsUnread error: $e');
        }
      }
    }
  }

  Future<bool> togglePinMessage({
    required String channelId,
    required String messageId,
    bool? pinned,
  }) async {
    final cid = int.tryParse(channelId) ?? 0;
    final mid = int.tryParse(messageId) ?? 0;
    final body = <String, dynamic>{
      'message_id': mid,
      'channel_id': cid,
    };
    if (pinned != null) {
      body['pinned'] = pinned;
    }
    try {
      final res = await _client.post(
        '/api/v1/mobile/chat/channels/$channelId/pin-message',
        body: body,
      );
      if (res is Map && res['is_pinned'] is bool) {
        return res['is_pinned'] as bool;
      }
      return pinned ?? true;
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[ChatV2Repository] togglePinMessage error: $e');
      }
      try {
        final fallbackBody = <String, dynamic>{
          'channel_id': cid,
        };
        if (pinned != null) {
          fallbackBody['pinned'] = pinned;
        }
        final fallbackRes = await _client.post(
          '/api/v1/mobile/chat/messages/$messageId/pin',
          body: fallbackBody,
        );
        if (fallbackRes is Map && fallbackRes['is_pinned'] is bool) {
          return fallbackRes['is_pinned'] as bool;
        }
        return pinned ?? true;
      } catch (fallbackError) {
        if (kDebugMode) {
          debugPrint('[ChatV2Repository] togglePinMessage fallback error: $fallbackError');
        }
        rethrow;
      }
    }
  }

  Future<void> removeChannelMember({
    required String channelId,
    required int partnerId,
  }) async {
    final cid = int.tryParse(channelId) ?? 0;
    try {
      await _client.post(
        '/api/v1/mobile/chat/channels/$channelId/members/remove',
        body: {'partner_id': partnerId, 'channel_id': cid},
      );
    } catch (_) {
      try {
        await _client.post(
          '/api/v1/mobile/chat/channels/$channelId/kick',
          body: {'partner_id': partnerId},
        );
      } catch (e) {
        if (kDebugMode) {
          debugPrint('[ChatV2Repository] removeChannelMember error: $e');
        }
        rethrow;
      }
    }
  }

  Future<Map<String, dynamic>> renameChannel({
    required String channelId,
    required String name,
  }) async {
    final cid = int.tryParse(channelId) ?? 0;
    final trimmedName = name.trim();
    final body = {
      'channel_id': cid,
      'name': trimmedName,
    };
    try {
      final res = await _client.post(
        '/api/v1/mobile/chat/channels/$channelId/rename',
        body: body,
      );
      if (res is Map<String, dynamic>) {
        return res;
      }
      return {'status': 'success', 'name': trimmedName};
    } catch (_) {
      try {
        final fallbackRes = await _client.post(
          '/api/v1/mobile/chat/rename_channel',
          body: body,
        );
        if (fallbackRes is Map<String, dynamic>) {
          return fallbackRes;
        }
        return {'status': 'success', 'name': trimmedName};
      } catch (e) {
        if (kDebugMode) {
          debugPrint('[ChatV2Repository] renameChannel error: $e');
        }
        rethrow;
      }
    }
  }

  Future<Map<String, dynamic>> updateChannelAvatar({
    required String channelId,
    String? base64Image,
    bool isRemove = false,
  }) async {
    final cid = int.tryParse(channelId) ?? 0;
    final body = <String, dynamic>{
      'channel_id': cid,
      if (isRemove) 'action': 'remove',
      if (!isRemove && base64Image != null) 'avatar': base64Image,
    };
    try {
      final res = await _client.post(
        '/api/v1/mobile/chat/channels/$channelId/avatar',
        body: body,
      );
      if (res is Map<String, dynamic>) {
        return res;
      }
      return {'status': 'success'};
    } catch (_) {
      try {
        final fallbackRes = await _client.post(
          '/api/v1/mobile/avatar/channels/$channelId/upload',
          body: body,
        );
        if (fallbackRes is Map<String, dynamic>) {
          return fallbackRes;
        }
        return {'status': 'success'};
      } catch (e) {
        if (kDebugMode) {
          debugPrint('[ChatV2Repository] updateChannelAvatar error: $e');
        }
        rethrow;
      }
    }
  }

  Future<Map<String, dynamic>> updateMemberNickname({
    required String channelId,
    int? memberId,
    int? partnerId,
    required String nickname,
  }) async {
    final cid = int.tryParse(channelId) ?? 0;
    final trimmed = nickname.trim();
    final body = {
      'channel_id': cid,
      'member_id': ?memberId,
      'partner_id': ?partnerId,
      'nickname': trimmed,
      'custom_channel_name': trimmed,
    };
    try {
      final res = await _client.post(
        '/api/v1/mobile/chat/channels/$channelId/nickname',
        body: body,
      );
      if (res is Map<String, dynamic>) {
        return res;
      }
      return {'status': 'success', 'nickname': trimmed};
    } catch (_) {
      try {
        final fallbackRes = await _client.post(
          '/api/v1/mobile/chat/nickname',
          body: body,
        );
        if (fallbackRes is Map<String, dynamic>) {
          return fallbackRes;
        }
        return {'status': 'success', 'nickname': trimmed};
      } catch (e) {
        if (kDebugMode) {
          debugPrint('[ChatV2Repository] updateMemberNickname error: $e');
        }
        rethrow;
      }
    }
  }

  // ===========================================================================
  // Discuss Native: Inbox (Needaction), Starred, History
  // ===========================================================================

  /// Lấy danh sách tin nhắn Hộp thư đến (Needaction)
  Future<List<ChatV2InboxItem>> fetchInboxMessages({
    int limit = 40,
    int offset = 0,
  }) async {
    try {
      final res = await _client.get(
        '/api/v1/mobile/chat/inbox',
        query: {'limit': limit, 'offset': offset},
      ).timeout(const Duration(seconds: 12));
      if (res is Map && res['messages'] is List) {
        return (res['messages'] as List)
            .whereType<Map>()
            .map((m) => ChatV2InboxItem.fromJson(Map<String, dynamic>.from(m)))
            .toList();
      }
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[ChatV2Repository] fetchInboxMessages error: $e');
      }
      rethrow;
    }
    return [];
  }

  /// Lấy danh sách tin nhắn Đã gắn sao (Starred)
  Future<List<ChatV2InboxItem>> fetchStarredMessages({
    int limit = 40,
    int offset = 0,
  }) async {
    try {
      final res = await _client.get(
        '/api/v1/mobile/chat/starred',
        query: {'limit': limit, 'offset': offset},
      ).timeout(const Duration(seconds: 12));
      if (res is Map && res['messages'] is List) {
        return (res['messages'] as List)
            .whereType<Map>()
            .map((m) => ChatV2InboxItem.fromJson(Map<String, dynamic>.from(m)))
            .toList();
      }
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[ChatV2Repository] fetchStarredMessages error: $e');
      }
      rethrow;
    }
    return [];
  }

  /// Lấy danh sách tin nhắn Lịch sử (History)
  Future<List<ChatV2InboxItem>> fetchHistoryMessages({
    int limit = 40,
    int offset = 0,
  }) async {
    try {
      final res = await _client.get(
        '/api/v1/mobile/chat/history',
        query: {'limit': limit, 'offset': offset},
      ).timeout(const Duration(seconds: 12));
      if (res is Map && res['messages'] is List) {
        return (res['messages'] as List)
            .whereType<Map>()
            .map((m) => ChatV2InboxItem.fromJson(Map<String, dynamic>.from(m)))
            .toList();
      }
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[ChatV2Repository] fetchHistoryMessages error: $e');
      }
      rethrow;
    }
    return [];
  }

  /// Bật / tắt gắn sao cho tin nhắn (Starred)
  Future<bool> toggleStarMessage(int messageId, {bool? star}) async {
    try {
      final body = <String, dynamic>{
        'star': ?star,
      };
      final res = await _client.post(
        '/api/v1/mobile/chat/messages/$messageId/star',
        body: body,
      );
      if (res is Map && res['is_starred'] is bool) {
        return res['is_starred'] as bool;
      }
      return star ?? true;
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[ChatV2Repository] toggleStarMessage error for $messageId: $e');
      }
      rethrow;
    }
  }

  /// Đánh dấu tin nhắn là đã xử lý (Mark as Done - loại khỏi Inbox chuyển sang History)
  Future<bool> markMessageDone(int messageId) async {
    try {
      final res = await _client.post(
        '/api/v1/mobile/chat/messages/$messageId/mark-done',
        body: {},
      );
      if (res is Map && res['status'] == 'success') {
        return true;
      }
      return true;
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[ChatV2Repository] markMessageDone error for $messageId: $e');
      }
      rethrow;
    }
  }

  /// Đánh dấu tất cả tin nhắn trong Inbox là đã xử lý (Mark All as Done)
  Future<int> markAllInboxDone() async {
    try {
      final res = await _client.post(
        '/api/v1/mobile/chat/inbox/mark-all-done',
        body: {},
      );
      if (res is Map && res['marked_count'] is int) {
        return res['marked_count'] as int;
      }
      return 0;
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[ChatV2Repository] markAllInboxDone error: $e');
      }
      rethrow;
    }
  }

  /// Tạo Ticket trực tiếp từ đoạn chat sử dụng Odoo Native Discuss command
  Future<Map<String, dynamic>> createTicketFromChat({
    required String channelId,
    required String title,
  }) async {
    final cid = int.tryParse(channelId) ?? 0;
    final trimmedTitle = title.trim();
    final body = {
      'title': trimmedTitle,
    };
    try {
      final res = await _client.post(
        '/api/v1/mobile/chat/channels/$cid/create-ticket',
        body: body,
      );
      if (res is Map<String, dynamic>) {
        return res;
      }
      return {'status': 'success'};
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[ChatV2Repository] createTicketFromChat error: $e');
      }
      rethrow;
    }
  }
}

