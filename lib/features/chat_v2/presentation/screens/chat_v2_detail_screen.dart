import 'dart:async';

import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:lucide_flutter/lucide_flutter.dart';

import '../../../../core/api/odoo_api_client.dart';
import '../../../../core/utils/image_cache_sizing.dart';
import '../../../../core/utils/vietnamese_text.dart';
import '../../application/chat_v2_channels_controller.dart';
import '../../application/chat_v2_inbox_controller.dart';
import '../../application/chat_v2_messages_controller.dart';
import '../../application/chat_v2_read_state_controller.dart';
import '../../data/models/chat_v2_channel.dart';
import '../../data/models/chat_v2_message.dart';
import '../../application/chat_v2_typing_controller.dart';
import '../../application/chat_v2_presence_controller.dart';
import '../../data/chat_v2_realtime_service.dart';
import '../../data/chat_v2_repository.dart';
import '../../../auth/application/auth_controller.dart';
import '../theme/chat_v2_theme.dart';
import '../widgets/chat_v2_input_bar.dart';
import '../widgets/chat_v2_message_item.dart';
import '../widgets/chat_v2_info_sheet.dart';
import '../widgets/chat_v2_forward_sheet.dart';
import '../widgets/chat_v2_reaction_details_sheet.dart';
import '../widgets/chat_v2_avatar_action_sheet.dart';
import '../widgets/chat_v2_sync_status_banner.dart';
import '../../application/chat_v2_call_controller.dart';
import '../../domain/models/chat_v2_call_session.dart';
import 'chat_v2_call_screen.dart';
import 'chat_v2_image_viewer_screen.dart';
import '../../../../core/utils/local_attachment_cache.dart';
import 'package:permission_handler/permission_handler.dart';

class ChatV2DetailScreen extends ConsumerStatefulWidget {
  const ChatV2DetailScreen({
    super.key,
    required this.channelId,
    this.title,
    this.initialAvatarUrl,
    this.initialPartnerId,
  });

  final String channelId;
  final String? title;
  final String? initialAvatarUrl;
  final String? initialPartnerId;

  @override
  ConsumerState<ChatV2DetailScreen> createState() => _ChatV2DetailScreenState();
}

class _ChatV2DetailScreenState extends ConsumerState<ChatV2DetailScreen> {
  late final ScrollController _scrollController;
  final bool _isSending = false;
  bool _isDialingLock = false;
  ChatV2Message? _replyingTo;
  ChatV2Message? _editingMsg;
  final TextEditingController _inputController = TextEditingController();
  final FocusNode _inputFocusNode = FocusNode();

  String? _highlightedMessageId;
  Timer? _highlightTimer;
  bool _showScrollToBottom = false;
  String? _pendingTargetId;
  final Map<String, GlobalKey> _messageKeys = {};
  final Map<int, bool> _starredMessageOverrides = <int, bool>{};

  GlobalKey _getKeyForMessage(String id) {
    return _messageKeys.putIfAbsent(id, () => GlobalKey());
  }

  bool _isSearching = false;
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();
  List<String> _matchedMessageIds = [];
  int _currentMatchIndex = 0;
  Timer? _searchDebounceTimer;
  int _searchRequestSeq = 0;
  bool _isSearchingRemote = false;

  @override
  void initState() {
    super.initState();
    _scrollController = ScrollController();
    _scrollController.addListener(_onScroll);

    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final initialCh = ref.read(chatV2ChannelsProvider.select(
        (async) => async.valueOrNull?.where((c) => c.id == widget.channelId).firstOrNull,
      ));
      ref
          .read(chatV2ReadStateProvider.notifier)
          .markChannelAsRead(widget.channelId, lastMessageDate: initialCh?.lastMessageDate);

      final cleanTitle = widget.title != null ? ChatV2Channel.cleanChannelName(widget.title!) : null;
      final titleLower = (cleanTitle ?? widget.title ?? '').toLowerCase();
      final isLikelyNonDirect = titleLower.contains('internal') ||
          titleLower.contains('tư vấn') ||
          titleLower.contains('hỗ trợ') ||
          titleLower.contains('cskh') ||
          titleLower.contains('support');

      if (isLikelyNonDirect) {
        ChatV2ChannelLocalCache.removePinnedDirectChannel(widget.channelId);
      } else if (cleanTitle != null && cleanTitle.isNotEmpty) {
        final existing = ChatV2ChannelLocalCache.getPinnedDirectChannel(widget.channelId);
        // Nếu đã có channel, cập nhật thông tin và GIỮ NGUYÊN lastMessage nếu có
        if (existing != null) {
          final updatedCh = existing.copyWith(
            name: cleanTitle,
            avatarUrl: widget.initialAvatarUrl ?? existing.avatarUrl,
            lastMessage: existing.lastMessage,
            lastMessageDate: existing.lastMessageDate ?? DateTime.now(),
            lastMessageAuthorId: existing.lastMessageAuthorId,
            lastMessageAuthorName: existing.lastMessageAuthorName,
            unreadCount: 0,
          );
          ChatV2ChannelLocalCache.pinDirectChannel(updatedCh);
        } else {
          final directCh = ChatV2Channel(
            id: widget.channelId,
            name: cleanTitle,
            channelType: 'chat',
            isGroup: false,
            memberCount: 2,
            avatarUrl: widget.initialAvatarUrl,
            directPartnerId: widget.initialPartnerId,
            directPartnerName: cleanTitle,
            lastMessageDate: DateTime.now(),
            unreadCount: 0,
          );
          ChatV2ChannelLocalCache.pinDirectChannel(directCh);
        }
      }

      // Tự động kiểm tra và nạp thông tin kênh để luôn có channel metadata chuẩn
      final currentChannel = ref.read(chatV2ChannelsProvider.select(
        (async) => async.valueOrNull?.where((c) => c.id == widget.channelId).firstOrNull,
      ));
      if (currentChannel == null || currentChannel.displayName == 'Trò chuyện' || currentChannel.displayName.isEmpty) {
        try {
          final ch = await ref.read(chatV2RepositoryProvider).getChannel(widget.channelId);
          if (ch != null && mounted) {
            ChatV2ChannelLocalCache.updateChannel(ch, addIfMissing: true);
            if (!ch.isGroup && ch.channelType == 'chat' && ch.memberCount <= 2 && ch.name.toLowerCase() != 'internal') {
              ChatV2ChannelLocalCache.pinDirectChannel(ch);
            } else {
              ChatV2ChannelLocalCache.removePinnedDirectChannel(widget.channelId);
            }
            final pId = ch.partnerId ?? ch.directPartnerId;
            if (pId != null && pId.isNotEmpty && ch.imStatus.isNotEmpty) {
              ref.read(chatV2PresenceProvider.notifier).updatePresence(pId, ch.imStatus);
            }
          }
        } catch (_) {}
      } else {
        if (!currentChannel.isGroup && currentChannel.channelType == 'chat' && currentChannel.memberCount <= 2 && currentChannel.name.toLowerCase() != 'internal') {
          ChatV2ChannelLocalCache.pinDirectChannel(currentChannel);
        } else {
          ChatV2ChannelLocalCache.removePinnedDirectChannel(widget.channelId);
        }
      }

      // Kích hoạt nạp messages sớm nếu kênh chưa có lastMessage để cập nhật ngay vào Chat List
      if (currentChannel?.lastMessage == null || currentChannel!.lastMessage!.isEmpty) {
        unawaited(() async {
          try {
            final msgs = await ref.read(chatV2RepositoryProvider).getMessages(widget.channelId, limit: 10);
            if (msgs.isNotEmpty) {
              final topMsg = msgs.first;
              ChatV2ChannelLocalCache.updateChannelLastMessage(
                widget.channelId,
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
          } catch (_) {}
        }().catchError((_) {}));
      }

      // Nạp danh sách thành viên kênh và đồng bộ presence live (tác vụ ngầm không block UI)
      unawaited(
        ref.read(chatV2ChannelsProvider.notifier).fetchChannelMembers(widget.channelId).catchError((_) => <ChatV2Member>[]),
      );
    });
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;

    if (_scrollController.position.pixels >= _scrollController.position.maxScrollExtent - 200) {
      final notifier = ref.read(chatV2MessagesProvider(widget.channelId).notifier);
      if (!notifier.isLoadingMore) {
        notifier.loadMore();
      }
    }

    final showBtn = _scrollController.position.pixels > 300;
    if (_showScrollToBottom != showBtn) {
      setState(() {
        _showScrollToBottom = showBtn;
      });
    }
  }

  @override
  void dispose() {
    _highlightTimer?.cancel();
    _searchDebounceTimer?.cancel();
    _messageKeys.clear();
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    _inputController.dispose();
    _inputFocusNode.dispose();
    _searchFocusNode.dispose();
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _jumpToMessage(String targetId) async {
    if (targetId.isEmpty || targetId == 'quote') {
      if (mounted) {
        ScaffoldMessenger.of(context).hideCurrentSnackBar();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Không tìm thấy thông tin tin nhắn gốc'),
            duration: Duration(seconds: 1),
          ),
        );
      }
      return;
    }

    if (_pendingTargetId != null && _pendingTargetId == targetId) {
      return;
    }

    final messages = ref.read(chatV2MessagesProvider(widget.channelId)).valueOrNull ?? [];
    final targetIndex = messages.indexWhere((m) => m.id == targetId);

    if (targetIndex != -1) {
      _scrollToMessageKey(targetId, targetIndex);
    } else {
      _pendingTargetId = targetId;
      if (mounted) {
        ScaffoldMessenger.of(context).hideCurrentSnackBar();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Tin nhắn gốc đã cũ, đang tải thêm...'),
            duration: Duration(seconds: 1),
          ),
        );
      }

      final found = await ref
          .read(chatV2MessagesProvider(widget.channelId).notifier)
          .ensureMessageLoaded(targetId);

      if (!mounted) return;

      if (found) {
        final updatedMessages = ref.read(chatV2MessagesProvider(widget.channelId)).valueOrNull ?? [];
        final newIndex = updatedMessages.indexWhere((m) => m.id == targetId);
        if (newIndex != -1) {
          _scrollToMessageKey(targetId, newIndex);
        }
      } else {
        ScaffoldMessenger.of(context).hideCurrentSnackBar();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Không tìm thấy tin nhắn gốc trong cuộc trò chuyện'),
            duration: Duration(seconds: 2),
          ),
        );
      }
      _pendingTargetId = null;
    }
  }

  void _scrollToMessageKey(String targetId, int targetIndex, {int attempt = 0}) {
    final key = _messageKeys[targetId];

    if (key?.currentContext != null) {
      // Trường hợp 1: Widget đã có trong view hierarchy -> Cuộn chính xác 100% bằng Scrollable.ensureVisible
      Scrollable.ensureVisible(
        key!.currentContext!,
        alignment: 0.5,
        duration: const Duration(milliseconds: 350),
        curve: Curves.easeInOutCubic,
      );
      _triggerHighlight(targetId);
      return;
    }

    if (_scrollController.hasClients) {
      // Trường hợp 2: Widget nằm ngoài cacheExtent -> Ước lượng offset và lặp tối đa 3 lần cho tin ở xa / nhiều ảnh
      final maxScroll = _scrollController.position.maxScrollExtent;
      final totalMessages =
          ref.read(chatV2MessagesProvider(widget.channelId)).valueOrNull?.length ?? 1;
      final ratio = totalMessages > 1 ? (targetIndex / (totalMessages - 1)) : 0.0;
      final double estimatedOffset;
      if (attempt == 0) {
        estimatedOffset = (targetIndex * 96.0).clamp(0.0, maxScroll);
      } else {
        // Khi lần đầu jump bị hụt (do nhiều ảnh/tin dài), nội suy theo tỉ lệ toàn danh sách
        estimatedOffset = (ratio * maxScroll).clamp(0.0, maxScroll);
      }
      _scrollController.jumpTo(estimatedOffset);

      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final postKey = _messageKeys[targetId];
        if (postKey?.currentContext != null) {
          Scrollable.ensureVisible(
            postKey!.currentContext!,
            alignment: 0.5,
            duration: const Duration(milliseconds: 250),
            curve: Curves.easeInOutCubic,
          );
          _triggerHighlight(targetId);
        } else if (attempt < 2) {
          _scrollToMessageKey(targetId, targetIndex, attempt: attempt + 1);
        } else {
          _triggerHighlight(targetId);
        }
      });
      return;
    }

    _triggerHighlight(targetId);
  }

  void _triggerHighlight(String targetId) {
    setState(() {
      _highlightedMessageId = targetId;
    });
    _highlightTimer?.cancel();
    _highlightTimer = Timer(const Duration(milliseconds: 1500), () {
      if (mounted) {
        setState(() {
          _highlightedMessageId = null;
        });
      }
    });
  }

  void _scrollToBottom() {
    if (_scrollController.hasClients) {
      _scrollController.animateTo(
        0.0,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOutCubic,
      );
    }
  }

  void _closeSearch() {
    _searchDebounceTimer?.cancel();
    _searchRequestSeq++;
    _searchController.clear();
    _searchFocusNode.unfocus();
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _isSearching = false;
      _matchedMessageIds = [];
      _currentMatchIndex = 0;
      _isSearchingRemote = false;
    });
  }

  void _onSearchQueryChanged(String query, List<ChatV2Message> messages) {
    final clean = query.trim();
    _searchDebounceTimer?.cancel();
    final seq = ++_searchRequestSeq;

    if (clean.isEmpty) {
      setState(() {
        _matchedMessageIds = [];
        _currentMatchIndex = 0;
        _isSearchingRemote = false;
      });
      return;
    }

    _searchDebounceTimer = Timer(const Duration(milliseconds: 200), () async {
      if (!mounted || seq != _searchRequestSeq) return;

      // 1. Tìm nhanh trong danh sách tin nhắn đã nạp vào RAM (hỗ trợ tiếng Việt không dấu + tên file đính kèm)
      final latestMessages =
          ref.read(chatV2MessagesProvider(widget.channelId)).valueOrNull ?? messages;
      final localMatchedIds = <String>[];
      for (final msg in latestMessages) {
        final cleanedContent = ChatV2Message.cleanHtml(msg.content);
        final text = cleanedContent.isNotEmpty
            ? cleanedContent
            : ChatV2Message.cleanHtml(msg.rawBody ?? '');
        final contentMatches = containsVietnameseQuery(text, clean);
        final attachmentMatches = !contentMatches &&
            msg.attachments.any((a) => containsVietnameseQuery(a.name, clean));
        if (contentMatches || attachmentMatches) {
          localMatchedIds.add(msg.id);
        }
      }

      final shouldSearchServer = clean.length >= 2;
      setState(() {
        _matchedMessageIds = localMatchedIds;
        _currentMatchIndex = 0;
        _isSearchingRemote = shouldSearchServer;
      });

      if (localMatchedIds.isNotEmpty) {
        _jumpToMessage(localMatchedIds[0]);
      }

      // 2. Tìm mở rộng trên Server để không bỏ sót tin nhắn cũ ngoài RAM
      if (!shouldSearchServer) return;
      try {
        final currentUser = ref.read(authControllerProvider).valueOrNull;
        final meta = currentUser?.userMetadata;
        final partnerId = meta?['partner_id']?.toString() ??
            meta?['partner']?['id']?.toString();
        final remoteMsgs = await ref.read(chatV2RepositoryProvider).getMessages(
              widget.channelId,
              currentPartnerId: partnerId,
              currentUserId: currentUser?.id,
              limit: 50,
              search: clean,
            );

        if (!mounted || seq != _searchRequestSeq) return;

        final mergedSet = <String>{...localMatchedIds};
        for (final rm in remoteMsgs) {
          // Lọc phòng thủ client-side để tương thích ngược với server chưa hỗ trợ ?search=
          final rmCleaned = ChatV2Message.cleanHtml(rm.content);
          final rmText = rmCleaned.isNotEmpty
              ? rmCleaned
              : ChatV2Message.cleanHtml(rm.rawBody ?? '');
          final rmMatches = containsVietnameseQuery(rmText, clean) ||
              rm.attachments.any((a) => containsVietnameseQuery(a.name, clean));
          if (rmMatches) {
            mergedSet.add(rm.id);
          }
        }

        // Sắp xếp theo ID giảm dần (mới nhất ở index 0 -> cũ nhất ở cuối, khớp với ListView reverse: true)
        final mergedIds = mergedSet.toList()
          ..sort((a, b) {
            final ai = int.tryParse(a) ?? 0;
            final bi = int.tryParse(b) ?? 0;
            return bi.compareTo(ai);
          });

        final hadLocal = localMatchedIds.isNotEmpty;
        final currentId = (_matchedMessageIds.isNotEmpty &&
                _currentMatchIndex < _matchedMessageIds.length)
            ? _matchedMessageIds[_currentMatchIndex]
            : null;
        final preservedIdx =
            currentId != null ? mergedIds.indexOf(currentId) : -1;

        setState(() {
          _matchedMessageIds = mergedIds;
          _currentMatchIndex = preservedIdx >= 0 ? preservedIdx : 0;
          _isSearchingRemote = false;
        });

        if (!hadLocal && mergedIds.isNotEmpty) {
          _jumpToMessage(mergedIds[0]);
        }
      } catch (_) {
        if (!mounted || seq != _searchRequestSeq) return;
        setState(() => _isSearchingRemote = false);
      }
    });
  }

  /// Đi LÊN (tin nhắn cũ hơn trong ListView reverse: true -> tăng index)
  void _olderSearchResult() {
    if (_matchedMessageIds.isEmpty) return;
    _searchFocusNode.unfocus();
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _currentMatchIndex = (_currentMatchIndex + 1) % _matchedMessageIds.length;
    });
    _jumpToMessage(_matchedMessageIds[_currentMatchIndex]);
  }

  /// Đi XUỐNG (tin nhắn mới hơn trong ListView reverse: true -> giảm index)
  void _newerSearchResult() {
    if (_matchedMessageIds.isEmpty) return;
    _searchFocusNode.unfocus();
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _currentMatchIndex =
          (_currentMatchIndex - 1 + _matchedMessageIds.length) %
              _matchedMessageIds.length;
    });
    _jumpToMessage(_matchedMessageIds[_currentMatchIndex]);
  }

  PreferredSizeWidget _buildSearchAppBar(
    BuildContext context,
    List<ChatV2Message> messages,
    bool isDark,
  ) {
    final textColor = isDark ? Colors.white : const Color(0xFF0F172A);
    final totalMatches = _matchedMessageIds.length;
    final currentIndex = totalMatches > 0 ? _currentMatchIndex + 1 : 0;

    return AppBar(
      elevation: 0,
      scrolledUnderElevation: 0,
      backgroundColor: isDark ? const Color(0xFF1E293B) : Colors.white,
      foregroundColor: textColor,
      iconTheme: IconThemeData(color: textColor),
      actionsIconTheme: IconThemeData(color: textColor),
      leading: IconButton(
        icon: const Icon(LucideIcons.arrowLeft, size: 22),
        color: textColor,
        onPressed: _closeSearch,
        tooltip: 'Đóng tìm kiếm',
      ),
      titleSpacing: 0,
      title: Container(
        height: 38,
        decoration: BoxDecoration(
          color: isDark ? const Color(0xFF334155) : const Color(0xFFF1F5F9),
          borderRadius: BorderRadius.circular(19),
          border: Border.all(
            color: isDark ? Colors.white12 : const Color(0xFFE2E8F0),
            width: 0.8,
          ),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 10),
        child: Row(
          children: [
            Icon(
              LucideIcons.search,
              size: 16,
              color: isDark ? Colors.white60 : const Color(0xFF64748B),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: TextField(
                controller: _searchController,
                focusNode: _searchFocusNode,
                autofocus: true,
                onTapOutside: (_) {
                  _searchFocusNode.unfocus();
                  FocusManager.instance.primaryFocus?.unfocus();
                },
                style: TextStyle(fontSize: 14, color: textColor),
                cursorColor: ChatV2Colors.accent(isDark),
                textAlignVertical: TextAlignVertical.center,
                textInputAction: TextInputAction.search,
                decoration: InputDecoration(
                  hintText: 'Tìm kiếm tin nhắn...',
                  hintStyle: TextStyle(
                    color: isDark ? Colors.white54 : const Color(0xFF94A3B8),
                    fontSize: 13.5,
                  ),
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  errorBorder: InputBorder.none,
                  disabledBorder: InputBorder.none,
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(vertical: 8),
                  filled: false,
                ),
                onSubmitted: (_) {
                  _searchFocusNode.unfocus();
                  FocusManager.instance.primaryFocus?.unfocus();
                  if (_matchedMessageIds.isNotEmpty) {
                    _olderSearchResult();
                  }
                },
                onChanged: (val) => _onSearchQueryChanged(val, messages),
              ),
            ),
            if (_isSearchingRemote)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: ChatV2Colors.accent(isDark),
                  ),
                ),
              )
            else if (_searchController.text.isNotEmpty)
              IconButton(
                constraints: const BoxConstraints(
                  minWidth: ChatV2Spacing.minTouchTarget,
                  minHeight: ChatV2Spacing.minTouchTarget,
                ),
                padding: EdgeInsets.zero,
                tooltip: 'Xóa từ khóa',
                onPressed: () {
                  _searchController.clear();
                  _onSearchQueryChanged('', messages);
                },
                icon: Icon(
                  LucideIcons.x,
                  size: 16,
                  color: ChatV2Colors.textMuted(isDark),
                ),
              ),
          ],
        ),
      ),
      actions: [
        if (totalMatches > 0)
          Center(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              margin: const EdgeInsets.symmetric(horizontal: 2),
              decoration: BoxDecoration(
                color: ChatV2Colors.accent(isDark).withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                '$currentIndex / $totalMatches',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  fontFeatures: const [FontFeature.tabularFigures()],
                  color: ChatV2Colors.accent(isDark),
                ),
              ),
            ),
          )
        else if (_searchController.text.trim().isNotEmpty && !_isSearchingRemote)
          Center(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
              margin: const EdgeInsets.symmetric(horizontal: 2),
              decoration: BoxDecoration(
                color: ChatV2Colors.surfaceSubtle(isDark),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                '0/0',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  fontFeatures: const [FontFeature.tabularFigures()],
                  color: ChatV2Colors.textMuted(isDark),
                ),
              ),
            ),
          ),
        IconButton(
          visualDensity: VisualDensity.compact,
          constraints: const BoxConstraints(
            minWidth: ChatV2Spacing.minTouchTarget,
            minHeight: ChatV2Spacing.minTouchTarget,
          ),
          padding: const EdgeInsets.all(4),
          icon: const Icon(LucideIcons.chevronUp, size: 20),
          color: totalMatches > 0
              ? textColor
              : (isDark ? Colors.white24 : const Color(0xFFCBD5E1)),
          onPressed: totalMatches > 0 ? _olderSearchResult : null,
          tooltip: 'Kết quả cũ hơn',
        ),
        IconButton(
          visualDensity: VisualDensity.compact,
          constraints: const BoxConstraints(
            minWidth: ChatV2Spacing.minTouchTarget,
            minHeight: ChatV2Spacing.minTouchTarget,
          ),
          padding: const EdgeInsets.all(4),
          icon: const Icon(LucideIcons.chevronDown, size: 20),
          color: totalMatches > 0
              ? textColor
              : (isDark ? Colors.white24 : const Color(0xFFCBD5E1)),
          onPressed: totalMatches > 0 ? _newerSearchResult : null,
          tooltip: 'Kết quả mới hơn',
        ),
        const SizedBox(width: 4),
      ],
      bottom: PreferredSize(
        preferredSize: const Size.fromHeight(1),
        child: Container(
          height: 1,
          color: ChatV2Colors.border(isDark),
        ),
      ),
    );
  }

  Widget _buildPinnedMessageBar(
    BuildContext context,
    WidgetRef ref,
    ChatV2Message message,
    bool isDark,
  ) {
    final accentColor = ChatV2Colors.accent(isDark);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: ChatV2Spacing.sm),
      decoration: BoxDecoration(
        color: ChatV2Colors.surface(isDark),
        border: Border(
          bottom: BorderSide(
            color: ChatV2Colors.border(isDark),
            width: 1,
          ),
          left: BorderSide(
            color: accentColor,
            width: 3.5,
          ),
        ),
      ),
      child: Row(
        children: [
          Icon(
            LucideIcons.pin,
            size: 16,
            color: accentColor,
          ),
          const SizedBox(width: ChatV2Spacing.sm),
          Expanded(
            child: InkWell(
              onTap: () => _jumpToMessage(message.id),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'Tin nhắn đã ghim: ${message.authorName}',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: accentColor,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    message.content.isNotEmpty
                        ? message.content
                        : (message.attachments.isNotEmpty ? '[Đính kèm]' : '...'),
                    style: TextStyle(
                      fontSize: 13,
                      color: ChatV2Colors.textSecondary(isDark),
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
          ),
          IconButton(
            icon: const Icon(LucideIcons.pinOff, size: 16),
            color: ChatV2Colors.textMuted(isDark),
            tooltip: 'Bỏ ghim',
            onPressed: () async {
              final messenger = ScaffoldMessenger.of(context);
              try {
                await ref.read(chatV2MessagesProvider(widget.channelId).notifier).togglePinMessage(message.id);
                if (mounted) {
                  messenger.showSnackBar(
                    const SnackBar(
                      content: Text('Đã bỏ ghim tin nhắn'),
                      duration: Duration(seconds: 2),
                    ),
                  );
                }
              } catch (e) {
                if (mounted) {
                  messenger.showSnackBar(
                    SnackBar(
                      content: Text('Lỗi bỏ ghim tin nhắn: $e'),
                      backgroundColor: Colors.redAccent,
                    ),
                  );
                }
              }
            },
          ),
        ],
      ),
    );
  }

  Future<void> _handleSendMessage(
    String text, {
    List<int>? partnerIds,
    List<Map<String, dynamic>>? mentionedPartners,
  }) async {
    if (text.trim().isEmpty) return;

    final replying = _replyingTo;
    final replyingRawBody = replying?.content.isNotEmpty == true
        ? replying!.content
        : (replying?.attachments.isNotEmpty == true ? replying!.attachments.first.name : null);
    final replyingBody = ChatV2Message.formatReplyPreviewBody(replyingRawBody);
    final hasValidReply = replying != null && replyingBody.isNotEmpty && replyingBody != '...';
    final replyingId = hasValidReply ? replying.id : null;
    final replyingAuthor = hasValidReply ? replying.authorName : null;
    final replyBodyToSend = hasValidReply ? replyingBody : null;

    final editing = _editingMsg;
    setState(() {
      _replyingTo = null;
      _editingMsg = null;
    });

    _scrollToBottom();

    try {
      if (editing != null) {
        await ref
            .read(chatV2MessagesProvider(widget.channelId).notifier)
            .editMessage(editing.id, text);
      } else {
        unawaited(
          ref
              .read(chatV2MessagesProvider(widget.channelId).notifier)
              .sendMessage(
                text,
                partnerIds: partnerIds,
                mentionedPartners: mentionedPartners,
                parentId: replyingId,
                parentBody: replyBodyToSend,
                parentAuthorName: replyingAuthor,
              )
              .catchError((e, st) {
                debugPrint('❌ [CHAT DETAIL SCREEN] sendMessage error: $e');
              }),
        );
      }

      WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToBottom());
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Lỗi gửi tin nhắn: $e'),
            backgroundColor: Colors.redAccent,
          ),
        );
      }
    }
  }

  Future<void> _handleSendImage({
    required Uint8List bytes,
    required String filename,
    String? filePath,
    int? fileSize,
    String? mimetype,
    String? caption,
  }) async {
    WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToBottom());
    try {
      await ref
          .read(chatV2MessagesProvider(widget.channelId).notifier)
          .sendImage(
            filename: filename,
            bytes: bytes,
            filePath: filePath,
            fileSize: fileSize,
            mimetype: mimetype,
            caption: caption,
          );

      WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToBottom());
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Lỗi gửi hình ảnh: $e'),
            backgroundColor: Colors.redAccent,
          ),
        );
      }
    }
  }

  Future<void> _handleSendBatchImages({
    required List<({String filename, Uint8List bytes, String? mimetype})> files,
    String? caption,
  }) async {
    WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToBottom());
    try {
      await ref
          .read(chatV2MessagesProvider(widget.channelId).notifier)
          .sendBatchImages(
            files: files,
            caption: caption,
          );

      WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToBottom());
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Lỗi gửi ảnh: $e'),
            backgroundColor: Colors.redAccent,
          ),
        );
      }
    }
  }

  Future<void> _handleSendFile({
    required Uint8List bytes,
    required String filename,
    String? filePath,
    int? fileSize,
    String? mimetype,
    String? caption,
  }) async {
    WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToBottom());
    try {
      await ref
          .read(chatV2MessagesProvider(widget.channelId).notifier)
          .sendFile(
            filename: filename,
            bytes: bytes,
            filePath: filePath,
            fileSize: fileSize,
            mimetype: mimetype,
            caption: caption,
          );

      WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToBottom());
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Lỗi gửi tệp tin: $e'),
            backgroundColor: Colors.redAccent,
          ),
        );
      }
    }
  }

  void _handleMentionTap(String mentionText) {
    HapticFeedback.lightImpact();
    final cleanName = mentionText.replaceFirst('@', '').trim();
    if (cleanName.isEmpty) return;

    final currentChannel = ref
        .read(chatV2ChannelsProvider)
        .valueOrNull
        ?.firstWhereOrNull((c) => c.id == widget.channelId);
    final members = currentChannel?.members ?? const [];
    final matchedMember = members.firstWhereOrNull(
      (m) => m.name.trim().toLowerCase() == cleanName.toLowerCase(),
    );

    if (matchedMember != null) {
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Row(
            children: [
              const Icon(LucideIcons.user, color: Colors.white, size: 16),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Thành viên: ${matchedMember.name}${matchedMember.email != null && matchedMember.email!.isNotEmpty ? ' (${matchedMember.email})' : ''}',
                  style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          backgroundColor: const Color(0xFF0077CD),
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 2),
        ),
      );
    } else {
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Đã nhắc đến: @$cleanName'),
          backgroundColor: const Color(0xFF0077CD),
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 2),
        ),
      );
    }
  }

  void _handleChannelImageTap(
    ChatV2Attachment targetAtt,
    String heroTag,
    List<ChatV2Message> messages, [
    int initialIndex = -1,
    List<ChatV2Attachment>? messageImages,
    String? messageId,
  ]) {
    // Thu thập tất cả ảnh trong các tin nhắn hiện có của phòng chat theo thứ tự thời gian (cũ -> mới)
    final channelImages = <ChatV2Attachment>[];
    for (int i = messages.length - 1; i >= 0; i--) {
      final msg = messages[i];
      for (final a in msg.attachments) {
        if (a.isImage) {
          final existingBytes = a.bytes ??
              (a.id.isNotEmpty ? ChatV2AttachmentImage.imageCache[a.id] : null) ??
              (msg.id.isNotEmpty ? ChatV2AttachmentImage.imageCache[msg.id] : null) ??
              LocalAttachmentCache.get(a.id.isNotEmpty ? a.id : null);
          final resolved = a.copyWith(
            bytes: existingBytes != null && (a.bytes == null || a.bytes!.isEmpty) ? existingBytes : a.bytes,
            messageId: a.messageId ?? msg.id,
          );
          final alreadyAdded = channelImages.any((x) {
            if (x.id.isNotEmpty && resolved.id.isNotEmpty) {
              return x.id == resolved.id;
            }
            if (x.url != null && resolved.url != null && x.url!.isNotEmpty) {
              return x.url == resolved.url;
            }
            return identical(x, resolved);
          });
          if (!alreadyAdded) {
            channelImages.add(resolved);
          }
        }
      }
      if (msg.attachments.isEmpty && msg.isImageFilename) {
        final cleanName = msg.content.trim();
        final memoryBytes = (msg.id.isNotEmpty ? ChatV2AttachmentImage.imageCache[msg.id] : null) ??
            LocalAttachmentCache.get(null, altKey: cleanName);
        final histAtt = ChatV2Attachment(
          id: msg.id,
          name: cleanName,
          url: '',
          bytes: memoryBytes,
          mimetype: 'image/jpeg',
          messageId: msg.id,
        );
        if (!channelImages.any((x) => x.id.isNotEmpty && x.id == histAtt.id)) {
          channelImages.add(histAtt);
        }
      }
    }

    // Định vị ảnh mục tiêu: ƯU TIÊN ID ĐÍCH DANH -> URL -> Bytes -> messageId -> tuyệt đối không match lỏng lẻo x.name == targetAtt.name
    var targetIndex = -1;
    if (targetAtt.id.isNotEmpty && targetAtt.id != '0') {
      targetIndex = channelImages.indexWhere((x) => x.id.isNotEmpty && x.id == targetAtt.id);
    }
    if (targetIndex < 0 && targetAtt.url != null && targetAtt.url!.isNotEmpty) {
      targetIndex = channelImages.indexWhere((x) => x.url != null && x.url == targetAtt.url);
    }
    if (targetIndex < 0 && targetAtt.bytes != null && targetAtt.bytes!.isNotEmpty) {
      targetIndex = channelImages.indexWhere((x) => x.bytes != null && (identical(x.bytes, targetAtt.bytes) || x.bytes == targetAtt.bytes));
    }
    if (targetIndex < 0 && messageId != null && messageId.isNotEmpty) {
      targetIndex = channelImages.indexWhere((x) => x.id == messageId || x.messageId == messageId);
    }
    if (targetIndex < 0) {
      targetIndex = channelImages.indexWhere((x) => identical(x, targetAtt));
    }

    final resolvedTargetAtt = targetAtt.copyWith(
      messageId: targetAtt.messageId ?? messageId,
    );

    if (targetIndex < 0) {
      channelImages.add(resolvedTargetAtt);
      targetIndex = channelImages.length - 1;
    }

    final fullUrl = resolvedTargetAtt.resolveFullUrl(odooApiClient.absoluteUrl(''));
    Navigator.of(context).push<String?>(
      ChatV2ImageViewerScreen.route(
        images: channelImages,
        initialIndex: targetIndex,
        imageUrl: fullUrl,
        title: '',
        bytes: resolvedTargetAtt.bytes,
        attachmentId: resolvedTargetAtt.id.isNotEmpty ? resolvedTargetAtt.id : null,
        heroTag: heroTag,
        messageId: resolvedTargetAtt.messageId ?? messageId,
      ),
    ).then((targetMsgId) {
      if (targetMsgId != null && targetMsgId.isNotEmpty && mounted) {
        _jumpToMessage(targetMsgId);
      }
    });
  }

  bool _isSameDay(DateTime? d1, DateTime? d2) {
    if (d1 == null || d2 == null) return false;
    return d1.year == d2.year && d1.month == d2.month && d1.day == d2.day;
  }

  String _formatDateHeader(DateTime date) {
    final now = DateTime.now();
    if (date.year == now.year && date.month == now.month && date.day == now.day) {
      return 'Hôm nay';
    }
    final yesterday = now.subtract(const Duration(days: 1));
    if (date.year == yesterday.year &&
        date.month == yesterday.month &&
        date.day == yesterday.day) {
      return 'Hôm qua';
    }
    return DateFormat('dd/MM/yyyy').format(date);
  }

  Widget _buildDateSeparator(DateTime date, bool isDark) {
    return Center(
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 12),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        decoration: BoxDecoration(
          color: isDark
              ? Colors.white.withValues(alpha: 0.08)
              : const Color(0xFFE2E8F0).withValues(alpha: 0.7),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Text(
          _formatDateHeader(date),
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            color: isDark ? Colors.white70 : const Color(0xFF64748B),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final messagesAsync = ref.watch(chatV2MessagesProvider(widget.channelId));
    final isDark = Theme.of(context).brightness == Brightness.dark;

    // Lấy thông tin user hiện tại để hiển thị tên sạch của người đối diện
    final currentUser = ref.watch(authControllerProvider).valueOrNull;
    final isPortal = currentUser?.isPortal == true;
    final currentUserName = (currentUser?.userMetadata['name'] ??
        currentUser?.userMetadata['display_name'] ??
        currentUser?.userMetadata['login'] ??
        '') as String?;
    final currentUserId = currentUser?.id;
    final currentPartnerId = currentUser?.userMetadata['partner_id']?.toString() ??
        currentUser?.userMetadata['partner']?['id']?.toString();
    final meta = currentUser?.userMetadata;
    final currentUserAvatar = meta?['avatar_128_url']?.toString() ??
        meta?['image_128_url']?.toString() ??
        meta?['avatar_url']?.toString() ??
        (currentUser != null ? '/api/v1/mobile/avatar/users/${currentUser.id}' : null);

    // Lấy thông tin kênh từ cache nếu có (chỉ watch duy nhất kênh hiện tại)
    final currentChannel = ref.watch(chatV2ChannelsProvider.select(
      (async) => async.valueOrNull?.where((c) => c.id == widget.channelId).firstOrNull,
    ));
    final isLivechat = currentChannel?.channelType == 'livechat' ||
        (widget.title != null &&
            (widget.title!.toLowerCase().contains('technical support') ||
                widget.title!.toLowerCase().contains('customer care') ||
                widget.title!.toLowerCase().contains('hỗ trợ trực tuyến')));
    final isCskhGroup = !isLivechat &&
        (currentChannel?.isCskhChannel == true ||
            (widget.title != null &&
                (widget.title!.contains('Chăm Sóc Khách Hàng') || widget.title!.contains('[CSKH]'))));
    String displayTitle;
    if (isLivechat) {
      if (currentChannel != null) {
        displayTitle = currentChannel.getCleanName(currentUserName, isPortal: isPortal);
      } else if (widget.title != null && widget.title!.trim().isNotEmpty) {
        displayTitle = ChatV2Channel.cleanChannelName(widget.title!);
      } else {
        displayTitle = 'Hỗ trợ trực tuyến';
      }
    } else if (isCskhGroup) {
      if (isPortal) {
        displayTitle = 'Chăm Sóc Khách Hàng 360';
      } else {
        // Góc nhìn Sales/Kỹ thuật/Nội bộ: Ưu tiên tên của khách hàng Portal
        final cleanCustName = currentChannel?.getCleanName(currentUserName, isPortal: false);
        final partnerName = currentChannel?.directPartnerName;
        if (cleanCustName != null &&
            cleanCustName.isNotEmpty &&
            cleanCustName.toLowerCase() != 'chăm sóc khách hàng 360' &&
            cleanCustName.toLowerCase() != 'cskh') {
          displayTitle = cleanCustName;
        } else if (widget.title != null &&
            widget.title!.trim().isNotEmpty &&
            widget.title!.toLowerCase() != 'chăm sóc khách hàng 360' &&
            widget.title!.toLowerCase() != 'cskh') {
          displayTitle = ChatV2Channel.cleanChannelName(widget.title!);
        } else if (partnerName != null &&
            partnerName.trim().isNotEmpty &&
            partnerName.toLowerCase() != 'chăm sóc khách hàng 360' &&
            partnerName.toLowerCase() != 'cskh') {
          displayTitle = ChatV2Channel.cleanChannelName(partnerName);
        } else {
          displayTitle = 'Khách hàng';
        }
      }
    } else {
      final rawTitle = widget.title ?? currentChannel?.displayName ?? 'Trò chuyện';
      displayTitle = currentChannel != null
          ? currentChannel.getCleanName(currentUserName, isPortal: isPortal)
          : (rawTitle.contains(',')
              ? ChatV2Channel.cleanChannelName(
                  rawTitle
                      .split(',')
                      .map((s) => s.trim())
                      .where((s) =>
                          s.isNotEmpty &&
                          s.toLowerCase() != (currentUserName ?? '').toLowerCase())
                      .firstOrNull ??
                      rawTitle,
                )
              : ChatV2Channel.cleanChannelName(rawTitle));
    }

    final isChannelMuted = (currentChannel != null && currentChannel.isMuted) ||
        ChatV2ChannelLocalCache.isUserMuted(widget.channelId);

    final headerTextColor = isDark ? Colors.white : const Color(0xFF0F172A);
    final messages = messagesAsync.valueOrNull ??
        ChatV2MessageLocalCache.get(widget.channelId) ??
        const [];

    final isActualGroup = currentChannel?.isGroup == true ||
        (currentChannel != null && currentChannel.getActualIsGroup(currentUserName));

    const hasAvatarValue = ChatV2Channel.hasAvatarValue;

    // Fallback các cấp độ an toàn để xác định avatar của đối phương (tuyệt đối không lấy avatar của bản thân):
    String? resolvedAvatarUrl = currentChannel?.avatarUrl;
    if (isLivechat) {
      if (!hasAvatarValue(resolvedAvatarUrl)) {
        resolvedAvatarUrl = widget.initialAvatarUrl;
      }
    } else if (isCskhGroup) {
      if (isPortal) {
        resolvedAvatarUrl = null; // Portal luôn dùng branding/cskh_logo_360.png
      } else {
        // Góc nhìn Sales/Kỹ thuật: Ưu tiên avatar của chính khách hàng Portal
        final partnerAvatar = currentChannel?.directPartnerAvatar;
        if (hasAvatarValue(partnerAvatar)) {
          resolvedAvatarUrl = partnerAvatar;
        } else if (resolvedAvatarUrl != null &&
            (resolvedAvatarUrl.contains('res.company') || resolvedAvatarUrl.contains('field=logo'))) {
          resolvedAvatarUrl = null; // Tránh hiển thị logo công ty thay cho khách hàng
        }
        if (!hasAvatarValue(resolvedAvatarUrl)) {
          final customerMember = currentChannel?.members.firstWhereOrNull((m) =>
              !m.isMe &&
              m.name.toLowerCase() != 'odoobot' &&
              m.name.toLowerCase() != 'bot' &&
              hasAvatarValue(m.avatarUrl));
          if (customerMember != null) {
            resolvedAvatarUrl = customerMember.avatarUrl;
          }
        }
      }
    } else if (currentChannel != null && currentChannel.isAnyZalo) {
      resolvedAvatarUrl = currentChannel.resolveZaloAvatarUrl(
        cleanName: displayTitle,
        currentUserId: currentUserId,
        currentPartnerId: currentPartnerId,
        cachedMessages: messages.map((m) => (
              isMine: m.isMine,
              authorId: m.authorId,
              authorName: m.authorName,
              authorAvatar: m.authorAvatar,
            )),
      );
      if (!hasAvatarValue(resolvedAvatarUrl) &&
          hasAvatarValue(widget.initialAvatarUrl) &&
          !currentChannel.isInternalMemberByIdOrName(id: widget.initialPartnerId)) {
        resolvedAvatarUrl = widget.initialAvatarUrl;
      }
    } else {
      if (!hasAvatarValue(resolvedAvatarUrl)) {
        resolvedAvatarUrl = currentChannel?.directPartnerAvatar;
      }
      if (!hasAvatarValue(resolvedAvatarUrl)) {
        resolvedAvatarUrl = widget.initialAvatarUrl;
      }
      if (!isActualGroup && !hasAvatarValue(resolvedAvatarUrl)) {
        final otherMember = currentChannel?.members.firstWhereOrNull((m) =>
            !m.isMe &&
            (currentUserId == null || m.id != currentUserId) &&
            (currentPartnerId == null || m.id != currentPartnerId) &&
            (currentUserName == null ||
                currentUserName.isEmpty ||
                m.name.trim().toLowerCase() != currentUserName.trim().toLowerCase()) &&
            hasAvatarValue(m.avatarUrl));
        if (otherMember != null) {
          resolvedAvatarUrl = otherMember.avatarUrl;
        }
      }
      if (!isActualGroup && !hasAvatarValue(resolvedAvatarUrl) && messages.isNotEmpty) {
        final otherMsg = messages.firstWhereOrNull((m) {
          if (m.isMine) return false;
          if (currentUserId != null && m.authorId == currentUserId) return false;
          if (currentPartnerId != null && m.authorId == currentPartnerId) return false;
          if (currentUserName != null && currentUserName.isNotEmpty) {
            if (m.authorName.trim().toLowerCase() == currentUserName.trim().toLowerCase()) return false;
          }
          return hasAvatarValue(m.authorAvatar);
        });
        if (otherMsg != null) {
          resolvedAvatarUrl = otherMsg.authorAvatar;
        }
      }
      if (!isActualGroup &&
          !(currentChannel?.isChannel ?? false) &&
          !hasAvatarValue(resolvedAvatarUrl)) {
        final targetPartnerId = int.tryParse(
          (currentChannel?.directPartnerId ??
                  currentChannel?.partnerId ??
                  widget.initialPartnerId ??
                  '')
              .trim(),
        );
        if (targetPartnerId != null && targetPartnerId > 0) {
          resolvedAvatarUrl =
              '/api/v1/mobile/avatar/res.partner/$targetPartnerId?field=avatar_128';
        }
      }
    }
    resolvedAvatarUrl = odooApiClient.resolveAvatarUrl(resolvedAvatarUrl);

    // Fallback an toàn cho channelMembers: nếu đang ở chat 1-1 mà currentChannel.members rỗng,
    // tự động tạo ChatV2Member từ đối tác trực tiếp (partnerId/directPartnerId + displayTitle)
    // để đảm bảo thanh gõ luôn hiện popup mention @tag người đối diện ngay lập tức.
    final effectiveChannelMembers = () {
      final members = currentChannel?.members ?? const <ChatV2Member>[];
      if (members.isNotEmpty) return members;
      if (!isActualGroup) {
        final targetPartnerId = currentChannel?.partnerId ??
            currentChannel?.directPartnerId ??
            widget.initialPartnerId;
        final targetName = (currentChannel?.directPartnerName?.isNotEmpty == true)
            ? currentChannel!.directPartnerName!
            : displayTitle;
        if (targetName.isNotEmpty && targetName != 'Trò chuyện') {
          return [
            ChatV2Member(
              id: targetPartnerId ?? '',
              name: targetName,
              avatarUrl: resolvedAvatarUrl,
              imStatus: currentChannel?.imStatus ?? 'offline',
              isMe: false,
            ),
          ];
        }
      }
      return const <ChatV2Member>[];
    }();

    void ensureRetainedInCache() {
      final latestMsgs = messagesAsync.valueOrNull ?? ChatV2MessageLocalCache.get(widget.channelId);
      final lastMsg = latestMsgs?.isNotEmpty == true ? latestMsgs!.first : null;
      if (lastMsg != null) {
        ChatV2ChannelLocalCache.updateChannelLastMessage(
          widget.channelId,
          lastMessage: lastMsg.content.isNotEmpty ? lastMsg.content : (lastMsg.attachments.isNotEmpty ? '[Đính kèm]' : ''),
          lastMessageDate: lastMsg.createdAt ?? DateTime.now(),
          authorId: lastMsg.authorId,
          authorName: lastMsg.authorName,
          unreadCount: 0,
          addIfMissing: true,
        );
      }
      final chToPin = currentChannel ?? ChatV2ChannelLocalCache.getPinnedDirectChannel(widget.channelId);
      if (chToPin != null) {
        ChatV2ChannelLocalCache.pinDirectChannel(chToPin);
      }
    }

    return PopScope(
      canPop: !_isSearching && context.canPop(),
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        if (_isSearching) {
          _closeSearch();
          return;
        }
        ensureRetainedInCache();
        if (context.canPop()) {
          context.pop();
        } else {
          context.go('/chat');
        }
      },
      child: Scaffold(
      resizeToAvoidBottomInset: true,
      backgroundColor: ChatV2Colors.canvas(isDark),
      appBar: _isSearching
          ? _buildSearchAppBar(context, messages, isDark)
          : AppBar(
              elevation: 0,
              scrolledUnderElevation: 0.5,
              backgroundColor: ChatV2Colors.surface(isDark),
              foregroundColor: headerTextColor,
              iconTheme: IconThemeData(color: headerTextColor),
              actionsIconTheme: IconThemeData(
                color: ChatV2Colors.textSecondary(isDark),
              ),
              bottom: PreferredSize(
                preferredSize: const Size.fromHeight(1),
                child: Container(
                  height: 1,
                  color: ChatV2Colors.border(isDark),
                ),
              ),
              leading: IconButton(
                icon: Icon(
                  LucideIcons.chevronLeft,
                  size: 24,
                  color: headerTextColor,
                ),
                onPressed: () {
                  ensureRetainedInCache();
                  if (context.canPop()) {
                    context.pop();
                  } else {
                    context.go('/chat');
                  }
                },
                tooltip: 'Quay lại',
              ),
              actions: [
                IconButton(
                  icon: const Icon(LucideIcons.search, size: 21),
                  color: isDark ? Colors.white70 : const Color(0xFF475569),
                  tooltip: 'Tìm kiếm tin nhắn',
                  onPressed: () {
                    setState(() {
                      _isSearching = true;
                    });
                  },
                ),
                IconButton(
                  icon: const Icon(LucideIcons.images, size: 21),
                  color: isDark ? Colors.white70 : const Color(0xFF475569),
                  tooltip: 'Ảnh, file, link đã gửi',
                  onPressed: () => _openMediaHub(displayTitle, messages),
                ),
                const SizedBox(width: 4),
              ],
        titleSpacing: 0,
        title: InkWell(
          onTap: () => _handleHeaderTap(context, currentChannel, isDark),
          borderRadius: BorderRadius.circular(12),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 4),
            child: Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: (isCskhGroup && isPortal)
                        ? Colors.white
                        : ChatV2Colors.accentSolid,
                    shape: BoxShape.circle,
                  ),
                  alignment: Alignment.center,
                  child: ClipOval(
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        if (isCskhGroup && isPortal)
                          Image.asset(
                            'branding/cskh_logo_360.png',
                            width: 40,
                            height: 40,
                            fit: BoxFit.cover,
                          )
                        else if (currentChannel?.isChannel == true)
                          const Center(
                            child: Icon(
                              LucideIcons.hash,
                              size: 20,
                              color: Colors.white,
                            ),
                          )
                        else if (isActualGroup)
                          const Center(
                            child: Icon(
                              LucideIcons.users,
                              size: 18,
                              color: Colors.white,
                            ),
                          )
                        else
                          Center(
                            child: Text(
                              displayTitle.isNotEmpty
                                  ? displayTitle[0].toUpperCase()
                                  : 'C',
                              style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.bold,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        if (resolvedAvatarUrl != null && resolvedAvatarUrl.isNotEmpty)
                          Image.network(
                            resolvedAvatarUrl,
                            width: 40,
                            height: 40,
                            fit: BoxFit.cover,
                            cacheWidth: (40 * MediaQuery.devicePixelRatioOf(context)).round(),
                            cacheHeight: (40 * MediaQuery.devicePixelRatioOf(context)).round(),
                            gaplessPlayback: true,
                            headers: odooApiClient.headersForUrl(resolvedAvatarUrl),
                            frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
                              if (wasSynchronouslyLoaded || frame != null) {
                                return ColoredBox(
                                  color: isDark ? const Color(0xFF1E293B) : Colors.white,
                                  child: SizedBox.expand(child: child),
                                );
                              }
                              return const SizedBox.shrink();
                            },
                            errorBuilder: (context, error, stackTrace) =>
                                (isCskhGroup && isPortal)
                                    ? Image.asset(
                                        'branding/cskh_logo_360.png',
                                        width: 40,
                                        height: 40,
                                        fit: BoxFit.cover,
                                      )
                                    : const SizedBox.shrink(),
                          ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(
                            child: Text(
                              displayTitle,
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                                color: isDark ? Colors.white : const Color(0xFF0F172A),
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (isCskhGroup && !isPortal) ...[
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                              decoration: BoxDecoration(
                                color: const Color(0xFF0077CD).withValues(alpha: 0.12),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: const Text(
                                'CSKH',
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w700,
                                  color: Color(0xFF0077CD),
                                ),
                              ),
                            ),
                          ],
                          if (isChannelMuted) ...[
                            const SizedBox(width: 6),
                            Icon(
                              LucideIcons.bellOff,
                              size: 15,
                              color: isDark ? Colors.white54 : const Color(0xFF94A3B8),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 2),
                      Consumer(
                        builder: (context, ref, _) {
                          if (isLivechat) {
                            return Row(
                              children: [
                                const Icon(
                                  LucideIcons.headphones,
                                  size: 13,
                                  color: Color(0xFF0077CD),
                                ),
                                const SizedBox(width: 4),
                                Flexible(
                                  child: Text(
                                    isPortal
                                        ? 'Hỗ trợ trực tuyến • 360 CORP'
                                        : 'Khách hàng • Livechat',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w500,
                                      color: isDark ? Colors.white60 : const Color(0xFF64748B),
                                    ),
                                  ),
                                ),
                              ],
                            );
                          }

                          if (isCskhGroup) {
                            return Row(
                              children: [
                                const Icon(
                                  LucideIcons.headphones,
                                  size: 13,
                                  color: Color(0xFF0077CD),
                                ),
                                const SizedBox(width: 4),
                                Flexible(
                                  child: Text(
                                    isPortal
                                        ? '360 CORP • Hỗ trợ chính thức'
                                        : 'Khách hàng Portal • Kênh CSKH',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w500,
                                      color: isDark ? Colors.white60 : const Color(0xFF64748B),
                                    ),
                                  ),
                                ),
                              ],
                            );
                          }

                          if (currentChannel != null &&
                              (currentChannel.isZaloOA || currentChannel.isZaloPersonal)) {
                            return Row(
                              children: [
                                const Icon(
                                  LucideIcons.messageCircle,
                                  size: 13,
                                  color: Color(0xFF0068FF),
                                ),
                                const SizedBox(width: 4),
                                Flexible(
                                  child: Text(
                                    currentChannel.isZaloPersonal
                                        ? 'Zalo • Khách hàng'
                                        : 'Zalo OA • Khách hàng',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w500,
                                      color: isDark ? Colors.white60 : const Color(0xFF64748B),
                                    ),
                                  ),
                                ),
                              ],
                            );
                          }

                          if (currentChannel != null && currentChannel.isChannel) {
                            final count = (currentChannel.memberCount > 0)
                                ? currentChannel.memberCount
                                : (currentChannel.members.isNotEmpty)
                                    ? currentChannel.members.length
                                    : (currentChannel.memberNames.isNotEmpty)
                                        ? currentChannel.memberNames.length
                                        : 2;
                            return Row(
                              children: [
                                const Icon(
                                  LucideIcons.hash,
                                  size: 13,
                                  color: Color(0xFF0284C7),
                                ),
                                const SizedBox(width: 4),
                                Flexible(
                                  child: Text(
                                    'Kênh thảo luận • $count thành viên',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w500,
                                      color: isDark ? Colors.white60 : const Color(0xFF64748B),
                                    ),
                                  ),
                                ),
                              ],
                            );
                          }

                          final isActualGroup = currentChannel?.isGroup == true ||
                              (currentChannel != null &&
                                  currentChannel.getActualIsGroup(currentUserName));

                          if (isActualGroup) {
                            final count = (currentChannel?.memberCount ?? 0) > 0
                                ? currentChannel!.memberCount
                                : (currentChannel?.members.length ?? 0) > 0
                                    ? currentChannel!.members.length
                                    : (currentChannel?.memberNames.length ?? 0) > 0
                                        ? currentChannel!.memberNames.length
                                        : 2;
                            return Row(
                              children: [
                                Icon(
                                  LucideIcons.users,
                                  size: 13,
                                  color: isDark ? Colors.white60 : const Color(0xFF64748B),
                                ),
                                const SizedBox(width: 4),
                                Flexible(
                                  child: Text(
                                    '$count thành viên',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w500,
                                      color: isDark ? Colors.white60 : const Color(0xFF64748B),
                                    ),
                                  ),
                                ),
                              ],
                            );
                          }

                          final partnerId = currentChannel?.partnerId ??
                              currentChannel?.directPartnerId ??
                              widget.initialPartnerId;
                          final liveImStatus = partnerId != null
                              ? ref.watch(chatV2PresenceProvider.select((m) => m[partnerId]))
                              : null;
                          String imStatus = liveImStatus ??
                              (currentChannel?.directPartnerStatus ??
                                  currentChannel?.imStatus ??
                                  'offline');

                          // Fallback: Kiểm tra trong danh sách thành viên của kênh nếu imStatus vẫn là offline
                          if (imStatus == 'offline' && currentChannel != null && currentChannel.members.isNotEmpty) {
                            final otherMember = currentChannel.members.firstWhereOrNull((m) => !m.isMe);
                            if (otherMember != null && otherMember.imStatus.isNotEmpty && otherMember.imStatus != 'offline') {
                              imStatus = otherMember.imStatus;
                            }
                          }

                          final Color statusColor;
                          final String statusLabel;

                          if (imStatus == 'online') {
                            statusColor = const Color(0xFF22C55E);
                            statusLabel = 'Đang trực tuyến';
                          } else if (imStatus == 'away' || imStatus == 'idle') {
                            statusColor = const Color(0xFFF59E0B);
                            statusLabel = 'Tạm vắng';
                          } else {
                            statusColor = isDark ? const Color(0xFF64748B) : const Color(0xFF94A3B8);
                            statusLabel = 'Ngoại tuyến';
                          }

                          return Row(
                            children: [
                              Container(
                                width: 7,
                                height: 7,
                                decoration: BoxDecoration(
                                  color: statusColor,
                                  shape: BoxShape.circle,
                                ),
                              ),
                              const SizedBox(width: 5),
                              Text(
                                statusLabel,
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w500,
                                  color: imStatus == 'online'
                                      ? const Color(0xFF22C55E)
                                      : (isDark ? Colors.white60 : const Color(0xFF64748B)),
                                ),
                              ),
                            ],
                          );
                        },
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      body: Container(
        color: ChatV2Colors.canvas(isDark),
        child: Stack(
          children: [
            SafeArea(
              bottom: false,
              child: Column(
                children: [
                  Builder(
                    builder: (context) {
                      final syncStatus = ref.watch(chatV2SyncStatusProvider);
                      return ChatV2SyncStatusBanner(
                        status: syncStatus,
                        isDark: isDark,
                        margin: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                        onRetry: () {
                          ref.read(chatV2ChannelsProvider.notifier).resumeRefresh();
                          ref.invalidate(chatV2MessagesProvider(widget.channelId));
                        },
                      );
                    },
                  ),
                  () {
                    final pinnedList = ref.watch(chatV2PinnedMessagesProvider(widget.channelId)).valueOrNull;
                    final pinnedMsg = (pinnedList != null && pinnedList.isNotEmpty)
                        ? pinnedList.first
                        : messages.firstWhereOrNull((m) => m.isPinned);
                    if (pinnedMsg != null && !_isSearching) {
                      return _buildPinnedMessageBar(context, ref, pinnedMsg, isDark);
                    }
                    return const SizedBox.shrink();
                  }(),
                  Expanded(
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 760),
                        child: messagesAsync.when(
                          skipLoadingOnReload: true,
                          data: (messages) {
                            final hasAccessDenied = ref.watch(chatV2ChannelAccessDeniedProvider(widget.channelId));
                            if (hasAccessDenied) {
                              return Center(
                                child: Padding(
                                  padding: const EdgeInsets.all(24),
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Container(
                                        width: 68,
                                        height: 68,
                                        decoration: BoxDecoration(
                                          color: Colors.amber.withValues(alpha: 0.15),
                                          shape: BoxShape.circle,
                                        ),
                                        child: const Icon(
                                          LucideIcons.shieldAlert,
                                          color: Colors.amber,
                                          size: 32,
                                        ),
                                      ),
                                      const SizedBox(height: 16),
                                      Text(
                                        'Không có quyền truy cập',
                                        style: TextStyle(
                                          fontSize: 16,
                                          fontWeight: FontWeight.w700,
                                          color: isDark ? Colors.white : const Color(0xFF0F172A),
                                        ),
                                      ),
                                      const SizedBox(height: 8),
                                      Padding(
                                        padding: const EdgeInsets.symmetric(horizontal: 24),
                                        child: Text(
                                          'Bạn chưa là thành viên hoặc không có quyền xem tin nhắn trong cuộc trò chuyện này. Vui lòng liên hệ quản trị viên nhóm để được thêm vào.',
                                          style: TextStyle(
                                            fontSize: 13,
                                            color: isDark ? Colors.white60 : const Color(0xFF64748B),
                                            height: 1.4,
                                          ),
                                          textAlign: TextAlign.center,
                                        ),
                                      ),
                                      const SizedBox(height: 20),
                                      ElevatedButton.icon(
                                        style: ElevatedButton.styleFrom(
                                          backgroundColor: isDark ? const Color(0xFF1E293B) : Colors.white,
                                          foregroundColor: isDark ? Colors.white : Colors.black87,
                                          elevation: 1,
                                          shape: RoundedRectangleBorder(
                                            borderRadius: BorderRadius.circular(10),
                                          ),
                                        ),
                                        icon: const Icon(LucideIcons.arrowLeft, size: 16),
                                        label: const Text('Quay lại'),
                                        onPressed: () {
                                          if (context.canPop()) {
                                            context.pop();
                                          } else {
                                            context.go('/chat');
                                          }
                                        },
                                      ),
                                    ],
                                  ),
                                ),
                              );
                            }
                            if (messages.isEmpty) {
                              return Center(
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Container(
                                      width: 68,
                                      height: 68,
                                      decoration: BoxDecoration(
                                        color: ChatV2Colors.accent(isDark).withValues(alpha: 0.1),
                                        shape: BoxShape.circle,
                                      ),
                                      child: Icon(
                                        LucideIcons.messageSquare,
                                        color: ChatV2Colors.accent(isDark),
                                        size: 30,
                                      ),
                                    ),
                                    const SizedBox(height: 16),
                                    Text(
                                      'Chưa có tin nhắn nào',
                                      style: TextStyle(
                                        fontSize: 16,
                                        fontWeight: FontWeight.w700,
                                        color: isDark ? Colors.white : const Color(0xFF0F172A),
                                      ),
                                    ),
                                    const SizedBox(height: 6),
                                    Padding(
                                      padding: const EdgeInsets.symmetric(horizontal: 32),
                                      child: Text(
                                        'Gửi tin nhắn hoặc chia sẻ hình ảnh, tài liệu để bắt đầu cuộc trò chuyện',
                                        style: TextStyle(
                                          fontSize: 13,
                                          color: isDark
                                              ? Colors.white60
                                              : const Color(0xFF64748B),
                                          height: 1.4,
                                        ),
                                        textAlign: TextAlign.center,
                                      ),
                                    ),
                                  ],
                                ),
                              );
                            }

                            return ListView.builder(
                              controller: _scrollController,
                              reverse: true,
                              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                              padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
                              itemCount: messages.length,
                              itemBuilder: (context, index) {
                                try {
                                  final message = messages[index];
                                  final isMine = message.isMine;
                                  final isActualGroup = currentChannel?.isGroup == true ||
                                      (currentChannel != null &&
                                          currentChannel.getActualIsGroup(currentUserName));
                                  final showParticipantIdentity = isActualGroup ||
                                      isLivechat ||
                                      isCskhGroup ||
                                      (currentChannel?.isZaloOA ?? false) ||
                                      (currentChannel?.isZaloPersonal ?? false);

                                  // Tin nhắn cũ hơn (ở trên trong ListView reverse: true)
                                  final olderMsg = index < messages.length - 1
                                      ? messages[index + 1]
                                      : null;
                                  final showSenderName = showParticipantIdentity &&
                                      !isMine &&
                                      (olderMsg == null ||
                                          olderMsg.authorId != message.authorId ||
                                          olderMsg.authorName != message.authorName);

                                  // Tin nhắn mới hơn (ở dưới trong ListView reverse: true)
                                  final newerMsg = index > 0
                                      ? messages[index - 1]
                                      : null;
                                  final showAvatar = showParticipantIdentity &&
                                      !isMine &&
                                      (newerMsg == null ||
                                          newerMsg.authorId != message.authorId ||
                                          newerMsg.authorName != message.authorName);

                                  // Kiểm tra xem có cần chèn Date Separator không
                                  final isFirstOfGroup = olderMsg == null ||
                                      !_isSameDay(message.createdAt, olderMsg.createdAt);

                                  final itemWidget = ChatV2MessageItem(
                                    key: _getKeyForMessage(message.id),
                                    message: message,
                                    showSenderName: showSenderName,
                                    showAvatar: showAvatar,
                                    isGroup: showParticipantIdentity,
                                    isHighlighted: message.id == _highlightedMessageId,
                                    searchQuery: _isSearching ? _searchController.text.trim() : null,
                                    isSearchActiveMatch: _isSearching &&
                                        _matchedMessageIds.isNotEmpty &&
                                        _currentMatchIndex < _matchedMessageIds.length &&
                                        _matchedMessageIds[_currentMatchIndex] == message.id,
                                    isCskhPortal: isPortal && (isCskhGroup || isLivechat),
                                    onAvatarTap: () {
                                      if (isPortal && (isCskhGroup || isLivechat)) return;
                                      final targetPid = (message.authorId != null && message.authorId!.isNotEmpty)
                                          ? message.authorId!
                                          : effectiveChannelMembers.firstWhereOrNull((m) =>
                                              m.name.trim().toLowerCase() == message.authorName.trim().toLowerCase())?.partnerId?.toString() ??
                                              effectiveChannelMembers.firstWhereOrNull((m) =>
                                                  m.name.trim().toLowerCase() == message.authorName.trim().toLowerCase())?.id ?? '';
                                      if (targetPid.isEmpty) return;
                                      ChatV2AvatarActionSheet.show(
                                        context,
                                        ref,
                                        partnerId: targetPid,
                                        name: message.authorName,
                                        avatarUrl: message.authorAvatar,
                                        currentChannel: currentChannel,
                                      );
                                    },
                                    onMentionTap: _handleMentionTap,
                                    onCancelUpload: message.status == 'pending'
                                        ? () => ref
                                            .read(chatV2MessagesProvider(widget.channelId).notifier)
                                            .cancelUpload(message.id)
                                        : null,
                                    onRetry: message.status == 'error'
                                        ? () => ref
                                            .read(chatV2MessagesProvider(widget.channelId).notifier)
                                            .retryMessage(message.id)
                                        : null,
                                    onDelete: message.status == 'error'
                                        ? () => ref
                                            .read(chatV2MessagesProvider(widget.channelId).notifier)
                                            .deleteTempMessage(message.id)
                                        : null,
                                    onImageTap: (att, heroTag, [idx = -1, allImgs, msgId]) =>
                                        _handleChannelImageTap(att, heroTag, messages, idx, allImgs, msgId),
                                    onReplyTap: (parentId) {
                                      if (parentId != null) {
                                        _jumpToMessage(parentId);
                                      }
                                    },
                                    onReactionBadgeTap: () {
                                      if (message.reactions.isEmpty) return;
                                      showModalBottomSheet(
                                        context: context,
                                        isScrollControlled: true,
                                        backgroundColor: Colors.transparent,
                                        builder: (_) => ChatV2ReactionDetailsSheet(
                                          reactions: message.reactions,
                                          currentUserName: currentUserName,
                                          currentUserAvatar: currentUserAvatar,
                                        ),
                                      );
                                    },
                                    onLongPress: () {
                                      if (message.content.isEmpty && message.attachments.isEmpty) return;

                                      final emojis = ['👍', '❤️', '😂', '😮', '😢', '😡'];

                                      showModalBottomSheet(
                                        context: context,
                                        backgroundColor: isDark ? const Color(0xFF1E293B) : Colors.white,
                                        shape: const RoundedRectangleBorder(
                                          borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
                                        ),
                                        builder: (sheetContext) {
                                          return SafeArea(
                                            child: SingleChildScrollView(
                                              child: Column(
                                                mainAxisSize: MainAxisSize.min,
                                                children: [
                                                // Reaction Picker
                                                Padding(
                                                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                                                  child: Row(
                                                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                                                    children: emojis.map((emoji) {
                                                      final isSelected = message.reactions.any((r) => r.content == emoji && r.hasMe);
                                                      return GestureDetector(
                                                        onTap: () {
                                                          Navigator.pop(sheetContext);
                                                          ref.read(chatV2MessagesProvider(widget.channelId).notifier).toggleReaction(message.id, emoji);
                                                        },
                                                        child: Container(
                                                          padding: const EdgeInsets.all(8),
                                                          decoration: BoxDecoration(
                                                            color: isSelected
                                                              ? ChatV2Colors.accent(isDark).withValues(alpha: isDark ? 0.2 : 0.15)
                                                              : Colors.transparent,
                                                            borderRadius: BorderRadius.circular(12),
                                                          ),
                                                          child: Text(
                                                            emoji,
                                                            style: const TextStyle(fontSize: 28),
                                                          ),
                                                        ),
                                                      );
                                                    }).toList(),
                                                  ),
                                                ),
                                                const Divider(height: 1),
                                                ListTile(
                                                leading: Icon(LucideIcons.reply, color: isDark ? Colors.white : Colors.black),
                                                title: Text('Trả lời', style: TextStyle(color: isDark ? Colors.white : Colors.black)),
                                                onTap: () {
                                                  Navigator.pop(sheetContext);
                                                  setState(() {
                                                    _editingMsg = null;
                                                    _replyingTo = message;
                                                    _inputFocusNode.requestFocus();
                                                  });
                                                },
                                              ),
                                              ListTile(
                                                leading: Icon(LucideIcons.copy, color: isDark ? Colors.white : Colors.black),
                                                title: Text('Sao chép văn bản', style: TextStyle(color: isDark ? Colors.white : Colors.black)),
                                                onTap: () {
                                                  Navigator.pop(sheetContext);
                                                  Clipboard.setData(ClipboardData(text: message.content));
                                                  ScaffoldMessenger.of(context).showSnackBar(
                                                    const SnackBar(content: Text('Đã sao chép văn bản')),
                                                  );
                                                },
                                              ),
                                              ListTile(
                                                leading: Icon(LucideIcons.forward, color: isDark ? Colors.white : Colors.black),
                                                title: Text('Chuyển tiếp tin nhắn', style: TextStyle(color: isDark ? Colors.white : Colors.black)),
                                                onTap: () {
                                                  Navigator.pop(sheetContext);
                                                  showModalBottomSheet(
                                                    context: context,
                                                    isScrollControlled: true,
                                                    backgroundColor: Colors.transparent,
                                                    builder: (_) => ChatV2ForwardSheet(message: message),
                                                  );
                                                },
                                              ),
                                              ListTile(
                                                leading: Icon(
                                                  message.isPinned ? LucideIcons.pinOff : LucideIcons.pin,
                                                  color: message.isPinned ? const Color(0xFFEF4444) : (isDark ? Colors.white : Colors.black),
                                                ),
                                                title: Text(
                                                  message.isPinned ? 'Bỏ ghim tin nhắn' : 'Ghim tin nhắn',
                                                  style: TextStyle(
                                                    color: message.isPinned ? const Color(0xFFEF4444) : (isDark ? Colors.white : Colors.black),
                                                  ),
                                                ),
                                                onTap: () async {
                                                  final messenger = ScaffoldMessenger.of(context);
                                                  Navigator.pop(sheetContext);
                                                  try {
                                                    final isPinned = await ref
                                                        .read(chatV2MessagesProvider(widget.channelId).notifier)
                                                        .togglePinMessage(message.id);
                                                    if (mounted) {
                                                      messenger.showSnackBar(
                                                        SnackBar(
                                                          content: Text(isPinned ? 'Đã ghim tin nhắn' : 'Đã bỏ ghim tin nhắn'),
                                                          duration: const Duration(seconds: 2),
                                                        ),
                                                      );
                                                    }
                                                  } catch (e) {
                                                    if (mounted) {
                                                      messenger.showSnackBar(
                                                        SnackBar(
                                                          content: Text('Lỗi ghim tin nhắn: $e'),
                                                          backgroundColor: Colors.redAccent,
                                                        ),
                                                      );
                                                    }
                                                  }
                                                },
                                              ),
                                              if (int.tryParse(message.id) != null)
                                                Builder(
                                                  builder: (_) {
                                                    final msgIntId = int.parse(message.id);
                                                    final knownStarred = _starredMessageOverrides[msgIntId] ??
                                                        (ref
                                                                .read(chatV2InboxControllerProvider)
                                                                .starredItems
                                                                .any((s) => s.id == msgIntId)
                                                            ? true
                                                            : null);
                                                    final isStarred = knownStarred ?? false;
                                                    return ListTile(
                                                      leading: Icon(
                                                        LucideIcons.star,
                                                        color: isStarred
                                                            ? const Color(0xFFF59E0B)
                                                            : (isDark ? Colors.white : Colors.black),
                                                      ),
                                                      title: Text(
                                                        isStarred ? 'Bỏ gắn sao' : 'Gắn sao',
                                                        style: TextStyle(
                                                          color: isStarred
                                                              ? const Color(0xFFF59E0B)
                                                              : (isDark ? Colors.white : Colors.black),
                                                        ),
                                                      ),
                                                      onTap: () async {
                                                        final messenger = ScaffoldMessenger.of(context);
                                                        Navigator.pop(sheetContext);
                                                        try {
                                                          final updatedStarred = await ref
                                                              .read(chatV2RepositoryProvider)
                                                              .toggleStarMessage(
                                                                msgIntId,
                                                                star: knownStarred != null ? !knownStarred : null,
                                                              );
                                                          if (mounted) {
                                                            setState(() {
                                                              _starredMessageOverrides[msgIntId] = updatedStarred;
                                                            });
                                                            ref.invalidate(chatV2InboxControllerProvider);
                                                            messenger.showSnackBar(
                                                              SnackBar(
                                                                content: Text(
                                                                  updatedStarred
                                                                      ? 'Đã gắn sao tin nhắn'
                                                                      : 'Đã bỏ gắn sao tin nhắn',
                                                                ),
                                                                duration: const Duration(seconds: 2),
                                                              ),
                                                            );
                                                          }
                                                        } catch (e) {
                                                          if (mounted) {
                                                            messenger.showSnackBar(
                                                              SnackBar(
                                                                content: Text('Lỗi gắn sao tin nhắn: $e'),
                                                                backgroundColor: Colors.redAccent,
                                                              ),
                                                            );
                                                          }
                                                        }
                                                      },
                                                    );
                                                  },
                                                ),
                                              if (message.isMine)
                                                ListTile(
                                                  leading: Icon(LucideIcons.edit2, color: isDark ? Colors.white : Colors.black),
                                                  title: Text('Chỉnh sửa', style: TextStyle(color: isDark ? Colors.white : Colors.black)),
                                                  onTap: () {
                                                    Navigator.pop(sheetContext);
                                                    setState(() {
                                                      _replyingTo = null;
                                                      _editingMsg = message;
                                                      _inputController.text = message.content;
                                                      _inputFocusNode.requestFocus();
                                                    });
                                                  },
                                                ),
                                              if (message.isMine ||
                                                  (currentUser?.isAdmin ?? false) ||
                                                  effectiveChannelMembers.any((m) => m.isMe && m.isLeader))
                                                Builder(
                                                  builder: (context) {
                                                    final isAdminModeration = !message.isMine;
                                                    final actionLabel = isAdminModeration ? 'Gỡ tin nhắn (Admin)' : 'Thu hồi';
                                                    final dialogTitle = isAdminModeration ? 'Gỡ tin nhắn (Admin)?' : 'Thu hồi tin nhắn?';
                                                    final dialogBody = isAdminModeration
                                                        ? 'Bạn có chắc chắn muốn gỡ tin nhắn của ${message.authorName}? Tin nhắn sẽ bị gỡ đối với tất cả mọi người trong cuộc trò chuyện.'
                                                        : 'Bạn có chắc chắn muốn thu hồi tin nhắn này? Tin nhắn sẽ bị thu hồi đối với tất cả mọi người trong cuộc trò chuyện.';

                                                    return ListTile(
                                                      leading: const Icon(LucideIcons.trash2, color: Colors.red),
                                                      title: Text(actionLabel, style: const TextStyle(color: Colors.red)),
                                                      onTap: () async {
                                                        final messenger = ScaffoldMessenger.of(context);
                                                        Navigator.pop(sheetContext);
                                                        final confirmed = await showDialog<bool>(
                                                          context: context,
                                                          builder: (dialogCtx) => AlertDialog(
                                                            title: Text(dialogTitle),
                                                            content: Text(dialogBody),
                                                            actions: [
                                                              TextButton(
                                                                onPressed: () => Navigator.pop(dialogCtx, false),
                                                                child: const Text('Hủy'),
                                                              ),
                                                              ElevatedButton(
                                                                style: ElevatedButton.styleFrom(
                                                                  backgroundColor: Colors.red,
                                                                  foregroundColor: Colors.white,
                                                                ),
                                                                onPressed: () => Navigator.pop(dialogCtx, true),
                                                                child: Text(isAdminModeration ? 'Gỡ tin nhắn' : 'Thu hồi'),
                                                              ),
                                                            ],
                                                          ),
                                                        );

                                                        if (confirmed != true || !mounted) return;

                                                        try {
                                                          await ref.read(chatV2MessagesProvider(widget.channelId).notifier).deleteMessage(message.id);
                                                          if (mounted) {
                                                            messenger.hideCurrentSnackBar();
                                                            messenger.showSnackBar(
                                                              SnackBar(
                                                                content: Text(
                                                                  isAdminModeration
                                                                      ? 'Đã gỡ tin nhắn của ${message.authorName}'
                                                                      : 'Bạn đã gỡ tin nhắn',
                                                                ),
                                                                behavior: SnackBarBehavior.floating,
                                                                duration: const Duration(seconds: 2),
                                                              ),
                                                            );
                                                          }
                                                        } catch (e) {
                                                          if (mounted) {
                                                            messenger.showSnackBar(
                                                              SnackBar(content: Text('Lỗi gỡ tin nhắn: $e')),
                                                            );
                                                          }
                                                        }
                                                      },
                                                    );
                                                  },
                                                ),
                                            ],
                                          ),
                                        ),
                                      );
                                      },
                                    );
                                  },
                                );

                                  if (isFirstOfGroup && message.createdAt != null) {
                                    return Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        _buildDateSeparator(message.createdAt!, isDark),
                                        RepaintBoundary(child: itemWidget),
                                      ],
                                    );
                                  }

                                  return RepaintBoundary(child: itemWidget);
                                } catch (_) {
                                  return Container(
                                    padding: const EdgeInsets.all(16),
                                    margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                                    decoration: BoxDecoration(
                                      color: isDark
                                          ? ChatV2Colors.surface(isDark)
                                          : ChatV2Colors.dangerLightBg,
                                      borderRadius: BorderRadius.circular(12),
                                      border: Border.all(
                                        color: ChatV2Colors.danger.withValues(alpha: 0.35),
                                      ),
                                    ),
                                    child: Row(
                                      children: [
                                        const Icon(
                                          LucideIcons.alertCircle,
                                          color: ChatV2Colors.danger,
                                          size: 20,
                                        ),
                                        const SizedBox(width: 10),
                                        Expanded(
                                          child: Text(
                                            'Không thể hiển thị tin nhắn này.',
                                            style: TextStyle(
                                              color: ChatV2Colors.textPrimary(isDark),
                                              fontSize: 13,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  );
                                }
                              },
                            );
                          },
                          loading: () => _buildSkeletonBubbles(isDark),
                          error: (error, stack) => Center(
                            child: Padding(
                              padding: const EdgeInsets.all(24),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  () {
                                    final errStr = error.toString().toLowerCase();
                                    final isNotFound = errStr.contains('channel_not_found');
                                    final isAccessDenied = errStr.contains('access denied') || errStr.contains('forbidden');
                                    return Icon(
                                      isNotFound
                                          ? LucideIcons.messageSquareDashed
                                          : (isAccessDenied ? LucideIcons.shieldAlert : LucideIcons.alertCircle),
                                      size: 40,
                                      color: (isNotFound || isAccessDenied)
                                          ? Colors.amber
                                          : Colors.redAccent,
                                    );
                                  }(),
                                  const SizedBox(height: 12),
                                  () {
                                    final errStr = error.toString().toLowerCase();
                                    final isNotFound = errStr.contains('channel_not_found');
                                    final isAccessDenied = errStr.contains('access denied') || errStr.contains('forbidden');
                                    return Text(
                                      isNotFound
                                          ? 'Cuộc hội thoại không tồn tại'
                                          : (isAccessDenied ? 'Không có quyền truy cập' : 'Không thể tải tin nhắn'),
                                      style: TextStyle(
                                        fontSize: 16,
                                        fontWeight: FontWeight.w600,
                                        color: isDark ? Colors.white : Colors.black87,
                                      ),
                                    );
                                  }(),
                                  const SizedBox(height: 6),
                                  () {
                                    final errStr = error.toString().toLowerCase();
                                    final isNotFound = errStr.contains('channel_not_found');
                                    final isAccessDenied = errStr.contains('access denied') || errStr.contains('forbidden');
                                    return Text(
                                      isNotFound
                                          ? 'Kênh chat này không tồn tại trên hệ thống máy chủ hiện tại hoặc đã được dọn dẹp.'
                                          : (isAccessDenied
                                              ? 'Bạn chưa là thành viên hoặc không có quyền xem tin nhắn trong cuộc trò chuyện này.'
                                              : 'Đã có lỗi xảy ra khi tải tin nhắn. Vui lòng kiểm tra kết nối và thử lại.'),
                                      style: TextStyle(
                                        fontSize: 13,
                                        color: ChatV2Colors.textMuted(isDark),
                                      ),
                                      textAlign: TextAlign.center,
                                    );
                                  }(),
                                  const SizedBox(height: 16),
                                  Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      if (error.toString().contains('channel_not_found') ||
                                          error.toString().toLowerCase().contains('access denied') ||
                                          error.toString().toLowerCase().contains('forbidden'))
                                        ElevatedButton.icon(
                                          onPressed: () {
                                            ChatV2ChannelLocalCache.remove(widget.channelId);
                                            if (context.canPop()) {
                                              context.pop();
                                            } else {
                                              context.go('/chat');
                                            }
                                          },
                                          icon: const Icon(LucideIcons.arrowLeft, size: 16),
                                          label: const Text('Quay lại'),
                                          style: ElevatedButton.styleFrom(
                                            backgroundColor: ChatV2Colors.accentSolid,
                                            foregroundColor: Colors.white,
                                            shape: RoundedRectangleBorder(
                                              borderRadius: BorderRadius.circular(10),
                                            ),
                                          ),
                                        )
                                      else
                                        ElevatedButton.icon(
                                          onPressed: () {
                                            ChatV2MessageLocalCache.remove(widget.channelId);
                                            ref.invalidate(chatV2MessagesProvider(widget.channelId));
                                          },
                                          icon: const Icon(LucideIcons.rotateCw, size: 16),
                                          label: const Text('Thử lại'),
                                          style: ElevatedButton.styleFrom(
                                            backgroundColor: ChatV2Colors.accentSolid,
                                            foregroundColor: Colors.white,
                                            shape: RoundedRectangleBorder(
                                              borderRadius: BorderRadius.circular(10),
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  Consumer(
                    builder: (context, ref, _) {
                      final typingUsers = ref.watch(chatV2TypingProvider(widget.channelId));
                      if (typingUsers.isEmpty) return const SizedBox.shrink();

                      final text = typingUsers.length == 1
                          ? '${typingUsers.first} đang gõ...'
                          : '${typingUsers.join(', ')} đang gõ...';

                      return Padding(
                        padding: const EdgeInsets.only(left: 16, bottom: 4, top: 4),
                        child: Row(
                          children: [
                            _ChatV2TypingDots(color: ChatV2Colors.accent(isDark)),
                            const SizedBox(width: 8),
                            Text(
                              text,
                              style: TextStyle(
                                fontSize: 12,
                                fontStyle: FontStyle.italic,
                                color: ChatV2Colors.textMuted(isDark),
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                  AnimatedSize(
                    duration: ChatV2Motion.normal,
                    curve: ChatV2Motion.enter,
                    alignment: Alignment.bottomCenter,
                    child: (_replyingTo != null || _editingMsg != null)
                        ? Container(
                            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                            decoration: BoxDecoration(
                              color: ChatV2Colors.surface(isDark),
                              border: Border(
                                top: BorderSide(
                                  color: ChatV2Colors.border(isDark),
                                  width: 0.8,
                                ),
                              ),
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  _editingMsg != null ? LucideIcons.edit2 : LucideIcons.reply,
                                  size: 16,
                                  color: ChatV2Colors.accent(isDark),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        _editingMsg != null ? 'Đang sửa tin nhắn' : 'Đang trả lời ${_replyingTo!.authorName}',
                                        style: TextStyle(
                                          fontWeight: FontWeight.bold,
                                          fontSize: 12,
                                          color: ChatV2Colors.accent(isDark),
                                        ),
                                      ),
                                      Text(
                                        _editingMsg != null
                                            ? _editingMsg!.content
                                            : ChatV2Message.formatReplyPreviewBody(
                                                _replyingTo!.content.isNotEmpty
                                                    ? _replyingTo!.content
                                                    : (_replyingTo!.attachments.isNotEmpty
                                                        ? _replyingTo!.attachments.first.name
                                                        : null),
                                              ),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 12,
                                          color: ChatV2Colors.textSecondary(isDark),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                IconButton(
                                  constraints: const BoxConstraints(
                                    minWidth: ChatV2Spacing.minTouchTarget,
                                    minHeight: ChatV2Spacing.minTouchTarget,
                                  ),
                                  icon: const Icon(LucideIcons.x, size: 18),
                                  onPressed: () {
                                    setState(() {
                                      _replyingTo = null;
                                      _editingMsg = null;
                                      _inputController.clear();
                                    });
                                  },
                                ),
                              ],
                            ),
                          )
                        : const SizedBox.shrink(),
                  ),
                  if (!ref.watch(chatV2ChannelAccessDeniedProvider(widget.channelId)))
                    ChatV2InputBar(
                      channelId: widget.channelId,
                      channelMembers: effectiveChannelMembers,
                      isGroup: isActualGroup,
                      controller: _inputController,
                      focusNode: _inputFocusNode,
                      onSend: _handleSendMessage,
                      onCreateTicket: (title) => ref
                          .read(chatV2MessagesProvider(widget.channelId).notifier)
                          .createTicketFromChat(title),
                      onSendImage: _handleSendImage,
                      onSendBatchImages: _handleSendBatchImages,
                      onSendFile: _handleSendFile,
                      isSending: _isSending,
                      onTyping: (isTyping) {
                        ref.read(chatV2RealtimeServiceProvider).sendTypingStatus(widget.channelId, isTyping);
                      },
                    ),
                ],
              ),
            ),
            Positioned(
              right: 16,
              bottom: 80,
              child: IgnorePointer(
                ignoring: !(_showScrollToBottom && !_isSearching),
                child: AnimatedOpacity(
                  duration: ChatV2Motion.fast,
                  opacity: (_showScrollToBottom && !_isSearching) ? 1.0 : 0.0,
                  child: AnimatedScale(
                    duration: ChatV2Motion.normal,
                    curve: ChatV2Motion.enter,
                    scale: (_showScrollToBottom && !_isSearching) ? 1.0 : 0.85,
                    child: Material(
                      color: Colors.transparent,
                      child: InkWell(
                        onTap: _scrollToBottom,
                        borderRadius: BorderRadius.circular(24),
                        child: Container(
                          width: ChatV2Spacing.minTouchTarget,
                          height: ChatV2Spacing.minTouchTarget,
                          decoration: BoxDecoration(
                            color: ChatV2Colors.surface(isDark),
                            shape: BoxShape.circle,
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: isDark ? 0.35 : 0.14),
                                blurRadius: 8,
                                offset: const Offset(0, 2),
                              ),
                            ],
                            border: Border.all(
                              color: ChatV2Colors.border(isDark),
                              width: 1,
                            ),
                          ),
                          child: Icon(
                            LucideIcons.chevronDown,
                            size: 22,
                            color: ChatV2Colors.accent(isDark),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

  Widget _buildSkeletonBubbles(bool isDark) {
    return ListView(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      physics: const NeverScrollableScrollPhysics(),
      children: [
        _buildSkeletonRow(isRight: false, widthFactor: 0.55, isDark: isDark),
        const SizedBox(height: 12),
        _buildSkeletonRow(isRight: false, widthFactor: 0.75, isDark: isDark),
        const SizedBox(height: 12),
        _buildSkeletonRow(isRight: true, widthFactor: 0.45, isDark: isDark),
        const SizedBox(height: 12),
        _buildSkeletonRow(isRight: true, widthFactor: 0.65, isDark: isDark),
        const SizedBox(height: 12),
        _buildSkeletonRow(isRight: false, widthFactor: 0.5, isDark: isDark),
      ],
    );
  }

  Widget _buildSkeletonRow({
    required bool isRight,
    required double widthFactor,
    required bool isDark,
  }) {
    final baseColor = ChatV2Colors.surfaceSubtle(isDark);
    return Row(
      mainAxisAlignment: isRight ? MainAxisAlignment.end : MainAxisAlignment.start,
      children: [
        if (!isRight) ...[
          Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              color: baseColor,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 8),
        ],
        Container(
          width: MediaQuery.of(context).size.width * widthFactor,
          height: 38,
          decoration: BoxDecoration(
            color: isRight ? ChatV2Colors.outgoingBubble(isDark) : baseColor,
            borderRadius: BorderRadius.circular(16),
          ),
        ),
      ],
    );
  }

  void _openMediaHub(String displayTitle, List<ChatV2Message> messages) {
    ChatV2InfoSheet.openMediaHub(
      context,
      channelId: widget.channelId,
      channelName: displayTitle,
      messages: messages,
    ).then((targetMsgId) {
      if (targetMsgId != null && targetMsgId.isNotEmpty && mounted) {
        _jumpToMessage(targetMsgId);
      }
    });
  }

  void _handleHeaderTap(BuildContext context, ChatV2Channel? channel, bool isDark) {
    if (channel == null) return;
    final currentUser = ref.read(authControllerProvider).valueOrNull;
    final isPortal = currentUser?.isPortal == true;
    final isLivechat = channel.channelType == 'livechat' ||
        (widget.title != null &&
            (widget.title!.toLowerCase().contains('technical support') ||
                widget.title!.toLowerCase().contains('customer care') ||
                widget.title!.toLowerCase().contains('hỗ trợ trực tuyến')));
    final isCskhGroup = !isLivechat &&
        (channel.isCskhChannel ||
            channel.name.contains('Chăm Sóc Khách Hàng') ||
            channel.name.contains('[CSKH]') ||
            (widget.title != null &&
                (widget.title!.contains('Chăm Sóc Khách Hàng') || widget.title!.contains('[CSKH]'))));

    if (isPortal && isLivechat) {
      final currentUserName = (currentUser?.userMetadata['name'] ??
          currentUser?.userMetadata['display_name'] ??
          currentUser?.userMetadata['login'] ??
          '') as String?;
      final livechatTitle = channel.getCleanName(currentUserName, isPortal: true);
      showModalBottomSheet(
        context: context,
        backgroundColor: isDark ? const Color(0xFF1E293B) : Colors.white,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        ),
        builder: (ctx) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 56,
                  height: 56,
                  decoration: BoxDecoration(
                    color: const Color(0xFF0077CD).withValues(alpha: 0.1),
                    shape: BoxShape.circle,
                  ),
                  child: ClipOval(
                    child: (channel.avatarUrl != null && channel.avatarUrl!.isNotEmpty)
                        ? Image.network(
                            channel.avatarUrl!,
                            cacheWidth: decodePx(context, 56),
                            fit: BoxFit.cover,
                            headers: odooApiClient.headersForUrl(channel.avatarUrl),
                            errorBuilder: (context, error, stackTrace) => const Icon(
                              LucideIcons.headphones,
                              color: Color(0xFF0077CD),
                              size: 28,
                            ),
                          )
                        : const Icon(
                            LucideIcons.headphones,
                            color: Color(0xFF0077CD),
                            size: 28,
                          ),
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  livechatTitle,
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 6),
                Text(
                  'Hỗ trợ trực tuyến • 360 CORP',
                  style: TextStyle(
                    fontSize: 13,
                    color: isDark ? Colors.white70 : const Color(0xFF64748B),
                  ),
                ),
                const SizedBox(height: 20),
                ListTile(
                  leading: const Icon(LucideIcons.search, color: Color(0xFF0077CD)),
                  title: const Text('Tìm kiếm tin nhắn trong đoạn chat'),
                  onTap: () {
                    Navigator.pop(ctx);
                    setState(() {
                      _isSearching = true;
                    });
                  },
                ),
              ],
            ),
          ),
        ),
      );
      return;
    }

    if (isPortal && isCskhGroup) {
      showModalBottomSheet(
        context: context,
        backgroundColor: isDark ? const Color(0xFF1E293B) : Colors.white,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        ),
        builder: (ctx) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 56,
                  height: 56,
                  decoration: const BoxDecoration(
                    color: Colors.white,
                    shape: BoxShape.circle,
                  ),
                  child: ClipOval(
                    child: Image.asset('branding/cskh_logo_360.png', fit: BoxFit.cover),
                  ),
                ),
                const SizedBox(height: 12),
                const Text(
                  'Chăm Sóc Khách Hàng 360',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 6),
                Text(
                  'Kênh hỗ trợ chính thức của 360 CORP',
                  style: TextStyle(
                    fontSize: 13,
                    color: isDark ? Colors.white70 : const Color(0xFF64748B),
                  ),
                ),
                const SizedBox(height: 20),
                ListTile(
                  leading: const Icon(LucideIcons.search, color: Color(0xFF0077CD)),
                  title: const Text('Tìm kiếm tin nhắn trong đoạn chat'),
                  onTap: () {
                    Navigator.pop(ctx);
                    setState(() {
                      _isSearching = true;
                    });
                  },
                ),
              ],
            ),
          ),
        ),
      );
      return;
    }

    final currentUserName = (currentUser?.userMetadata['name'] ??
        currentUser?.userMetadata['display_name'] ??
        currentUser?.userMetadata['login'] ??
        '') as String?;
    final messagesAsync = ref.read(chatV2MessagesProvider(widget.channelId));
    final currentMessages = messagesAsync.valueOrNull ??
        ChatV2MessageLocalCache.get(widget.channelId) ??
        [];

    Navigator.of(context).push<String?>(
      MaterialPageRoute(
        builder: (ctx) => ChatV2InfoSheet(
          channel: channel,
          currentUserName: currentUserName,
          messages: currentMessages,
          onSearchTap: () {
            setState(() {
              _isSearching = true;
            });
          },
        ),
      ),
    ).then((targetMsgId) {
      if (targetMsgId != null && targetMsgId.isNotEmpty && mounted) {
        _jumpToMessage(targetMsgId);
      }
    });
  }

  // ignore: unused_element
  void _handleVoiceCall(
    BuildContext context,
    ChatV2Channel? channel,
    String displayTitle,
    String? resolvedAvatarUrl,
  ) async {
    if (channel == null || _isDialingLock) return;

    // Chống mở đè cuộc gọi khi đang trong session gọi khác
    final currentCall = ref.read(chatV2CallControllerProvider);
    if (currentCall != null && currentCall.state != ChatV2CallState.idle) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Bạn đang trong một cuộc gọi khác.'),
          duration: Duration(seconds: 2),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    final currentUser = ref.read(authControllerProvider).valueOrNull;
    final currentUserName = (currentUser?.userMetadata['name'] ??
        currentUser?.userMetadata['display_name'] ??
        currentUser?.userMetadata['login'] ??
        'Tôi') as String;

    setState(() {
      _isDialingLock = true;
    });

    // PRE-FLIGHT GUARD 1: Chỉ hỗ trợ gọi 1-1 ở giai đoạn hiện tại
    if (channel.getActualIsGroup(currentUserName)) {
      if (mounted) {
        setState(() {
          _isDialingLock = false;
        });
      }
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Cuộc gọi nhóm đang được phát triển. Vui lòng gọi thoại trong kênh 1-1.'),
          duration: Duration(seconds: 3),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    // PRE-FLIGHT GUARD 2: Xin quyền Microphone Just-in-Time
    if (!kIsWeb) {
      final micStatus = await Permission.microphone.request();
      if (!context.mounted) {
        if (mounted) setState(() => _isDialingLock = false);
        return;
      }
      if (micStatus.isPermanentlyDenied) {
        if (mounted) setState(() => _isDialingLock = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text('Ứng dụng cần quyền Micro để đàm thoại. Vui lòng mở Cài đặt thiết bị để cấp quyền.'),
            action: SnackBarAction(
              label: 'Cài đặt',
              onPressed: () => openAppSettings(),
            ),
            duration: const Duration(seconds: 5),
            behavior: SnackBarBehavior.floating,
          ),
        );
        return;
      }
      if (!micStatus.isGranted) {
        if (mounted) setState(() => _isDialingLock = false);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Quyền Micro bị từ chối, không thể bắt đầu cuộc gọi thoại.'),
            duration: Duration(seconds: 3),
            behavior: SnackBarBehavior.floating,
          ),
        );
        return;
      }
    }

    final meta = currentUser?.userMetadata;
    final currentUserAvatar = meta?['avatar_128_url']?.toString() ??
        meta?['image_128_url']?.toString() ??
        (currentUser != null ? '/api/v1/mobile/avatar/users/${currentUser.id}' : null);
    final channelIdInt = int.tryParse(widget.channelId) ?? 0;

    // Tìm receiverId chính xác nhất
    int receiverId = int.tryParse(channel.directPartnerId ?? channel.partnerId ?? widget.initialPartnerId ?? '0') ?? 0;
    if (receiverId == 0 && channel.members.isNotEmpty) {
      final other = channel.members.firstWhereOrNull((m) => !m.isMe);
      if (other != null && other.id.isNotEmpty) {
        receiverId = int.tryParse(other.id) ?? 0;
      }
    }

    // PRE-FLIGHT GUARD 3: Xác minh đối tác nhận cuộc gọi
    if (receiverId == 0) {
      if (mounted) setState(() => _isDialingLock = false);
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Không thể xác định đối phương để kết nối cuộc gọi.'),
          duration: Duration(seconds: 3),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    final receiverName = displayTitle.isNotEmpty ? displayTitle : 'Đồng nghiệp';
    final receiverAvatar = resolvedAvatarUrl;

    if (!context.mounted) {
      if (mounted) setState(() => _isDialingLock = false);
      return;
    }

    // PRE-FLIGHT GUARD 4: Kiểm tra quyền Micro trước khi quay số chống lỗi listen-only
    final micStatus = await Permission.microphone.request();
    if (!micStatus.isGranted) {
      if (mounted) setState(() => _isDialingLock = false);
      if (!context.mounted) return;

      if (micStatus.isPermanentlyDenied) {
        _showMicPermissionDialog(context);
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Vui lòng cấp quyền Micro để thực hiện cuộc gọi thoại.'),
            duration: Duration(seconds: 3),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
      return;
    }

    if (!context.mounted) {
      if (mounted) setState(() => _isDialingLock = false);
      return;
    }

    // 1. Mở Call Screen ngay lập tức (giữ lock cho đến khi CallScreen đóng)
    Navigator.of(context).push(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => const ChatV2CallScreen(),
      ),
    ).then((_) {
      if (mounted) {
        setState(() {
          _isDialingLock = false;
        });
      }
    });

    // 2. Kích hoạt gọi qua controller
    ref.read(chatV2CallControllerProvider.notifier).startCall(
          channelId: channelIdInt,
          callerName: currentUserName,
          callerAvatar: currentUserAvatar,
          receiverId: receiverId,
          receiverName: receiverName,
          receiverAvatar: receiverAvatar,
        );
  }

  void _showMicPermissionDialog(BuildContext context) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Yêu cầu quyền Micro'),
        content: const Text(
          'Ứng dụng cần quyền truy cập Micro để thực hiện cuộc gọi thoại. Vui lòng mở Cài đặt và cấp quyền cho ứng dụng.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Để sau'),
          ),
          ElevatedButton(
            onPressed: () {
              Navigator.of(ctx).pop();
              openAppSettings();
            },
            child: const Text('Mở Cài đặt'),
          ),
        ],
      ),
    );
  }
}

class _ChatV2TypingDots extends StatefulWidget {
  const _ChatV2TypingDots({required this.color});

  final Color color;

  @override
  State<_ChatV2TypingDots> createState() => _ChatV2TypingDotsState();
}

class _ChatV2TypingDotsState extends State<_ChatV2TypingDots>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    )..repeat();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: List.generate(3, (index) {
            final phase = (_controller.value + (index * 0.2)) % 1.0;
            final opacity = 0.3 + 0.7 * (1.0 - (phase - 0.5).abs() * 2.0);
            return Container(
              width: 5,
              height: 5,
              margin: EdgeInsets.only(right: index < 2 ? 3 : 0),
              decoration: BoxDecoration(
                color: widget.color.withValues(alpha: opacity.clamp(0.25, 1.0)),
                shape: BoxShape.circle,
              ),
            );
          }),
        );
      },
    );
  }
}
