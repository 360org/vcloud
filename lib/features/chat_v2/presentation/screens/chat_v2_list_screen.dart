import 'dart:async';
import 'package:collection/collection.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_flutter/lucide_flutter.dart';

import '../../../../core/api/odoo_api_client.dart';
import '../../data/chat_v2_repository.dart';

import '../../../../core/utils/date_format.dart';
import '../../../../core/utils/vietnamese_text.dart';
import '../../../../shared/widgets/app_scaffold.dart';
import '../../../auth/application/auth_controller.dart';
import '../../application/chat_v2_channels_controller.dart';
import '../../application/chat_v2_inbox_controller.dart';
import '../../application/chat_v2_messages_controller.dart';
import '../../application/chat_v2_presence_controller.dart';
import '../../application/chat_v2_read_state_controller.dart';
import '../../data/models/chat_v2_channel.dart';
import '../../data/models/chat_v2_message.dart';
import '../theme/chat_v2_theme.dart';
import '../widgets/chat_v2_inbox_tab.dart';
import '../widgets/chat_v2_mute_duration_sheet.dart';
import '../widgets/chat_v2_sync_status_banner.dart';
import '../../../livechat/presentation/widgets/livechat_selection_bottom_sheet.dart';

class ChatV2ListScreen extends ConsumerStatefulWidget {
  const ChatV2ListScreen({super.key, this.initialFilter});

  final String? initialFilter;

  @override
  ConsumerState<ChatV2ListScreen> createState() => _ChatV2ListScreenState();
}

class _ChatV2ListScreenState extends ConsumerState<ChatV2ListScreen> {
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();
  final ScrollController _scrollController = ScrollController();
  String _searchQuery = '';
  List<ChatV2Channel> _searchResults = [];
  int _searchRequestSeq = 0;
  bool _isSearchingRemote = false;
  int _activeMainTab = 0; // 0: 💬 Hội thoại, 1: 📥 Hộp thư Odoo
  String? _selectedFilterKey; // null: Mặc định (Tất cả), 'unread': Chưa đọc, dynamic: 'chat', 'channel', 'zalo_oa', 'zalo', 'livechat'...
  Timer? _searchDebounceTimer;
  bool _dismissedVMobileWarning = false;
  bool _isSearchExpanded = false;
  bool _isPullRefreshing = false;
  bool _isFetchingUnread = false;

  Future<void> _ensureUnreadChannelsLoaded({
    bool loadMore = false,
    bool force = false,
  }) async {
    final notifier = ref.read(chatV2ChannelsProvider.notifier);
    if (!loadMore && !force && notifier.isUnreadFetched) return;
    if (loadMore && !notifier.hasMoreUnread) return;
    if (!mounted) return;
    setState(() => _isFetchingUnread = true);
    try {
      await notifier.fetchUnreadChannels(loadMore: loadMore, force: force);
    } finally {
      if (mounted) {
        setState(() => _isFetchingUnread = false);
      }
    }
  }

  String? _resolveFilterKey(String? filter) {
    if (filter == null || filter.isEmpty || filter == 'all' || filter == 'tatca') return null;
    if (filter == 'inbox' || filter == 'hopthuden' || filter == 'needaction') return null;
    if (filter == 'starred' || filter == 'gansao' || filter == 'star') return null;
    if (filter == 'history' || filter == 'lichsu') return null;
    if (filter == 'unread' || filter == 'chuadoc') return 'unread';
    if (filter == 'internal' || filter == 'noibo' || filter == 'direct' || filter == 'dm' || filter == 'canhan' || filter == 'tructiep' || filter == 'chat') return 'chat';
    if (filter == 'group' || filter == 'nhom') return 'channel';
    if (filter == 'channel' || filter == 'kenh') return 'channel';
    if (filter == 'zalo_oa' || filter == 'oa') return 'zalo_oa';
    if (filter == 'zalo' || filter == 'zalo_personal') return 'zalo';
    if (filter == 'livechat' || filter == 'cskh' || filter == 'support' || filter == 'hotro') return 'livechat';
    return filter;
  }

  void _dismissKeyboard() {
    if (_searchFocusNode.hasFocus) {
      _searchFocusNode.unfocus();
    }
    FocusManager.instance.primaryFocus?.unfocus();
  }

  void _clearSearch({bool collapse = false}) {
    _searchDebounceTimer?.cancel();
    _searchRequestSeq++;
    _searchController.clear();
    if (collapse) {
      _dismissKeyboard();
    }
    setState(() {
      if (collapse) _isSearchExpanded = false;
      _searchQuery = '';
      _searchResults = [];
      _isSearchingRemote = false;
    });
  }

  void _onSearchChanged(String val) {
    final query = val.trim();
    _searchDebounceTimer?.cancel();
    final seq = ++_searchRequestSeq;

    if (query.isEmpty) {
      setState(() {
        _searchQuery = '';
        _searchResults = [];
        _isSearchingRemote = false;
      });
      return;
    }

    // Tab Hộp thư Odoo: lọc trực tiếp trên inbox items, không gọi API getChannels lãng phí
    if (_activeMainTab == 1) {
      setState(() {
        _searchQuery = query;
        _isSearchingRemote = false;
      });
      return;
    }

    setState(() {
      _searchQuery = query;
      _isSearchingRemote = true;
    });

    _searchDebounceTimer = Timer(const Duration(milliseconds: 300), () async {
      try {
        final queryNorm = stripVietnameseDiacritics(query);
        final searchQueries = <String>{query};
        if (queryNorm != query) {
          searchQueries.add(queryNorm);
        }

        final repo = ref.read(chatV2RepositoryProvider);
        final activeFilter = _selectedFilterKey;
        // Chạy song song các biến thể từ khóa để tương thích ngược server chưa bật unaccent mà không tăng gấp đôi độ trễ
        final batches = await Future.wait(
          searchQueries.map(
            (q) => repo.getChannels(
              search: q,
              filter: activeFilter,
              limit: 50,
            ),
          ),
        );

        if (!mounted || seq != _searchRequestSeq) return;

        final allResults = <ChatV2Channel>[];
        final seenIds = <String>{};
        for (final res in batches) {
          for (final ch in res) {
            if (seenIds.add(ch.id)) {
              allResults.add(ch);
            }
          }
        }

        _searchResults = allResults;
        _isSearchingRemote = false;
        if (allResults.isNotEmpty) {
          final currentUser = ref.read(authControllerProvider).valueOrNull;
          final meta = currentUser?.userMetadata;
          final currentUserName = (meta?['name'] ??
                  meta?['display_name'] ??
                  meta?['partner_name'] ??
                  meta?['partner']?['name']) as String?;
          for (final c in allResults) {
            if (c.isInternalDirect(currentUserName) || c.channelType == 'chat') {
              ChatV2ChannelLocalCache.pinDirectChannel(c);
            }
          }
          final current = List<ChatV2Channel>.from(ChatV2ChannelLocalCache.cached);
          final existingIds = current.map((c) => c.id).toSet();
          final toAdd = allResults.where((c) => !existingIds.contains(c.id)).toList();
          if (toAdd.isNotEmpty) {
            ChatV2ChannelLocalCache.set([...current, ...toAdd]);
          }
        }
        setState(() {});
      } catch (_) {
        if (!mounted || seq != _searchRequestSeq) return;
        setState(() {
          _isSearchingRemote = false;
        });
      }
    });
  }

  @override
  void initState() {
    super.initState();
    final f = widget.initialFilter?.toLowerCase();
    if (f == 'inbox' || f == 'hopthuden' || f == 'needaction') {
      _activeMainTab = 1;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        ref.read(chatV2InboxControllerProvider.notifier).switchTab(ChatV2InboxTabType.inbox);
      });
    } else if (f == 'starred' || f == 'gansao' || f == 'star') {
      _activeMainTab = 1;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        ref.read(chatV2InboxControllerProvider.notifier).switchTab(ChatV2InboxTabType.starred);
      });
    } else if (f == 'history' || f == 'lichsu') {
      _activeMainTab = 1;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        ref.read(chatV2InboxControllerProvider.notifier).switchTab(ChatV2InboxTabType.history);
      });
    }
    _selectedFilterKey = _resolveFilterKey(widget.initialFilter);
    _scrollController.addListener(_onScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final notifier = ref.read(chatV2ChannelsProvider.notifier);
      notifier.setUnreadTabActive(_selectedFilterKey == 'unread');
      if (_selectedFilterKey == 'unread') {
        unawaited(_ensureUnreadChannelsLoaded());
      }
      if (ChatV2ChannelLocalCache.cached.isNotEmpty &&
          !ref.read(chatV2ChannelsProvider).isLoading) {
        notifier.resumeRefresh();
      }
    });
  }

  @override
  void dispose() {
    _searchDebounceTimer?.cancel();
    _searchFocusNode.dispose();
    _searchController.dispose();
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    // Không gọi loadMore danh sách gốc khi đang ở chế độ tìm kiếm
    if (_searchQuery.isNotEmpty) return;
    if (_scrollController.position.pixels >=
        _scrollController.position.maxScrollExtent - 300) {
      if (_selectedFilterKey == 'unread') {
        unawaited(_ensureUnreadChannelsLoaded(loadMore: true));
      } else {
        ref.read(chatV2ChannelsProvider.notifier).loadMore();
      }
    }
  }

  @override
  void didUpdateWidget(covariant ChatV2ListScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialFilter != oldWidget.initialFilter) {
      final f = widget.initialFilter?.toLowerCase();
      if (f == 'inbox' || f == 'hopthuden' || f == 'needaction') {
        setState(() => _activeMainTab = 1);
        ref.read(chatV2ChannelsProvider.notifier).setUnreadTabActive(false);
        ref.read(chatV2InboxControllerProvider.notifier).switchTab(ChatV2InboxTabType.inbox);
      } else if (f == 'starred' || f == 'gansao' || f == 'star') {
        setState(() => _activeMainTab = 1);
        ref.read(chatV2ChannelsProvider.notifier).setUnreadTabActive(false);
        ref.read(chatV2InboxControllerProvider.notifier).switchTab(ChatV2InboxTabType.starred);
      } else if (f == 'history' || f == 'lichsu') {
        setState(() => _activeMainTab = 1);
        ref.read(chatV2ChannelsProvider.notifier).setUnreadTabActive(false);
        ref.read(chatV2InboxControllerProvider.notifier).switchTab(ChatV2InboxTabType.history);
      } else {
        final nextKey = _resolveFilterKey(widget.initialFilter);
        setState(() {
          _selectedFilterKey = nextKey;
          _activeMainTab = 0;
        });
        ref.read(chatV2ChannelsProvider.notifier).setUnreadTabActive(nextKey == 'unread');
        if (nextKey == 'unread') {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) {
              unawaited(_ensureUnreadChannelsLoaded());
            }
          });
        }
      }
    }
  }

  Future<void> _openCskhChat() async {
    await LivechatSelectionBottomSheet.show(context);
  }

  @override
  Widget build(BuildContext context) {
    final channelsAsync = ref.watch(chatV2ChannelsProvider);
    final syncStatus = ref.watch(chatV2SyncStatusProvider);
    final inboxState = ref.watch(chatV2InboxControllerProvider);
    final currentUser = ref.watch(authControllerProvider).valueOrNull;
    final meta = currentUser?.userMetadata;
    final currentUserName = (meta?['name'] ??
            meta?['display_name'] ??
            meta?['partner_name'] ??
            meta?['partner']?['name']) as String?;
    final currentPartnerId = meta?['partner_id']?.toString() ??
        meta?['partner']?['id']?.toString();
    final currentUserId = currentUser?.id;
    final currentDbName = (meta?['db'] as String?) ?? '';
    final hasVMobile = (meta?['has_v_mobile'] as bool?) ?? true;
    final isPortal = currentUser?.isPortal == true;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final screenWidth = MediaQuery.of(context).size.width;
    final isTablet = screenWidth >= 600;
    final horizontalPadding = isTablet ? 20.0 : 16.0;

    final rawAvatar = meta?['avatar_url'] ??
        meta?['avatar_128_url'] ??
        meta?['image_128_url'] ??
        (currentUser != null ? '/api/v1/mobile/avatar/users/${currentUser.id}' : null);
    final currentUserAvatarUrl = rawAvatar is String && rawAvatar.isNotEmpty ? rawAvatar : null;

    return AppScaffold(
      title: 'Trò chuyện',
      showAppBar: false,
      floatingActionButton: null,
      body: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onTap: _dismissKeyboard,
        child: Container(
          color: ChatV2Colors.surface(isDark),
          child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 880),
            child: Column(
              children: [
              // ── 1. Top Header ───────────────────────────────────────────────
              Container(
                padding: EdgeInsets.only(
                  top: isTablet ? 12 : 8,
                  left: horizontalPadding,
                  right: horizontalPadding,
                  bottom: 10,
                ),
                decoration: BoxDecoration(
                  color: ChatV2Colors.surface(isDark),
                  border: Border(
                    bottom: BorderSide(
                      color: ChatV2Colors.border(isDark),
                      width: 0.8,
                    ),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Top Row: [Avatar User]   Trò chuyện      [🔍]  [➕]
                    Row(
                      children: [
                        GestureDetector(
                          onTap: () => context.push('/profile'),
                          child: UserAvatar(
                            userId: currentUserId ?? '',
                            displayName: currentUserName ?? 'User',
                            email: currentUser?.email,
                            avatarUrl: currentUserAvatarUrl,
                            size: isTablet ? 38 : 34,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            'Trò chuyện',
                            style: TextStyle(
                              fontSize: isTablet ? 24 : 21,
                              fontWeight: FontWeight.w700,
                              color: ChatV2Colors.textPrimary(isDark),
                              letterSpacing: -0.4,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        // Action 1: Search [🔍] — matched 36x36 rounded-square geometry with Action 2
                        Material(
                          color: Colors.transparent,
                          child: InkWell(
                            borderRadius: BorderRadius.circular(isTablet ? 12 : 10),
                            onTap: () {
                              if (_isSearchExpanded) {
                                _clearSearch(collapse: true);
                              } else {
                                setState(() {
                                  _isSearchExpanded = true;
                                });
                                WidgetsBinding.instance.addPostFrameCallback((_) {
                                  if (mounted && _isSearchExpanded) {
                                    _searchFocusNode.requestFocus();
                                  }
                                });
                              }
                            },
                            child: SizedBox(
                              width: ChatV2Spacing.minTouchTarget,
                              height: ChatV2Spacing.minTouchTarget,
                              child: Center(
                                child: Tooltip(
                                  message: _isSearchExpanded ? 'Đóng tìm kiếm' : 'Tìm kiếm',
                                  child: Container(
                                    width: isTablet ? 38 : 36,
                                    height: isTablet ? 38 : 36,
                                    decoration: BoxDecoration(
                                      color: _isSearchExpanded
                                          ? (isDark ? Colors.white12 : ChatV2Colors.surfaceSubtle(false))
                                          : Colors.transparent,
                                      borderRadius: BorderRadius.circular(isTablet ? 12 : 10),
                                      border: _isSearchExpanded
                                          ? Border.all(color: ChatV2Colors.border(isDark))
                                          : null,
                                    ),
                                    child: Icon(
                                      _isSearchExpanded ? LucideIcons.x : LucideIcons.search,
                                      size: isTablet ? 20 : 18,
                                      color: ChatV2Colors.textSecondary(isDark),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 4),
                        // Action 2: New Chat [➕] / CSKH
                        Material(
                          color: Colors.transparent,
                          child: InkWell(
                            borderRadius: BorderRadius.circular(isTablet ? 12 : 10),
                            onTap: () {
                              _dismissKeyboard();
                              if (isPortal) {
                                _openCskhChat();
                              } else {
                                context.push('/chat/new');
                              }
                            },
                            child: SizedBox(
                              width: ChatV2Spacing.minTouchTarget,
                              height: ChatV2Spacing.minTouchTarget,
                              child: Center(
                                child: Container(
                                  width: isTablet ? 38 : 36,
                                  height: isTablet ? 38 : 36,
                                  decoration: BoxDecoration(
                                    color: isPortal
                                        ? ChatV2Colors.infoLight
                                        : ChatV2Colors.accentSolid,
                                    borderRadius: BorderRadius.circular(isTablet ? 12 : 10),
                                  ),
                                  alignment: Alignment.center,
                                  child: Icon(
                                    isPortal ? LucideIcons.headphones : LucideIcons.plus,
                                    color: Colors.white,
                                    size: isTablet ? 20 : 18,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),

                    // Expandable Search Bar
                    AnimatedSize(
                      duration: const Duration(milliseconds: 200),
                      curve: Curves.easeInOut,
                      child: (_isSearchExpanded || _searchQuery.isNotEmpty)
                          ? Padding(
                              padding: const EdgeInsets.only(top: 10),
                              child: Container(
                                height: 40,
                                clipBehavior: Clip.antiAlias,
                                decoration: BoxDecoration(
                                  color: isDark
                                      ? const Color(0xFF0F172A)
                                      : const Color(0xFFF1F5F9),
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(
                                    color: isDark ? Colors.white10 : const Color(0xFFE2E8F0),
                                    width: 0.8,
                                  ),
                                ),
                                child: TextField(
                                  controller: _searchController,
                                  focusNode: _searchFocusNode,
                                  onChanged: _onSearchChanged,
                                  onTapOutside: (_) => _dismissKeyboard(),
                                  onSubmitted: (_) => _dismissKeyboard(),
                                  textInputAction: TextInputAction.search,
                                  textAlignVertical: TextAlignVertical.center,
                                  style: TextStyle(
                                    fontSize: 14,
                                    color: isDark ? Colors.white : const Color(0xFF0F172A),
                                  ),
                                  decoration: InputDecoration(
                                    isDense: true,
                                    hintText: _activeMainTab == 1
                                        ? 'Tìm kiếm trong hộp thư...'
                                        : 'Tìm kiếm cuộc trò chuyện...',
                                    hintStyle: TextStyle(
                                      fontSize: 13.5,
                                      color: isDark
                                          ? Colors.white38
                                          : const Color(0xFF94A3B8),
                                    ),
                                    prefixIcon: Icon(
                                      LucideIcons.search,
                                      size: 17,
                                      color: isDark
                                          ? Colors.white54
                                          : const Color(0xFF94A3B8),
                                    ),
                                    prefixIconConstraints: const BoxConstraints(
                                      minWidth: 38,
                                      minHeight: 40,
                                    ),
                                    suffixIcon: _isSearchingRemote
                                        ? Padding(
                                            padding: const EdgeInsets.all(11),
                                            child: SizedBox(
                                              width: 14,
                                              height: 14,
                                              child: CircularProgressIndicator(
                                                strokeWidth: 2,
                                                color: ChatV2Colors.accent(isDark),
                                              ),
                                            ),
                                          )
                                        : (_searchQuery.isNotEmpty
                                            ? IconButton(
                                                icon: const Icon(LucideIcons.x, size: 15),
                                                color: isDark
                                                    ? Colors.white54
                                                    : const Color(0xFF94A3B8),
                                                onPressed: () => _clearSearch(),
                                              )
                                            : null),
                                    suffixIconConstraints: const BoxConstraints(
                                      minWidth: 34,
                                      minHeight: 40,
                                    ),
                                    border: InputBorder.none,
                                    enabledBorder: InputBorder.none,
                                    focusedBorder: InputBorder.none,
                                    contentPadding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 8,
                                    ),
                                  ),
                                ),
                              ),
                            )
                          : const SizedBox.shrink(),
                    ),
                    const SizedBox(height: 10),
                    // ── 2. Tầng 1: Main Tab Switcher (Hội thoại vs Hộp thư Odoo) ──
                    Builder(
                      builder: (context) {
                        final unreadCount = ref.watch(chatV2TotalUnreadProvider);
                        final inboxCount = inboxState.inboxTotal > 0
                            ? inboxState.inboxTotal
                            : inboxState.inboxItems.length;

                        return _buildMainTabSwitcher(
                          isDark: isDark,
                          unreadCount: unreadCount,
                          inboxCount: inboxCount,
                        );
                      },
                    ),
                    const SizedBox(height: 10),

                    // ── 3. Tầng 2: Sub-Navigation theo Tab chính ─────────────
                    if (_activeMainTab == 0)
                      // Tầng 2A: Horizontal Filter Chips (Chỉ lọc kênh trò chuyện)
                      Builder(
                        builder: (context) {
                          final channels = channelsAsync.valueOrNull ?? ChatV2ChannelLocalCache.cached;
                          final unreadCount = ref.watch(chatV2TotalUnreadProvider);
                          final channelsNotifier = ref.watch(chatV2ChannelsProvider.notifier);
                          final channelsMeta = channelsNotifier.channelsMeta;
                          final hasMore = channelsNotifier.hasMore;

                          // Thống kê số lượng theo dynamic category từ backend/metadata
                          final categoryCounts = <String, int>{};
                          final categoryLabels = <String, String>{};
                          for (final c in channels) {
                            final cat = c.effectiveCategory;
                            if (c.channelType == 'ai_chat' || cat == 'ai_chat') continue;
                            categoryCounts[cat] = (categoryCounts[cat] ?? 0) + 1;
                            categoryLabels[cat] = c.effectiveCategoryLabel;
                          }
                          if (channelsMeta != null && channelsMeta.categoryCounts.isNotEmpty) {
                            channelsMeta.categoryCounts.forEach((cat, metaCount) {
                              if (cat == 'ai_chat') return;
                              if (metaCount > 0 && !categoryCounts.containsKey(cat)) {
                                categoryCounts[cat] = metaCount;
                              }
                            });
                          }
                          if (channelsMeta != null && channelsMeta.categoryLabels.isNotEmpty) {
                            channelsMeta.categoryLabels.forEach((cat, label) {
                              if (cat != 'ai_chat' && label.isNotEmpty) {
                                categoryLabels[cat] = label;
                              }
                            });
                          }

                          int countForCategory(String cat) {
                            final metaCount = channelsMeta?.categoryCounts[cat];
                            if (metaCount != null) return metaCount;
                            return categoryCounts[cat] ?? 0;
                          }

                          final availableCats = (channelsMeta?.availableCategories ?? const <String>[])
                              .where((cat) => cat.isNotEmpty && cat != 'ai_chat')
                              .toSet();
                          final useDynamicAvailable = !isPortal && availableCats.isNotEmpty;

                          // Thứ tự hiển thị danh mục chuẩn kế thừa từ Discuss Web vuahethong.net
                          final orderedCategories = <String>[];
                          const standardOrder = ['chat', 'channel', 'zalo', 'zalo_oa', 'livechat'];
                          if (useDynamicAvailable) {
                            for (final cat in standardOrder) {
                              if (availableCats.contains(cat)) {
                                orderedCategories.add(cat);
                              }
                            }
                            for (final cat in availableCats) {
                              if (!orderedCategories.contains(cat)) {
                                orderedCategories.add(cat);
                              }
                            }
                          } else {
                            for (final cat in standardOrder) {
                              if (cat == 'chat' || cat == 'channel') {
                                if (countForCategory(cat) > 0 || !isPortal) {
                                  orderedCategories.add(cat);
                                }
                              } else {
                                if (countForCategory(cat) > 0) {
                                  orderedCategories.add(cat);
                                }
                              }
                            }
                            for (final cat in categoryCounts.keys) {
                              if (cat == 'ai_chat' || orderedCategories.contains(cat)) continue;
                              if (countForCategory(cat) > 0) {
                                orderedCategories.add(cat);
                              }
                            }
                          }

                          String defaultCategoryLabel(String cat) {
                            switch (cat) {
                              case 'chat':
                                return 'Trò chuyện';
                              case 'channel':
                                return 'Kênh';
                              case 'zalo_oa':
                                return 'Zalo OA';
                              case 'zalo':
                                return 'Zalo';
                              case 'livechat':
                                return 'Hỗ trợ';
                              default:
                                return cat;
                            }
                          }

                          final int allDisplayNum = channelsMeta?.totalCount ?? channels.length;
                          final String? allCountText =
                              (channelsMeta?.totalCount == null &&
                                      hasMore &&
                                      channels.length >= kInitialChannelsLimit)
                                  ? '${channels.length}+'
                                  : null;
                          final int unreadChipCount =
                              (unreadCount > 0 || channelsMeta?.unreadChannelsCount == null)
                                  ? unreadCount
                                  : (channelsMeta!.unreadChannelsCount! +
                                          ChatV2ChannelLocalCache.unreadDeltaSinceMeta)
                                      .clamp(0, 1 << 30);

                          return SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            physics: const BouncingScrollPhysics(),
                            child: Row(
                              children: [
                                _buildChip(
                                  label: 'Tất cả',
                                  count: allDisplayNum,
                                  countText: allCountText,
                                  isSelected: _selectedFilterKey == null,
                                  isDark: isDark,
                                  onTap: () {
                                    setState(() => _selectedFilterKey = null);
                                    ref.read(chatV2ChannelsProvider.notifier).setUnreadTabActive(false);
                                  },
                                ),
                                const SizedBox(width: 8),
                                _buildChip(
                                  label: 'Chưa đọc',
                                  count: unreadChipCount,
                                  isSelected: _selectedFilterKey == 'unread',
                                  isDark: isDark,
                                  onTap: () {
                                    setState(() => _selectedFilterKey = 'unread');
                                    ref.read(chatV2ChannelsProvider.notifier).setUnreadTabActive(true);
                                    unawaited(_ensureUnreadChannelsLoaded());
                                  },
                                ),
                                for (final cat in orderedCategories) ...[
                                  const SizedBox(width: 8),
                                  _buildChip(
                                    label: categoryLabels[cat] ?? defaultCategoryLabel(cat),
                                    count: countForCategory(cat),
                                    isSelected: _selectedFilterKey == cat,
                                    isDark: isDark,
                                    onTap: () {
                                      setState(() => _selectedFilterKey = cat);
                                      ref.read(chatV2ChannelsProvider.notifier).setUnreadTabActive(false);
                                      final inRamCount = channels
                                          .where((c) => c.effectiveCategory == cat)
                                          .length;
                                      final metaCatCount =
                                          channelsMeta?.categoryCounts[cat];
                                      final shouldFetchCategory =
                                          !channelsNotifier.isCategoryFetched(cat) &&
                                              ((metaCatCount != null &&
                                                      inRamCount < metaCatCount) ||
                                                  (metaCatCount == null &&
                                                      hasMore &&
                                                      inRamCount < 15));
                                      if (shouldFetchCategory) {
                                        unawaited(
                                          ref
                                              .read(chatV2ChannelsProvider.notifier)
                                              .fetchCategoryChannels(cat),
                                        );
                                      }
                                    },
                                  ),
                                ],
                              ],
                            ),
                          );
                        },
                      )
                    else
                      // Tầng 2B: 3-Segment Bar Odoo Mailbox
                      _buildInboxSegmentBar(
                        inboxState: inboxState,
                        isDark: isDark,
                      ),
              ],
            ),
          ),

          // ── Warning Banner: Cơ sở dữ liệu chưa cài module vmobile ───────
          if (!hasVMobile && !_dismissedVMobileWarning)
            Container(
              margin: const EdgeInsets.fromLTRB(16, 12, 16, 4),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
              decoration: BoxDecoration(
                color: const Color(0xFFFEF2F2),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: const Color(0xFFFCA5A5),
                  width: 1.0,
                ),
              ),
              child: Row(
                children: [
                  Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                      color: const Color(0xFFEF4444).withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(9),
                    ),
                    child: const Icon(
                      LucideIcons.alertTriangle,
                      color: Color(0xFFEF4444),
                      size: 17,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Chưa cài đặt module vmobile',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF991B1B),
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Cơ sở dữ liệu "$currentDbName" chưa cài module vmobile. Tất cả các tính năng không thể sử dụng được.',
                          style: const TextStyle(
                            fontSize: 11.5,
                            color: Color(0xFFB91C1C),
                            height: 1.25,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(LucideIcons.x, size: 16, color: Color(0xFF991B1B)),
                    onPressed: () => setState(() => _dismissedVMobileWarning = true),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(
                      minWidth: ChatV2Spacing.minTouchTarget,
                      minHeight: ChatV2Spacing.minTouchTarget,
                    ),
                    splashRadius: 20,
                  ),
                ],
              ),
            ),

          // ── 4. Content: Hộp thư đến Discuss Native hoặc Danh sách Kênh ─
          if (_activeMainTab == 1)
            Expanded(
              child: ChatV2InboxTab(
                tabType: inboxState.activeTab,
                searchQuery: _searchQuery,
              ),
            )
          else
            Expanded(
              child: RefreshIndicator(
                color: ChatV2Colors.accent(isDark),
                onRefresh: () async {
                  if (mounted) setState(() => _isPullRefreshing = true);
                  try {
                    await ref
                        .read(chatV2ChannelsProvider.notifier)
                        .refresh(activeCategory: _selectedFilterKey);
                    if (_selectedFilterKey == 'unread') {
                      await _ensureUnreadChannelsLoaded(force: true);
                    }
                  } finally {
                    if (mounted) setState(() => _isPullRefreshing = false);
                  }
                },
                child: Builder(
                builder: (context) {
                  final hasCachedOrData = (channelsAsync.valueOrNull?.isNotEmpty ?? false) ||
                      ChatV2ChannelLocalCache.cached.isNotEmpty;

                  if (!hasVMobile && !hasCachedOrData) {
                    return Center(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 16),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 64,
                              height: 64,
                              decoration: BoxDecoration(
                                color: ChatV2Colors.danger.withValues(alpha: 0.1),
                                shape: BoxShape.circle,
                              ),
                              child: const Icon(
                                LucideIcons.slash,
                                size: 32,
                                color: ChatV2Colors.danger,
                              ),
                            ),
                            const SizedBox(height: ChatV2Spacing.lg),
                            Text(
                              'Tính năng chưa khả dụng',
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                                color: ChatV2Colors.textPrimary(isDark),
                              ),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              'Cơ sở dữ liệu "$currentDbName" chưa cài module vmobile nên tất cả các tính năng không thể sử dụng được.',
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                fontSize: 13,
                                color: Colors.grey,
                                height: 1.4,
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  }

                  if (!hasCachedOrData && (channelsAsync.isLoading || syncStatus == ChatV2SyncStatus.connecting)) {
                    return _buildChannelListSkeleton(isDark);
                  }

                  if (!hasCachedOrData && channelsAsync.hasError) {
                    final error = channelsAsync.error;
                    return Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(LucideIcons.alertCircle,
                                size: 44, color: Colors.redAccent),
                            const SizedBox(height: 12),
                            Text(
                              'Không thể tải danh sách hội thoại',
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                                color:
                                    isDark ? Colors.white : const Color(0xFF0F172A),
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              error.toString(),
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                  fontSize: 13, color: Colors.grey),
                            ),
                            const SizedBox(height: 16),
                            ElevatedButton.icon(
                              onPressed: () => ref
                                  .read(chatV2ChannelsProvider.notifier)
                                  .refresh(activeCategory: _selectedFilterKey),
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
                      ),
                    );
                  }

                  final rawChannels = channelsAsync.valueOrNull ??
                      ChatV2ChannelLocalCache.cached;
                  final initialChannels = (_searchQuery.isNotEmpty && _searchResults.isNotEmpty)
                      ? {for (final c in [..._searchResults, ...rawChannels]) c.id: c}.values.toList()
                      : rawChannels;

                  // [B.19.2] Client-side Defensive Deduplication cho cả nhân viên trực ca và khách hàng Portal
                  List<ChatV2Channel> channels = initialChannels;
                  if (initialChannels.isNotEmpty) {
                    final dedupMap = <String, ChatV2Channel>{};
                    final nonLivechat = <ChatV2Channel>[];

                    for (final ch in initialChannels) {
                      final isLc = ch.channelType == 'livechat' || ch.isCskhChannel;
                      if (isLc) {
                        final cName = (ch.directPartnerName ?? ch.name.split('•').first).trim().toLowerCase();
                        final dName = (ch.livechatChannelName ?? (ch.name.contains('•') ? ch.name.split('•').last : ch.name)).trim().toLowerCase();
                        // [B.19.2] Với Portal gom theo phòng ban 'portal::$dName', với nhân viên gom theo '$cName::$dName'
                        final key = isPortal ? 'portal::$dName' : '$cName::$dName';

                        if (dedupMap.containsKey(key)) {
                          final exist = dedupMap[key]!;
                          bool replace = false;
                          if (ch.isLivechatActive && !exist.isLivechatActive) {
                            replace = true;
                          } else if (ch.isLivechatActive == exist.isLivechatActive) {
                            final chDate = ch.lastMessageDate ?? DateTime.fromMillisecondsSinceEpoch(0);
                            final exDate = exist.lastMessageDate ?? DateTime.fromMillisecondsSinceEpoch(0);
                            if (chDate.isAfter(exDate)) {
                              replace = true;
                            }
                          }
                          if (replace) {
                            dedupMap[key] = ch;
                          }
                        } else {
                          dedupMap[key] = ch;
                        }
                      } else {
                        nonLivechat.add(ch);
                      }
                    }
                    channels = [...nonLivechat, ...dedupMap.values];
                  }

                  // Lọc theo search query và filter index
                  final filtered = channels.where((c) {
                    if (c.channelType == 'ai_chat' || c.effectiveCategory == 'ai_chat') {
                      return false;
                    }
                    final cleanName = c.getCleanName(currentUserName, isPortal: isPortal);

                    if (_searchQuery.isNotEmpty) {
                      final qRaw = _searchQuery.replaceAll('#', '').trim();
                      final matchCleanName = containsVietnameseQuery(cleanName.replaceAll('#', ''), qRaw);
                      final matchRawName = containsVietnameseQuery(c.displayName.replaceAll('#', ''), qRaw);
                      final matchMsg = containsVietnameseQuery(c.lastMessage ?? '', qRaw);
                      final matchMembers = c.memberNames.any((m) => containsVietnameseQuery(m, qRaw));
                      final matchDirect = containsVietnameseQuery(c.directPartnerName ?? '', qRaw);

                      if (!matchCleanName && !matchRawName && !matchMsg && !matchMembers && !matchDirect) {
                        return false;
                      }
                    }

                    if (_selectedFilterKey != null) {
                      if (_selectedFilterKey == 'unread') {
                        // 'unread': Chưa đọc
                        final cachedMsgs = ChatV2MessageLocalCache.get(c.id);
                        final isMine = (c.lastMessageAuthorId != null && c.lastMessageAuthorId!.isNotEmpty)
                            ? c.isLastMessageFromMe(
                                currentUserName: currentUserName,
                                currentPartnerId: currentPartnerId,
                                currentUserId: currentUserId,
                              )
                            : ((cachedMsgs != null && cachedMsgs.isNotEmpty)
                                ? ((currentPartnerId != null && cachedMsgs.first.authorId == currentPartnerId) ||
                                   (currentUserId != null && cachedMsgs.first.authorId == currentUserId))
                                : c.isLastMessageFromMe(
                                    currentUserName: currentUserName,
                                    currentPartnerId: currentPartnerId,
                                    currentUserId: currentUserId,
                                  ));

                        // Nếu chưa có tin nhắn nào trong phòng -> Không hiển thị ở Chưa đọc
                        if (c.lastMessage == null || c.lastMessage!.trim().isEmpty) {
                          final cachedMsgs = ChatV2MessageLocalCache.get(c.id);
                          if (cachedMsgs == null || cachedMsgs.isEmpty) return false;
                        }

                        // Nếu tin nhắn cuối do chính mình gửi -> Chắc chắn KHÔNG nằm trong tab Chưa đọc
                        if (isMine) return false;

                        final readNotifier =
                            ref.watch(chatV2ReadStateProvider.notifier);
                        final isUnread = readNotifier.isChannelUnread(
                          channelId: c.id,
                          serverUnreadCount: c.unreadCount,
                          lastMessageDate: c.lastMessageDate,
                        );
                        if (!isUnread) return false;
                      } else {
                        // Lọc theo Category động từ server (chat, channel, zalo_oa, zalo, livechat...)
                        if (c.effectiveCategory != _selectedFilterKey) {
                          return false;
                        }
                      }
                    }
                    return true;
                  }).toList();

                  // Sắp xếp các đoạn chat:
                  // 1. Nhóm Ghim luôn cố định ở trên đầu theo đúng thứ tự ghim (1, 2, 3, 4, 5)
                  // 2. Nhóm không ghim sắp xếp theo thời gian tin nhắn mới nhất
                  filtered.sort((a, b) {
                    final aPinned = ChatV2ChannelLocalCache.isUserPinned(a.id);
                    final bPinned = ChatV2ChannelLocalCache.isUserPinned(b.id);
                    if (aPinned && !bPinned) return -1;
                    if (!aPinned && bPinned) return 1;
                    if (aPinned && bPinned) {
                      final idxA = ChatV2ChannelLocalCache.getPinnedIndex(a.id);
                      final idxB = ChatV2ChannelLocalCache.getPinnedIndex(b.id);
                      return idxA.compareTo(idxB);
                    }

                    if (a.lastMessageDate == null && b.lastMessageDate == null) {
                      final aId = int.tryParse(a.id) ?? 0;
                      final bId = int.tryParse(b.id) ?? 0;
                      return bId.compareTo(aId);
                    }
                    if (a.lastMessageDate == null) return 1;
                    if (b.lastMessageDate == null) return -1;
                    return b.lastMessageDate!.compareTo(a.lastMessageDate!);
                  });

                  final Widget listContent;
                  if (filtered.isEmpty && _searchQuery.isNotEmpty && _isSearchingRemote) {
                    listContent = ListView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      children: [
                        SizedBox(
                            height: MediaQuery.of(context).size.height * 0.22),
                        Center(
                          child: CircularProgressIndicator(
                            color: ChatV2Colors.accent(isDark),
                          ),
                        ),
                        const SizedBox(height: 16),
                        Text(
                          'Đang tìm kiếm cuộc trò chuyện...',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w500,
                            color: isDark ? Colors.white70 : const Color(0xFF64748B),
                          ),
                        ),
                      ],
                    );
                  } else if (filtered.isEmpty &&
                      _selectedFilterKey == 'unread' &&
                      _isFetchingUnread &&
                      _searchQuery.isEmpty) {
                    listContent = ListView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      children: [
                        SizedBox(
                            height: MediaQuery.of(context).size.height * 0.22),
                        Center(
                          child: CircularProgressIndicator(
                            color: ChatV2Colors.accent(isDark),
                          ),
                        ),
                        const SizedBox(height: 16),
                        Text(
                          'Đang tải tin nhắn chưa đọc...',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w500,
                            color: isDark ? Colors.white70 : const Color(0xFF64748B),
                          ),
                        ),
                      ],
                    );
                  } else if (filtered.isEmpty) {
                    final String emptyMessage;
                    if (_searchQuery.isNotEmpty) {
                      emptyMessage = 'Không tìm thấy cuộc trò chuyện nào';
                    } else if (_selectedFilterKey == 'unread') {
                      emptyMessage = 'Không có tin nhắn chưa đọc';
                    } else if (_selectedFilterKey == 'chat') {
                      emptyMessage = 'Chưa có cuộc trò chuyện trực tiếp nào';
                    } else if (_selectedFilterKey == 'channel') {
                      emptyMessage = 'Chưa có kênh hoặc nhóm thảo luận nào';
                    } else if (_selectedFilterKey == 'zalo_oa') {
                      emptyMessage = 'Chưa có cuộc trò chuyện Zalo OA nào';
                    } else if (_selectedFilterKey == 'zalo') {
                      emptyMessage = 'Chưa có cuộc trò chuyện Zalo cá nhân nào';
                    } else if (_selectedFilterKey == 'livechat') {
                      emptyMessage = 'Chưa có phiên hỗ trợ trực tuyến nào';
                    } else if (_selectedFilterKey != null) {
                      emptyMessage = 'Chưa có cuộc trò chuyện nào trong danh mục này';
                    } else {
                      emptyMessage = 'Chưa có cuộc trò chuyện nào';
                    }

                    listContent = ListView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      children: [
                        SizedBox(
                            height: MediaQuery.of(context).size.height * 0.18),
                        Center(
                          child: Container(
                            width: 68,
                            height: 68,
                            decoration: BoxDecoration(
                              color: isDark
                                  ? Colors.white10
                                  : const Color(0xFFF1F5F9),
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(
                              LucideIcons.messageSquareDashed,
                              size: 32,
                              color: Colors.grey,
                            ),
                          ),
                        ),
                        const SizedBox(height: 16),
                        Text(
                          emptyMessage,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                            color: isDark ? Colors.white70 : const Color(0xFF64748B),
                          ),
                        ),
                        if (_searchQuery.isNotEmpty) ...[
                          const SizedBox(height: 8),
                          Center(
                            child: TextButton(
                              onPressed: () => _clearSearch(),
                              child: Text(
                                'Xóa tìm kiếm',
                                style: TextStyle(color: ChatV2Colors.accent(isDark)),
                              ),
                            ),
                          ),
                        ],
                      ],
                    );
                  } else {
                    final channelsNotifier = ref.watch(chatV2ChannelsProvider.notifier);
                    final hasMore = channelsNotifier.hasMore;
                    final isLoadingMore = channelsNotifier.isLoadingMore;
                    final isFiltered = _searchQuery.isNotEmpty || _selectedFilterKey != null;

                    // Phân nhóm cuộc trò chuyện: Đã ghim và Thông thường
                    final pinnedChannels = filtered
                        .where((c) => ChatV2ChannelLocalCache.isUserPinned(c.id))
                        .toList();
                    final regularChannels = filtered
                        .where((c) => !ChatV2ChannelLocalCache.isUserPinned(c.id))
                        .toList();
                    final showSections = _searchQuery.isEmpty && pinnedChannels.isNotEmpty;

                    final entries = <_ChatListEntry>[];
                    if (showSections) {
                      entries.add(_ChatSectionHeaderEntry(
                        title: 'Đã ghim',
                        icon: LucideIcons.pin,
                        count: pinnedChannels.length,
                      ));
                      for (final ch in pinnedChannels) {
                        entries.add(_ChatChannelEntry(channel: ch, isPinned: true));
                      }

                      if (regularChannels.isNotEmpty) {
                        entries.add(_ChatSectionHeaderEntry(
                          title: 'Tất cả cuộc trò chuyện',
                          icon: LucideIcons.messagesSquare,
                          count: regularChannels.length,
                        ));
                        for (final ch in regularChannels) {
                          entries.add(_ChatChannelEntry(channel: ch, isPinned: false));
                        }
                      }
                    } else {
                      for (final ch in filtered) {
                        entries.add(_ChatChannelEntry(
                          channel: ch,
                          isPinned: ChatV2ChannelLocalCache.isUserPinned(ch.id),
                        ));
                      }
                    }

                    if (!isFiltered) {
                      if (isLoadingMore) {
                        entries.add(const _ChatLoadingMoreEntry());
                      } else if (!hasMore && filtered.length >= 40) {
                        entries.add(_ChatAllLoadedEntry(filtered.length));
                      }
                    }

                    listContent = ListView.separated(
                      controller: _scrollController,
                      physics: const AlwaysScrollableScrollPhysics(),
                      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                      addRepaintBoundaries: true,
                      addAutomaticKeepAlives: false,
                      itemCount: entries.length,
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      separatorBuilder: (_, index) {
                        final current = entries[index];
                        final next = index + 1 < entries.length ? entries[index + 1] : null;
                        if (current is _ChatSectionHeaderEntry || next is _ChatSectionHeaderEntry) {
                          return const SizedBox.shrink();
                        }
                        if (current is _ChatLoadingMoreEntry || current is _ChatAllLoadedEntry) {
                          return const SizedBox.shrink();
                        }
                        return Divider(
                          height: 1,
                          indent: 76,
                          endIndent: 16,
                          color: isDark
                              ? Colors.white.withValues(alpha: 0.06)
                              : const Color(0xFFE2E8F0).withValues(alpha: 0.7),
                        );
                      },
                      itemBuilder: (context, index) {
                        final entry = entries[index];
                        switch (entry) {
                          case _ChatSectionHeaderEntry():
                            return Container(
                              padding: const EdgeInsets.fromLTRB(
                                ChatV2Spacing.lg,
                                ChatV2Spacing.md,
                                ChatV2Spacing.lg,
                                ChatV2Spacing.xs + 2,
                              ),
                              color: ChatV2Colors.canvas(isDark),
                              child: Row(
                                children: [
                                  Icon(
                                    entry.icon,
                                    size: 13,
                                    color: ChatV2Colors.textMuted(isDark),
                                  ),
                                  const SizedBox(width: 6),
                                  Text(
                                    '${entry.title} · ${entry.count}',
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                      color: ChatV2Colors.textMuted(isDark),
                                    ),
                                  ),
                                ],
                              ),
                            );
                          case _ChatChannelEntry():
                            return _ChannelListItem(
                              key: ValueKey(entry.channel.id),
                              channel: entry.channel,
                              currentUserName: currentUserName,
                              currentPartnerId: currentPartnerId,
                              currentUserId: currentUserId,
                            );
                          case _ChatLoadingMoreEntry():
                            return const Center(
                              child: Padding(
                                padding: EdgeInsets.symmetric(vertical: 16),
                                child: SizedBox(
                                  width: 22,
                                  height: 22,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    valueColor: AlwaysStoppedAnimation<Color>(Color(0xFF00C83A)),
                                  ),
                                ),
                              ),
                            );
                          case _ChatAllLoadedEntry():
                            return Center(
                              child: Padding(
                                padding: const EdgeInsets.symmetric(vertical: 16),
                                child: Text(
                                  'Đã hiển thị tất cả cuộc trò chuyện (${entry.totalCount})',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: isDark ? Colors.white38 : const Color(0xFF94A3B8),
                                  ),
                                ),
                              ),
                            );
                        }
                      },
                    );
                  }

                  final effectiveSyncStatus = (_isPullRefreshing &&
                          syncStatus == ChatV2SyncStatus.connecting)
                      ? ChatV2SyncStatus.synced
                      : syncStatus;
                  return Column(
                    children: [
                      ChatV2SyncStatusBanner(
                        status: effectiveSyncStatus,
                        isDark: isDark,
                        onRetry: () => ref
                            .read(chatV2ChannelsProvider.notifier)
                            .resumeRefresh(),
                      ),
                      Expanded(child: listContent),
                    ],
                  );
                },
              ),
            ),
          ),
        ],
      ),
          ),
        ),
        ),
      ),
    );
  }

  Widget _buildChip({
    required String label,
    required int count,
    String? countText,
    required bool isSelected,
    required bool isDark,
    required VoidCallback onTap,
  }) {
    const activeBg = ChatV2Colors.accentSolid;
    final inactiveBg = ChatV2Colors.surfaceSubtle(isDark);
    final borderColor = isSelected
        ? ChatV2Colors.accentSolid
        : ChatV2Colors.border(isDark);
    final effectiveCountText = (countText != null && countText.isNotEmpty)
        ? countText
        : count.toString();

    return Material(
      color: isSelected ? activeBg : inactiveBg,
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: borderColor, width: 0.8),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
                  color: isSelected
                      ? Colors.white
                      : ChatV2Colors.textSecondary(isDark),
                ),
              ),
              if (count > 0 || (countText != null && countText.isNotEmpty)) ...[
                const SizedBox(width: 6),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                  decoration: BoxDecoration(
                    color: isSelected
                        ? Colors.white.withValues(alpha: 0.22)
                        : ChatV2Colors.border(isDark).withValues(alpha: isDark ? 0.45 : 0.6),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    effectiveCountText,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: isSelected
                          ? Colors.white
                          : ChatV2Colors.textMuted(isDark),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildMainTabSwitcher({
    required bool isDark,
    required int unreadCount,
    required int inboxCount,
  }) {
    return Container(
      height: 42,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: ChatV2Colors.surfaceSubtle(isDark),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: ChatV2Colors.border(isDark),
          width: 0.8,
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: _buildMainTabButton(
              icon: LucideIcons.messagesSquare,
              label: 'Hội thoại',
              count: unreadCount,
              badgeColor: ChatV2Colors.danger,
              isSelected: _activeMainTab == 0,
              isDark: isDark,
              onTap: () => setState(() => _activeMainTab = 0),
            ),
          ),
          const SizedBox(width: ChatV2Spacing.xs),
          Expanded(
            child: _buildMainTabButton(
              icon: LucideIcons.inbox,
              label: 'Hộp thư hệ thống',
              count: inboxCount,
              badgeColor: ChatV2Colors.danger,
              isSelected: _activeMainTab == 1,
              isDark: isDark,
              onTap: () => setState(() => _activeMainTab = 1),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMainTabButton({
    required IconData icon,
    required String label,
    required int count,
    required Color badgeColor,
    required bool isSelected,
    required bool isDark,
    required VoidCallback onTap,
  }) {
    final activeBg = ChatV2Colors.surface(isDark);

    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(9),
      child: InkWell(
        borderRadius: BorderRadius.circular(9),
        onTap: onTap,
        child: AnimatedContainer(
          duration: ChatV2Motion.normal,
          curve: ChatV2Motion.enter,
          padding: const EdgeInsets.symmetric(horizontal: 4),
          decoration: BoxDecoration(
            color: isSelected ? activeBg : Colors.transparent,
            borderRadius: BorderRadius.circular(9),
            border: isSelected
                ? Border.all(
                    color: ChatV2Colors.border(isDark),
                    width: 0.8,
                  )
                : null,
          ),
          alignment: Alignment.center,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: 15,
                color: isSelected
                    ? ChatV2Colors.info(isDark)
                    : ChatV2Colors.textMuted(isDark),
              ),
              const SizedBox(width: 5),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                    color: isSelected
                        ? ChatV2Colors.textPrimary(isDark)
                        : ChatV2Colors.textMuted(isDark),
                  ),
                ),
              ),
              if (count > 0) ...[
                const SizedBox(width: 4),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                  decoration: BoxDecoration(
                    color: isSelected
                        ? badgeColor
                        : badgeColor.withValues(alpha: 0.85),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    count > 99 ? '99+' : count.toString(),
                    style: const TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      fontFeatures: [FontFeature.tabularFigures()],
                      color: Colors.white,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildInboxSegmentBar({
    required ChatV2InboxState inboxState,
    required bool isDark,
  }) {
    final activeTab = inboxState.activeTab;
    final inboxCount = inboxState.inboxTotal > 0
        ? inboxState.inboxTotal
        : inboxState.inboxItems.length;

    return Row(
      children: [
        Expanded(
          child: _buildSubTabItem(
            icon: LucideIcons.inbox,
            label: 'Cần xử lý',
            count: inboxCount,
            badgeColor: const Color(0xFFEF4444),
            isSelected: activeTab == ChatV2InboxTabType.inbox,
            isDark: isDark,
            onTap: () => ref
                .read(chatV2InboxControllerProvider.notifier)
                .switchTab(ChatV2InboxTabType.inbox),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _buildSubTabItem(
            icon: LucideIcons.star,
            label: 'Đã gắn sao',
            count: inboxState.starredItems.length,
            badgeColor: const Color(0xFFF59E0B),
            isSelected: activeTab == ChatV2InboxTabType.starred,
            isDark: isDark,
            onTap: () => ref
                .read(chatV2InboxControllerProvider.notifier)
                .switchTab(ChatV2InboxTabType.starred),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _buildSubTabItem(
            icon: LucideIcons.clock,
            label: 'Lịch sử',
            count: inboxState.historyItems.length,
            badgeColor: const Color(0xFF64748B),
            isSelected: activeTab == ChatV2InboxTabType.history,
            isDark: isDark,
            onTap: () => ref
                .read(chatV2InboxControllerProvider.notifier)
                .switchTab(ChatV2InboxTabType.history),
          ),
        ),
      ],
    );
  }

  Widget _buildSubTabItem({
    required IconData icon,
    required String label,
    required int count,
    required Color badgeColor,
    required bool isSelected,
    required bool isDark,
    required VoidCallback onTap,
  }) {
    final activeBg = isDark ? const Color(0xFF1E293B) : Colors.white;
    final inactiveBg = isDark ? Colors.white.withValues(alpha: 0.05) : const Color(0xFFF8FAFC);
    const activeBorder = Color(0xFF0077CD);
    final inactiveBorder = isDark ? Colors.white10 : const Color(0xFFE2E8F0);

    return Material(
      color: isSelected ? activeBg : inactiveBg,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 7.5, horizontal: 4),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: isSelected ? activeBorder : inactiveBorder,
              width: isSelected ? 1.2 : 0.8,
            ),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                icon,
                size: 13.5,
                color: isSelected
                    ? ChatV2Colors.info(isDark)
                    : ChatV2Colors.textMuted(isDark),
              ),
              const SizedBox(width: 4),
              Flexible(
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                    color: isSelected
                        ? (isDark ? Colors.white : const Color(0xFF0F172A))
                        : (isDark ? Colors.white60 : const Color(0xFF64748B)),
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (count > 0) ...[
                const SizedBox(width: 4),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 4.5, vertical: 1),
                  decoration: BoxDecoration(
                    color: badgeColor,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    count > 99 ? '99+' : count.toString(),
                    style: const TextStyle(
                      fontSize: 9.5,
                      fontWeight: FontWeight.w700,
                      fontFeatures: [FontFeature.tabularFigures()],
                      color: Colors.white,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildChannelListSkeleton(bool isDark) {
    final skeletonColor = ChatV2Colors.surfaceSubtle(isDark);
    return ListView.separated(
      physics: const NeverScrollableScrollPhysics(),
      padding: const EdgeInsets.symmetric(vertical: 8),
      itemCount: 7,
      separatorBuilder: (_, _) => Divider(
        height: 1,
        indent: 76,
        endIndent: 16,
        color: ChatV2Colors.border(isDark).withValues(alpha: 0.5),
      ),
      itemBuilder: (_, index) {
        final titleWidth = 120.0 + ((index * 29) % 70);
        final subWidth = 170.0 + ((index * 37) % 80);
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
          child: Row(
            children: [
              Container(
                width: 50,
                height: 50,
                decoration: BoxDecoration(
                  color: skeletonColor,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Container(
                          width: titleWidth,
                          height: 14,
                          decoration: BoxDecoration(
                            color: skeletonColor,
                            borderRadius: BorderRadius.circular(7),
                          ),
                        ),
                        Container(
                          width: 36,
                          height: 10,
                          decoration: BoxDecoration(
                            color: skeletonColor,
                            borderRadius: BorderRadius.circular(5),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Container(
                      width: subWidth,
                      height: 12,
                      decoration: BoxDecoration(
                        color: skeletonColor,
                        borderRadius: BorderRadius.circular(6),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

sealed class _ChatListEntry {
  const _ChatListEntry();
}

class _ChatSectionHeaderEntry extends _ChatListEntry {
  final String title;
  final IconData icon;
  final int count;
  const _ChatSectionHeaderEntry({
    required this.title,
    required this.icon,
    required this.count,
  });
}

class _ChatChannelEntry extends _ChatListEntry {
  final ChatV2Channel channel;
  final bool isPinned;
  const _ChatChannelEntry({
    required this.channel,
    this.isPinned = false,
  });
}

class _ChatLoadingMoreEntry extends _ChatListEntry {
  const _ChatLoadingMoreEntry();
}

class _ChatAllLoadedEntry extends _ChatListEntry {
  final int totalCount;
  const _ChatAllLoadedEntry(this.totalCount);
}

class _ChannelListItem extends ConsumerWidget {
  final ChatV2Channel channel;
  final String? currentUserName;
  final String? currentPartnerId;
  final String? currentUserId;

  const _ChannelListItem({
    super.key,
    required this.channel,
    required this.currentUserName,
    this.currentPartnerId,
    this.currentUserId,
  });

  // Bảng màu gradient pastel sinh động phân bổ theo tên người dùng
  static const _avatarGradients = [
    [Color(0xFF3B82F6), Color(0xFF2563EB)], // Blue
    [Color(0xFF10B981), Color(0xFF059669)], // Emerald
    [Color(0xFF8B5CF6), Color(0xFF7C3AED)], // Purple
    [Color(0xFFF59E0B), Color(0xFFD97706)], // Amber
    [Color(0xFFEC4899), Color(0xFFDB2777)], // Pink
    [Color(0xFF06B6D4), Color(0xFF0891B2)], // Cyan
    [Color(0xFFF97316), Color(0xFFEA580C)], // Orange
    [Color(0xFF14B8A6), Color(0xFF0D9488)], // Teal
  ];

  List<Color> _getAvatarGradient(String name) {
    if (name.isEmpty) return _avatarGradients[0];
    final hash = name.codeUnits.fold(0, (acc, c) => acc + c);
    return _avatarGradients[hash % _avatarGradients.length];
  }

  static String _getShortAuthorName(String fullName) {
    var clean = fullName.trim();
    if (clean.isEmpty) return '';

    // 1. Nếu tên có định dạng "Họ, Tên" (Odoo style: "Chau, Le Ba" -> "Chau")
    if (clean.contains(',')) {
      final parts = clean.split(',').map((s) => s.trim()).where((s) => s.isNotEmpty).toList();
      if (parts.isNotEmpty) return parts.first;
    }

    // 2. Bóc tách an toàn các cụm mở rộng trong ngoặc đơn như "(Kinh Doanh)" hoặc "(Internal)"
    final stripped = clean.replaceAll(RegExp(r'\s*\([^)]*\)'), '').trim();
    if (stripped.isNotEmpty) {
      clean = stripped;
    } else {
      // Trường hợp chuỗi chỉ gồm mỗi ngoặc đơn (VD: "(Kinh Doanh)")
      clean = clean.replaceAll(RegExp(r'[()]'), '').trim();
    }

    // 3. Loại bỏ mọi ký tự ngoặc đơn thừa còn sót để chống tuyệt đối lỗi "Doanh):"
    clean = clean.replaceAll(RegExp(r'[()]'), '').trim();

    // 4. Nếu là chức danh / role nhiều từ (VD: "Sales Engineer", "Kỹ thuật", "Admin", "OdooBot")
    final lower = clean.toLowerCase();
    if (lower.startsWith('sales') ||
        lower.startsWith('technical') ||
        lower.startsWith('kỹ thuật') ||
        lower.startsWith('kinh doanh') ||
        lower.startsWith('cskh') ||
        lower.startsWith('admin') ||
        lower.startsWith('bot') ||
        lower.startsWith('tư vấn')) {
      return clean;
    }

    // 5. Đối với họ tên người thông thường tiếng Việt (VD: "Nguyễn Văn Nam" -> "Nam")
    final words = clean.split(' ').where((s) => s.isNotEmpty).toList();
    if (words.length > 2) {
      return words.last;
    }
    return clean;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isPortal = ref.watch(authControllerProvider).valueOrNull?.isPortal ?? false;
    final cleanName = channel.getCleanName(currentUserName, isPortal: isPortal);
    final isGroup = channel.getActualIsGroup(currentUserName);
    final isLivechat = channel.isLivechat;
    final isTechSupport = isLivechat &&
        ((channel.livechatChannelName != null &&
            (channel.livechatChannelName!.toLowerCase().contains('technical') ||
             channel.livechatChannelName!.toLowerCase().contains('kỹ thuật'))) ||
         cleanName.toLowerCase().contains('technical') ||
         cleanName.toLowerCase().contains('kỹ thuật') ||
         channel.name.toLowerCase().contains('technical') ||
         channel.name.toLowerCase().contains('kỹ thuật'));
    final livechatColor = isTechSupport ? const Color(0xFF0077CD) : const Color(0xFF00CE2C);
    final livechatIcon = isTechSupport ? LucideIcons.wrench : LucideIcons.headphones;
    // Kiểm tra tin nhắn cuối từ channel hoặc từ cache tin nhắn
    final cachedMsgs = ChatV2MessageLocalCache.get(channel.id);
    String? effectiveLastMsg = (channel.lastMessage != null && channel.lastMessage!.isNotEmpty)
        ? channel.lastMessage
        : (cachedMsgs != null && cachedMsgs.isNotEmpty
            ? (cachedMsgs.first.content.isNotEmpty
                ? cachedMsgs.first.content
                : (cachedMsgs.first.attachments.isNotEmpty
                    ? _getAttachmentFallbackText(cachedMsgs.first.attachments.first)
                    : null))
            : null);

    // Ưu tiên thời gian của tin nhắn thực tế từ cache nếu có
    final effectiveLastDate = (cachedMsgs != null && cachedMsgs.isNotEmpty && cachedMsgs.first.createdAt != null)
        ? cachedMsgs.first.createdAt
        : channel.lastMessageDate;

    // Tìm kiếm trong cachedMsgs nếu effectiveLastMsg chưa có
    if ((effectiveLastMsg == null || effectiveLastMsg.trim().isEmpty) && cachedMsgs != null && cachedMsgs.isNotEmpty) {
      for (final m in cachedMsgs) {
        final c = m.content.trim().toLowerCase();
        if (c.contains('cuộc gọi') || c.contains('call duration') || c.contains('kéo dài trong') || m.content.startsWith('📞') || m.content.startsWith('❌')) {
          effectiveLastMsg = m.content;
          break;
        }
      }
    }

    final timeStr = effectiveLastDate != null
        ? _formatDate(effectiveLastDate)
        : '';
    final avatarGrad = _getAvatarGradient(cleanName);

    final isMine = (channel.lastMessageAuthorId != null && channel.lastMessageAuthorId!.isNotEmpty)
        ? channel.isLastMessageFromMe(
            currentUserName: currentUserName,
            currentPartnerId: currentPartnerId,
            currentUserId: currentUserId,
          )
        : ((cachedMsgs != null && cachedMsgs.isNotEmpty)
            ? ((currentPartnerId != null && cachedMsgs.first.authorId == currentPartnerId) ||
               (currentUserId != null && cachedMsgs.first.authorId == currentUserId))
            : channel.isLastMessageFromMe(
                currentUserName: currentUserName,
                currentPartnerId: currentPartnerId,
                currentUserId: currentUserId,
              ));

    // Watch riêng trạng thái seen của channel này để tự động cập nhật khi có trạng thái đọc mới
    ref.watch(chatV2ReadStateProvider.select((m) => m[channel.id]));
    final readNotifier = ref.watch(chatV2ReadStateProvider.notifier);
    final hasUnread = !isMine &&
        effectiveLastMsg != null &&
        effectiveLastMsg.trim().isNotEmpty &&
        readNotifier.isChannelUnread(
          channelId: channel.id,
          serverUnreadCount: channel.unreadCount,
          lastMessageDate: effectiveLastDate,
        );

    // Tự động phân giải avatar URL của đối phương
    const hasAvatarValue = ChatV2Channel.hasAvatarValue;
    final effectivePartnerId = currentPartnerId ?? odooApiClient.session?.partnerId?.toString();
    final effectiveUserId = currentUserId ?? odooApiClient.session?.uid.toString();

    String? resolvedAvatarUrl = hasAvatarValue(channel.avatarUrl) ? channel.avatarUrl : null;
    if (channel.channelType == 'livechat') {
      // Kênh livechat: Giữ nguyên avatarUrl từ backend (im_livechat.channel)
      resolvedAvatarUrl = hasAvatarValue(channel.avatarUrl) ? channel.avatarUrl : null;
    } else if (channel.isCskhChannel) {
      if (isPortal) {
        resolvedAvatarUrl = hasAvatarValue(channel.avatarUrl) ? channel.avatarUrl : null;
      } else {
        // Góc nhìn Sales/Kỹ thuật: Ưu tiên avatar của chính khách hàng Portal
        if (hasAvatarValue(channel.directPartnerAvatar)) {
          resolvedAvatarUrl = channel.directPartnerAvatar;
        } else if (resolvedAvatarUrl != null &&
            (resolvedAvatarUrl.contains('res.company') || resolvedAvatarUrl.contains('field=logo'))) {
          resolvedAvatarUrl = null; // Tránh hiển thị nhầm logo công ty cho khách hàng
        }
        if (!hasAvatarValue(resolvedAvatarUrl)) {
          final customerMember = channel.members.firstWhereOrNull((m) =>
              !m.isMe &&
              m.name.toLowerCase() != 'odoobot' &&
              m.name.toLowerCase() != 'bot' &&
              hasAvatarValue(m.avatarUrl));
          if (customerMember != null) {
            resolvedAvatarUrl = customerMember.avatarUrl;
          }
        }
      }
    } else if (channel.isAnyZalo) {
      resolvedAvatarUrl = channel.resolveZaloAvatarUrl(
        cleanName: cleanName,
        currentUserId: effectiveUserId,
        currentPartnerId: effectivePartnerId,
        cachedMessages: cachedMsgs?.map((m) => (
              isMine: m.isMine,
              authorId: m.authorId,
              authorName: m.authorName,
              authorAvatar: m.authorAvatar,
            )),
      );
    } else if (!hasAvatarValue(resolvedAvatarUrl)) {
      if (!isGroup && !channel.isChannel) {
        if (cachedMsgs != null && cachedMsgs.isNotEmpty) {
          final otherMsg = cachedMsgs.firstWhereOrNull((m) =>
              !m.isMine &&
              (effectivePartnerId == null || m.authorId?.toString() != effectivePartnerId) &&
              (effectiveUserId == null || m.authorId?.toString() != effectiveUserId) &&
              hasAvatarValue(m.authorAvatar));
          if (otherMsg != null) {
            resolvedAvatarUrl = otherMsg.authorAvatar;
          }
        }
        if (!hasAvatarValue(resolvedAvatarUrl)) {
          final otherMember = channel.members.firstWhereOrNull((m) =>
              !m.isMe &&
              (effectivePartnerId == null || m.id != effectivePartnerId) &&
              (effectiveUserId == null || m.id != effectiveUserId) &&
              (currentUserName == null || !ChatV2Channel.matchesUser(m.name, currentUserName)) &&
              hasAvatarValue(m.avatarUrl));
          if (otherMember != null) {
            resolvedAvatarUrl = otherMember.avatarUrl;
          }
        }
      }
    }

    resolvedAvatarUrl = odooApiClient.resolveAvatarUrl(resolvedAvatarUrl);
    if ((resolvedAvatarUrl == null || resolvedAvatarUrl.isEmpty) &&
        !isGroup &&
        !channel.isChannel &&
        !channel.isAnyZalo &&
        !(channel.isCskhChannel && isPortal)) {
      final pid = int.tryParse(
        (channel.directPartnerId ?? channel.partnerId ?? '').trim(),
      );
      if (pid != null && pid > 0) {
        resolvedAvatarUrl = odooApiClient.resolveAvatarUrl(
          '/api/v1/mobile/avatar/res.partner/$pid?field=avatar_128',
        );
      }
    }

    return RepaintBoundary(
      child: Material(
        color: hasUnread
            ? (isDark
                ? const Color(0xFF1E293B)
                : Colors.white)
            : (ChatV2ChannelLocalCache.isUserPinned(channel.id)
                ? (isDark
                    ? const Color(0xFF1E293B).withValues(alpha: 0.5)
                    : const Color(0xFFF8FAFC))
                : Colors.transparent),
        child: InkWell(
          onTap: () {
            FocusManager.instance.primaryFocus?.unfocus();
            ref
                .read(chatV2ReadStateProvider.notifier)
                .markChannelAsRead(channel.id, lastMessageDate: effectiveLastDate);
            context.push('/chat/${channel.id}');
          },
          onLongPress: () => _showChannelContextMenu(context, ref, isDark, hasUnread),
          child: Container(
          decoration: BoxDecoration(
            border: hasUnread
                ? Border(
                    left: BorderSide(
                      color: ChatV2Colors.accent(isDark),
                      width: 4,
                    ),
                  )
                : null,
          ),
          padding: EdgeInsets.symmetric(
            horizontal: hasUnread ? 12.5 : 16,
            vertical: 11,
          ),
          child: Row(
            children: [
              // Avatar
              Stack(
                children: [
                  Container(
                    width: 48,
                    height: 48,
                    decoration: BoxDecoration(
                      color: (isPortal && isLivechat)
                          ? livechatColor
                          : ((channel.isCskhChannel && isPortal)
                              ? Colors.white
                              : avatarGrad.first),
                      shape: BoxShape.circle,
                    ),
                    alignment: Alignment.center,
                    child: ClipOval(
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          if (channel.isCskhChannel && !isLivechat && isPortal)
                            Image.asset(
                              'branding/cskh_logo_360.png',
                              width: 50,
                              height: 50,
                              fit: BoxFit.cover,
                            )
                          else if (isLivechat && isPortal)
                            Center(
                              child: Icon(
                                livechatIcon,
                                size: 24,
                                color: Colors.white,
                              ),
                            )
                          else if (channel.isChannel)
                            const Center(
                              child: Icon(
                                LucideIcons.hash,
                                size: 22,
                                color: Colors.white,
                              ),
                            )
                          else
                            Center(
                              child: Text(
                                cleanName.isNotEmpty
                                    ? cleanName[0].toUpperCase()
                                    : 'C',
                                style: const TextStyle(
                                  fontSize: 19,
                                  fontWeight: FontWeight.bold,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                          if (resolvedAvatarUrl != null &&
                              resolvedAvatarUrl.isNotEmpty)
                            Image.network(
                              resolvedAvatarUrl,
                              width: 50,
                              height: 50,
                              fit: BoxFit.cover,
                              cacheWidth: (50 * MediaQuery.devicePixelRatioOf(context)).round(),
                              cacheHeight: (50 * MediaQuery.devicePixelRatioOf(context)).round(),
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
                                  (channel.isCskhChannel && !isLivechat && isPortal)
                                      ? Image.asset(
                                          'branding/cskh_logo_360.png',
                                          width: 50,
                                          height: 50,
                                          fit: BoxFit.cover,
                                        )
                                      : (isLivechat && isPortal)
                                          ? Center(
                                              child: Icon(
                                                livechatIcon,
                                                size: 24,
                                                color: Colors.white,
                                              ),
                                            )
                                          : const SizedBox.shrink(),
                            ),
                        ],
                      ),
                    ),
                  ),
                  if (isLivechat && !isPortal)
                    Positioned(
                      right: -1,
                      bottom: -1,
                      child: Container(
                        padding: const EdgeInsets.all(2.5),
                        decoration: BoxDecoration(
                          color: isDark ? const Color(0xFF1E293B) : Colors.white,
                          shape: BoxShape.circle,
                        ),
                        child: Container(
                          padding: const EdgeInsets.all(2),
                          decoration: BoxDecoration(
                            color: livechatColor,
                            shape: BoxShape.circle,
                          ),
                          child: Icon(
                            livechatIcon,
                            size: 10,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    )
                  else if (channel.isCskhChannel && !isLivechat && !isPortal)
                    Positioned(
                      right: -1,
                      bottom: -1,
                      child: Container(
                        padding: const EdgeInsets.all(2.5),
                        decoration: BoxDecoration(
                          color: isDark ? const Color(0xFF1E293B) : Colors.white,
                          shape: BoxShape.circle,
                        ),
                        child: Container(
                          padding: const EdgeInsets.all(2),
                          decoration: const BoxDecoration(
                            color: Color(0xFF0077CD),
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(
                            LucideIcons.headphones,
                            size: 10,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    )
                  else if (channel.isAnyZalo)
                    Positioned(
                      right: -1,
                      bottom: -1,
                      child: Container(
                        padding: const EdgeInsets.all(3),
                        decoration: BoxDecoration(
                          color: isDark ? const Color(0xFF1E293B) : Colors.white,
                          shape: BoxShape.circle,
                        ),
                        child: Container(
                          padding: const EdgeInsets.all(2.5),
                          decoration: const BoxDecoration(
                            color: Color(0xFF0068FF),
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(
                            LucideIcons.messageCircle,
                            size: 11,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    )
                  else if (channel.isChannel)
                    Positioned(
                      right: -1,
                      bottom: -1,
                      child: Container(
                        padding: const EdgeInsets.all(3),
                        decoration: BoxDecoration(
                          color: isDark ? const Color(0xFF1E293B) : Colors.white,
                          shape: BoxShape.circle,
                        ),
                        child: Container(
                          padding: const EdgeInsets.all(2.5),
                          decoration: const BoxDecoration(
                            color: Color(0xFF0284C7),
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(
                            LucideIcons.hash,
                            size: 11,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    )
                  else if (isGroup)
                    Positioned(
                      right: -1,
                      bottom: -1,
                      child: Container(
                        padding: const EdgeInsets.all(3),
                        decoration: BoxDecoration(
                          color: isDark ? const Color(0xFF1E293B) : Colors.white,
                          shape: BoxShape.circle,
                        ),
                        child: Container(
                          padding: const EdgeInsets.all(2.5),
                          decoration: const BoxDecoration(
                            color: Color(0xFF3B82F6),
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(
                            LucideIcons.users,
                            size: 11,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    )
                  else if (channel.imStatus == 'online' ||
                      channel.directPartnerStatus == 'online' ||
                      (channel.partnerId != null &&
                          ref.watch(chatV2PresenceProvider.select((m) => m[channel.partnerId])) == 'online') ||
                      (channel.directPartnerId != null &&
                          ref.watch(chatV2PresenceProvider.select((m) => m[channel.directPartnerId])) == 'online'))
                    Positioned(
                      right: 0,
                      bottom: 0,
                      child: Container(
                        width: 14,
                        height: 14,
                        decoration: BoxDecoration(
                          color: const Color(0xFF22C55E),
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: isDark ? const Color(0xFF1E293B) : Colors.white,
                            width: 2.2,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(width: 14),

              // Title & Last message
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Row(
                            children: [
                              Flexible(
                                child: Text(
                                  cleanName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 15.5,
                                    fontWeight:
                                        hasUnread ? FontWeight.w700 : FontWeight.w600,
                                    color: ChatV2Colors.textPrimary(isDark),
                                    letterSpacing: -0.2,
                                  ),
                                ),
                              ),
                              if (isLivechat && !isPortal)
                                channel.isLivechatActive
                                    ? Container(
                                        margin: const EdgeInsets.only(left: 6),
                                        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                                        decoration: BoxDecoration(
                                          color: livechatColor.withValues(alpha: 0.12),
                                          borderRadius: BorderRadius.circular(4),
                                        ),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Icon(
                                              livechatIcon,
                                              size: 10,
                                              color: livechatColor,
                                            ),
                                            const SizedBox(width: 3),
                                            Text(
                                              'Livechat',
                                              style: TextStyle(
                                                fontSize: 10,
                                                fontWeight: FontWeight.w700,
                                                color: livechatColor,
                                              ),
                                            ),
                                          ],
                                        ),
                                      )
                                    : Container(
                                        margin: const EdgeInsets.only(left: 6),
                                        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                                        decoration: BoxDecoration(
                                          color: isDark ? Colors.white10 : const Color(0xFFF1F5F9),
                                          borderRadius: BorderRadius.circular(4),
                                          border: Border.all(
                                            color: isDark ? Colors.white12 : const Color(0xFFE2E8F0),
                                            width: 0.5,
                                          ),
                                        ),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Icon(
                                              LucideIcons.archive,
                                              size: 9.5,
                                              color: isDark ? Colors.white54 : const Color(0xFF64748B),
                                            ),
                                            const SizedBox(width: 3),
                                            Text(
                                              'Đã kết thúc',
                                              style: TextStyle(
                                                fontSize: 9.5,
                                                fontWeight: FontWeight.w600,
                                                color: isDark ? Colors.white54 : const Color(0xFF64748B),
                                              ),
                                            ),
                                          ],
                                        ),
                                      )
                              else if (channel.isCskhChannel && !isLivechat && !isPortal && channel.name.contains('[CSKH]'))
                                Container(
                                  margin: const EdgeInsets.only(left: 6),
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
                              if (ChatV2ChannelLocalCache.isUserPinned(channel.id))
                                Padding(
                                  padding: const EdgeInsets.only(left: 6),
                                  child: Icon(
                                    LucideIcons.pin,
                                    size: 14,
                                    color: ChatV2Colors.accent(isDark),
                                  ),
                                ),
                              if (ChatV2ChannelLocalCache.isUserMuted(channel.id) || channel.isMuted)
                                const Padding(
                                  padding: EdgeInsets.only(left: 6),
                                  child: Icon(
                                    LucideIcons.bellOff,
                                    size: 14,
                                    color: Color(0xFF94A3B8),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        if (timeStr.isNotEmpty)
                          Text(
                            timeStr,
                            style: TextStyle(
                              fontSize: 12,
                              fontFeatures: const [FontFeature.tabularFigures()],
                              color: hasUnread
                                  ? ChatV2Colors.accent(isDark)
                                  : ChatV2Colors.textMuted(isDark),
                              fontWeight: hasUnread
                                  ? FontWeight.w700
                                  : FontWeight.w500,
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        Expanded(
                          child: _buildLastMessageSnippet(
                              ref, isDark, hasUnread, cleanName),
                        ),
                        if (hasUnread)
                          Container(
                            margin: const EdgeInsets.only(left: 8),
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 2),
                            decoration: BoxDecoration(
                              color: ChatV2Colors.danger,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Text(
                              channel.unreadCount > 99
                                  ? '99+'
                                  : (channel.unreadCount > 0
                                      ? channel.unreadCount.toString()
                                      : '1'),
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                fontFeatures: [FontFeature.tabularFigures()],
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

  String _getAttachmentFallbackText(ChatV2Attachment att) {
    final lower = att.name.toLowerCase().trim();
    final isAudio = att.isAudio ||
        (att.mimetype?.startsWith('audio/') ?? false) ||
        lower.endsWith('.webm') ||
        lower.endsWith('.mp3') ||
        lower.endsWith('.m4a') ||
        lower.endsWith('.wav') ||
        lower.endsWith('.aac') ||
        lower.endsWith('.ogg') ||
        lower.endsWith('.opus') ||
        lower.endsWith('.flac') ||
        lower.endsWith('.amr') ||
        lower.startsWith('voice_');
    if (isAudio) return '[Ghi âm]';

    final isImg = att.isImage ||
        (att.mimetype?.startsWith('image/') ?? false) ||
        lower.endsWith('.png') ||
        lower.endsWith('.jpg') ||
        lower.endsWith('.jpeg') ||
        lower.endsWith('.gif') ||
        lower.endsWith('.webp') ||
        lower.endsWith('.svg') ||
        lower.endsWith('.bmp') ||
        lower.endsWith('.ico') ||
        lower.endsWith('.heic') ||
        lower.endsWith('.heif') ||
        lower.endsWith('.tiff') ||
        lower.endsWith('.tif') ||
        lower.startsWith('scaled_') ||
        lower.startsWith('image_picker_');
    if (isImg) return '[Hình ảnh]';

    return '[Tập tin]';
  }

  Widget _buildLastMessageSnippet(
      WidgetRef ref, bool isDark, bool hasUnread, String cleanName) {
    final cachedMsgs = ChatV2MessageLocalCache.get(channel.id);
    String? effectiveLastMsg = (channel.lastMessage != null && channel.lastMessage!.isNotEmpty)
        ? channel.lastMessage
        : (cachedMsgs != null && cachedMsgs.isNotEmpty
            ? (cachedMsgs.first.content.isNotEmpty
                ? cachedMsgs.first.content
                : (cachedMsgs.first.attachments.isNotEmpty
                    ? _getAttachmentFallbackText(cachedMsgs.first.attachments.first)
                    : null))
            : null);

    // Tìm kiếm trong cachedMsgs nếu effectiveLastMsg chưa có
    if ((effectiveLastMsg == null || effectiveLastMsg.trim().isEmpty) && cachedMsgs != null && cachedMsgs.isNotEmpty) {
      for (final m in cachedMsgs) {
        final c = m.content.trim().toLowerCase();
        if (c.contains('cuộc gọi') || c.contains('call duration') || c.contains('kéo dài trong') || m.content.startsWith('📞') || m.content.startsWith('❌')) {
          effectiveLastMsg = m.content;
          break;
        }
      }
    }

    if (effectiveLastMsg == null || effectiveLastMsg.trim().isEmpty) {
      return Text(
        'Nhấn để bắt đầu trò chuyện',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 13.5,
          color: isDark ? Colors.white60 : const Color(0xFF94A3B8),
          fontStyle: FontStyle.italic,
        ),
      );
    }

    final msg = effectiveLastMsg;
    final isMine = (channel.lastMessageAuthorId != null && channel.lastMessageAuthorId!.isNotEmpty)
        ? channel.isLastMessageFromMe(
            currentUserName: currentUserName,
            currentPartnerId: currentPartnerId,
            currentUserId: currentUserId,
          )
        : ((cachedMsgs != null && cachedMsgs.isNotEmpty)
            ? ((currentPartnerId != null && cachedMsgs.first.authorId == currentPartnerId) ||
               (currentUserId != null && cachedMsgs.first.authorId == currentUserId))
            : channel.isLastMessageFromMe(
                currentUserName: currentUserName,
                currentPartnerId: currentPartnerId,
                currentUserId: currentUserId,
              ));

    // Xác định tiền tố người gửi (Bạn: hoặc Tên người gửi trong nhóm)
    String prefix = '';
    final isGroup = channel.getActualIsGroup(currentUserName);

    if (isMine) {
      prefix = 'Bạn: ';
    } else if (isGroup) {
      String author = '';
      if (channel.lastMessageAuthorName != null &&
          channel.lastMessageAuthorName!.isNotEmpty) {
        author = _getShortAuthorName(channel.lastMessageAuthorName!);
      } else {
        // Kiểm tra từ Local Cache của tin nhắn kênh nếu đã nạp (phần tử .first là tin mới nhất)
        if (cachedMsgs != null && cachedMsgs.isNotEmpty) {
          final lastMsgObj = cachedMsgs.first;
          if (!lastMsgObj.isMine && lastMsgObj.authorName.isNotEmpty) {
            author = _getShortAuthorName(lastMsgObj.authorName);
          }
        }
      }
      if (author.isNotEmpty &&
          author.toLowerCase() != (currentUserName ?? '').toLowerCase()) {
        prefix = '$author: ';
      }
    }

    final lower = msg.toLowerCase().trim();
    final isUrl = lower.startsWith('http://') ||
        lower.startsWith('https://') ||
        lower.startsWith('www.') ||
        lower.contains('://');

    final isImageFilename = !isUrl &&
        (lower.endsWith('.png') ||
        lower.endsWith('.jpg') ||
        lower.endsWith('.jpeg') ||
        lower.endsWith('.gif') ||
        lower.endsWith('.webp') ||
        lower.endsWith('.svg') ||
        lower.endsWith('.bmp') ||
        lower.endsWith('.ico') ||
        lower.endsWith('.heic') ||
        lower.endsWith('.heif') ||
        lower.endsWith('.tiff') ||
        lower.endsWith('.tif') ||
        lower.startsWith('scaled_') ||
        lower.startsWith('image_picker_') ||
        lower.startsWith('[hình ảnh]') ||
        lower == 'hình ảnh' ||
        lower == '[hình ảnh]');

    final isVoice = !isUrl &&
        (lower.endsWith('.webm') ||
        lower.endsWith('.mp3') ||
        lower.endsWith('.m4a') ||
        lower.endsWith('.wav') ||
        lower.endsWith('.aac') ||
        lower.endsWith('.ogg') ||
        lower.endsWith('.opus') ||
        lower.endsWith('.flac') ||
        lower.endsWith('.amr') ||
        lower.startsWith('voice_') ||
        lower.contains('voice_') ||
        lower.contains('audio_') ||
        lower.startsWith('[ghi âm]') ||
        lower.startsWith('[tin nhắn thoại]') ||
        lower == 'ghi âm' ||
        lower == '[ghi âm]' ||
        lower == 'tin nhắn thoại' ||
        lower == '[tin nhắn thoại]');

    final isDoc = !isUrl &&
        (lower.endsWith('.docx') ||
        lower.endsWith('.pdf') ||
        lower.endsWith('.xlsx') ||
        lower.endsWith('.xls') ||
        lower.endsWith('.doc') ||
        lower.endsWith('.zip') ||
        lower.endsWith('.txt') ||
        lower.endsWith('.md') ||
        lower.endsWith('.markdown') ||
        lower.endsWith('.csv') ||
        lower.endsWith('.json') ||
        lower.endsWith('.xml') ||
        lower.endsWith('.rar') ||
        lower.endsWith('.7z') ||
        lower.endsWith('.tar') ||
        lower.endsWith('.gz') ||
        lower.endsWith('.apk') ||
        lower.endsWith('.ipa') ||
        lower.endsWith('.sql') ||
        lower.endsWith('.log') ||
        lower.endsWith('.pptx') ||
        lower.endsWith('.ppt') ||
        lower.endsWith('.rtf') ||
        lower.endsWith('.odt') ||
        lower.endsWith('.ods') ||
        lower.endsWith('.odp') ||
        lower.endsWith('.p8') ||
        lower.endsWith('.cer') ||
        lower.endsWith('.key') ||
        lower.endsWith('.bin') ||
        lower.endsWith('.sh') ||
        lower.endsWith('.py') ||
        lower.endsWith('.dart') ||
        lower.endsWith('.ts') ||
        lower.endsWith('.js') ||
        lower.endsWith('.yaml') ||
        lower.endsWith('.yml') ||
        lower.startsWith('[tập tin]') ||
        lower.startsWith('[tài liệu]') ||
        lower.startsWith('[tệp tin]') ||
        lower == 'tệp tin' ||
        lower == '[tệp tin]' ||
        lower == 'tài liệu' ||
        lower == '[tài liệu]');

    final isMissedCall = lower.contains('nhỡ') || lower.startsWith('❌') || lower.contains('cuộc gọi nhỡ');
    final isVoiceCall = (lower.contains('cuộc gọi thoại') ||
            lower.startsWith('📞') ||
            lower.contains('cuộc gọi kéo dài') ||
            lower.contains('kéo dài trong') ||
            lower.contains('call duration') ||
            lower.contains('live conference') ||
            lower.contains('hội nghị trực tiếp')) &&
        !isMissedCall;
    final isRejectedCall = lower.contains('từ chối') || lower.startsWith('🚫');
    final isCancelledCall = lower.contains('hủy') || lower.startsWith('📵');
    final isAnyCall = isMissedCall || isVoiceCall || isRejectedCall || isCancelledCall;

    // Chuyển đổi tên file kỹ thuật sang text hiển thị chuyên nghiệp (chuẩn Zalo / Messenger)
    String displayText = msg;
    if (isImageFilename) {
      displayText = '[Hình ảnh]';
    } else if (isVoice) {
      displayText = '[Ghi âm]';
    } else if (isDoc && !msg.startsWith('[Tập tin]') && !msg.startsWith('[Tài liệu]') && !msg.startsWith('[Tệp tin]')) {
      displayText = '[Tập tin]';
    } else if (isUrl) {
      final uri = Uri.tryParse(msg.trim());
      final host = uri?.host.toLowerCase() ?? '';
      if (host.contains('vuahethong') || lower.contains('/crm') || lower.contains('/odoo')) {
        displayText = '[Liên kết Hệ thống]';
      } else if (host.isNotEmpty) {
        displayText = '[Liên kết: $host]';
      } else {
        displayText = '[Liên kết]';
      }
    } else if (isMissedCall) {
      displayText = isMine ? '[Cuộc gọi nhỡ đi]' : '[Cuộc gọi nhỡ]';
    } else if (isVoiceCall) {
      final cleanMsg = msg.replaceAll('📞', '').trim();
      final timeMatch = RegExp(r'\((\d{1,2}:\d{2}(?::\d{2})?)\)').firstMatch(cleanMsg);
      if (timeMatch != null) {
        displayText = '[Cuộc gọi thoại] (${timeMatch.group(1)})';
      } else {
        final durMatch = RegExp(r'(?:kéo dài trong|duration:?)\s*(.+)', caseSensitive: false).firstMatch(cleanMsg);
        if (durMatch != null && durMatch.group(1)?.trim().isNotEmpty == true) {
          displayText = '[Cuộc gọi thoại] (${durMatch.group(1)!.trim()})';
        } else {
          displayText = '[Cuộc gọi thoại]';
        }
      }
    } else if (isRejectedCall) {
      displayText = '[Cuộc gọi bị từ chối]';
    } else if (isCancelledCall) {
      displayText = '[Cuộc gọi đã hủy]';
    }

    // [B.13] Loại bỏ chuỗi rác ngoặc đơn đầu dòng (VD: "Doanh): jlikhjkj" -> "jlikhjkj")
    if (displayText.contains('):')) {
      displayText = displayText.replaceFirst(RegExp(r'^[^\s:)]*\):\s*'), '');
    }

    if (isAnyCall) {
      prefix = '';
    }

    // Lấy trạng thái tin nhắn cuối từ Local Cache (phần tử .first là tin mới nhất)
    String lastMsgStatus = 'sent';
    if (cachedMsgs != null && cachedMsgs.isNotEmpty) {
      lastMsgStatus = cachedMsgs.first.status;
    }

    final isAlertRed = !isMine && (isMissedCall || isRejectedCall || isCancelledCall);

    // Kiểm tra xem tin nhắn cuối có @tag nhắc đến tôi không (chỉ áp dụng trong nhóm/kênh)
    final isMentionedMe = isGroup &&
        !isMine &&
        hasUnread &&
        currentUserName != null &&
        currentUserName!.isNotEmpty &&
        (lower.contains('@${currentUserName!.toLowerCase()}') ||
         lower.contains('@all') ||
         lower.contains('@everyone'));

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (isMentionedMe) ...[
          Container(
            margin: const EdgeInsets.only(right: 6),
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
            decoration: BoxDecoration(
              color: const Color(0xFFEF4444).withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(6),
              border: Border.all(
                color: const Color(0xFFEF4444).withValues(alpha: 0.35),
                width: 0.8,
              ),
            ),
            child: const Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  LucideIcons.atSign,
                  size: 11,
                  color: Color(0xFFEF4444),
                ),
                SizedBox(width: 2),
                Text(
                  'Nhắc đến bạn',
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFFEF4444),
                  ),
                ),
              ],
            ),
          ),
        ],

        // Hiển thị trạng thái tin nhắn gửi đi đồng bộ với chi tiết (1 tích = đã gửi, 2 tích = đối phương đã xem)
        if (isMine && !isAnyCall) ...[
          Icon(
            lastMsgStatus == 'read'
                ? LucideIcons.checkCheck
                : LucideIcons.check,
            size: 14,
            color: lastMsgStatus == 'read'
                ? const Color(0xFF53BDEB)
                : (isDark ? const Color(0xFF8696A0) : const Color(0xFF667781)),
          ),
          const SizedBox(width: 4.5),
        ],

        if (isMissedCall) ...[
          Icon(
            isMine ? LucideIcons.phoneOutgoing : LucideIcons.phoneMissed,
            size: 14,
            color: isAlertRed
                ? const Color(0xFFEF4444)
                : (isDark ? const Color(0xFF8696A0) : const Color(0xFF667781)),
          ),
          const SizedBox(width: 4),
        ] else if (isVoiceCall) ...[
          const Icon(
            LucideIcons.phone,
            size: 14,
            color: Color(0xFF10B981),
          ),
          const SizedBox(width: 4),
        ] else if (isRejectedCall || isCancelledCall) ...[
          Icon(
            isMine ? LucideIcons.phoneOff : LucideIcons.phoneMissed,
            size: 14,
            color: isAlertRed
                ? const Color(0xFFEF4444)
                : (isDark ? const Color(0xFF8696A0) : const Color(0xFF667781)),
          ),
          const SizedBox(width: 4),
        ] else if (isDoc) ...[
          Icon(
            LucideIcons.fileText,
            size: 14,
            color: hasUnread ? const Color(0xFF2563EB) : const Color(0xFF60A5FA),
          ),
          const SizedBox(width: 4),
        ] else if (isUrl) ...[
          Icon(
            LucideIcons.link,
            size: 14,
            color: hasUnread ? const Color(0xFF0077CD) : const Color(0xFF38BDF8),
          ),
          const SizedBox(width: 4),
        ] else if (isImageFilename) ...[
          Icon(
            LucideIcons.image,
            size: 14,
            color: hasUnread ? const Color(0xFFEA580C) : const Color(0xFFFB923C),
          ),
          const SizedBox(width: 4),
        ] else if (isVoice) ...[
          Icon(
            LucideIcons.mic,
            size: 14,
            color: hasUnread
                ? ChatV2Colors.accent(isDark)
                : ChatV2Colors.textMuted(isDark),
          ),
          const SizedBox(width: 4),
        ],
        Expanded(
          child: Text(
            '$prefix$displayText',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: isAlertRed
                  ? FontWeight.w600
                  : (hasUnread ? FontWeight.w600 : FontWeight.normal),
              color: isAlertRed
                  ? ChatV2Colors.danger
                  : (hasUnread
                      ? ChatV2Colors.textPrimary(isDark)
                      : ChatV2Colors.textMuted(isDark)),
            ),
          ),
        ),
      ],
    );
  }

  String _formatDate(DateTime dt) {
    return Dates.chatTimestamp(dt);
  }

  void _showChannelContextMenu(
    BuildContext context,
    WidgetRef ref,
    bool isDark,
    bool hasUnread,
  ) {
    final cleanName = channel.getCleanName(currentUserName);
    final isPinned = ChatV2ChannelLocalCache.isUserPinned(channel.id);
    final isMuted = ChatV2ChannelLocalCache.isUserMuted(channel.id) || channel.isMuted;
    final isGroup = channel.getActualIsGroup(currentUserName);

    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) {
        final bgColor = isDark ? const Color(0xFF1E293B) : Colors.white;
        final textColor = isDark ? Colors.white : const Color(0xFF0F172A);

        return Container(
          decoration: BoxDecoration(
            color: bgColor,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
          ),
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: isDark ? Colors.white24 : const Color(0xFFCBD5E1),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const SizedBox(height: 14),
              Text(
                cleanName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: textColor,
                ),
              ),
              const SizedBox(height: 12),
              Divider(
                height: 1,
                color: isDark ? Colors.white12 : const Color(0xFFE2E8F0),
              ),
              const SizedBox(height: 8),

              // 1. Đánh dấu chưa đọc / Đánh dấu đã đọc
              ListTile(
                leading: Icon(
                  hasUnread ? LucideIcons.mailOpen : LucideIcons.mail,
                  color: ChatV2Colors.accent(isDark),
                  size: 22,
                ),
                title: Text(
                  hasUnread ? 'Đánh dấu đã đọc' : 'Đánh dấu chưa đọc',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: textColor),
                ),
                onTap: () {
                  Navigator.pop(sheetContext);
                  if (hasUnread) {
                    ref
                        .read(chatV2ReadStateProvider.notifier)
                        .markChannelAsRead(channel.id, lastMessageDate: channel.lastMessageDate);
                  } else {
                    ref.read(chatV2ReadStateProvider.notifier).markChannelAsUnread(channel.id);
                    ref.read(chatV2RepositoryProvider).markAsUnread(channel.id);
                  }
                },
              ),

              // 2. Ghim / Bỏ ghim
              ListTile(
                leading: Icon(
                  isPinned ? LucideIcons.pinOff : LucideIcons.pin,
                  color: const Color(0xFF3B82F6),
                  size: 22,
                ),
                title: Text(
                  isPinned ? 'Bỏ ghim trò chuyện' : 'Ghim trò chuyện lên đầu',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: textColor),
                ),
                onTap: () {
                  Navigator.pop(sheetContext);
                  ChatV2ChannelLocalCache.toggleUserPin(channel.id);
                  ref.read(chatV2ChannelsProvider.notifier).syncFromCache();
                },
              ),

              // 3. Tắt / Bật thông báo
              ListTile(
                leading: Icon(
                  isMuted ? LucideIcons.bell : LucideIcons.bellOff,
                  color: const Color(0xFFF59E0B),
                  size: 22,
                ),
                title: Text(
                  isMuted ? 'Bật thông báo' : 'Tắt thông báo',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: textColor),
                ),
                onTap: () async {
                  Navigator.pop(sheetContext);
                  if (isMuted) {
                    ChatV2ChannelLocalCache.setUserMuted(channel.id, false);
                    ref.read(chatV2ChannelsProvider.notifier).syncFromCache();
                    await ref.read(chatV2RepositoryProvider).muteChannel(channel.id, mute: false);
                  } else {
                    final minutes = await showMuteDurationPickerSheet(context);
                    if (minutes == null) return;
                    ChatV2ChannelLocalCache.setUserMuted(channel.id, true);
                    ref.read(chatV2ChannelsProvider.notifier).syncFromCache();
                    await ref.read(chatV2RepositoryProvider).muteChannel(
                          channel.id,
                          mute: true,
                          duration: minutes,
                        );
                  }
                },
              ),

              // 4. Rời nhóm trò chuyện (Chỉ hiển thị cho Nhóm, không áp dụng cho chat cá nhân 1-1)
              if (isGroup) ...[
                ListTile(
                  leading: const Icon(
                    LucideIcons.logOut,
                    color: Color(0xFFEF4444),
                    size: 22,
                  ),
                  title: const Text(
                    'Rời nhóm trò chuyện',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: Color(0xFFEF4444)),
                  ),
                  onTap: () {
                    Navigator.pop(sheetContext);
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      if (context.mounted) {
                        _confirmLeaveChannel(context, ref, cleanName, isGroup);
                      }
                    });
                  },
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  void _confirmLeaveChannel(
    BuildContext context,
    WidgetRef ref,
    String cleanName,
    bool isGroup,
  ) {
    showDialog<void>(
      context: context,
      builder: (dialogCtx) {
        return AlertDialog(
          title: Text(isGroup ? 'Rời nhóm' : 'Rời cuộc trò chuyện'),
          content: Text(
            'Bạn có chắc chắn muốn rời khỏi "$cleanName"? Bạn sẽ không nhận được tin nhắn từ cuộc trò chuyện này nữa.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogCtx),
              child: const Text('Hủy'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFFEF4444),
                foregroundColor: Colors.white,
              ),
              onPressed: () async {
                Navigator.pop(dialogCtx);
                try {
                  await ref.read(chatV2ChannelsProvider.notifier).leaveChannel(channel.id);
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text('Đã rời khỏi "$cleanName"'),
                        backgroundColor: ChatV2Colors.accentSolid,
                      ),
                    );
                  }
                } catch (e) {
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text('Không thể rời: $e'),
                        backgroundColor: ChatV2Colors.danger,
                      ),
                    );
                  }
                }
              },
              child: const Text('Rời khỏi'),
            ),
          ],
        );
      },
    );
  }
}
