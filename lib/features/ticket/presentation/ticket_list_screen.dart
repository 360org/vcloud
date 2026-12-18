import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_flutter/lucide_flutter.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/utils/date_format.dart';
import '../../../core/utils/html_text.dart';
import '../../../shared/models/ticket.dart';
import '../../../shared/widgets/app_scaffold.dart';
import '../../../shared/widgets/app_toast.dart';
import '../../../shared/widgets/copyable_error_dialog.dart';
import '../../../shared/widgets/error_view.dart';

import '../../../shared/widgets/loading_view.dart';
import '../../../shared/widgets/ui_kit.dart';
import '../application/ticket_controller.dart';
import '../../profile/application/profile_controller.dart';

class TicketListScreen extends ConsumerStatefulWidget {
  const TicketListScreen({super.key});

  @override
  ConsumerState<TicketListScreen> createState() => _TicketListScreenState();
}

class _TicketListScreenState extends ConsumerState<TicketListScreen>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  int _tab = 0;
  String _query = '';
  Timer? _debounceTimer;
  final TextEditingController _searchController = TextEditingController();
  late final ScrollController _doingScrollController;
  late final ScrollController _doneScrollController;
  bool _initialFetchDone = false;

  @override
  void initState() {
    super.initState();
    _doingScrollController = ScrollController()..addListener(() => _checkScroll(_doingScrollController));
    _doneScrollController = ScrollController()..addListener(() => _checkScroll(_doneScrollController));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_initialFetchDone) {
        _initialFetchDone = true;
        final current = ref.read(effectiveTicketsProvider);
        if (current.isEmpty) {
          ref.read(ticketOverrideProvider.notifier).set(null);
          ref.read(ticketHasMoreProvider.notifier).state = true;
          ref.invalidate(ticketsProvider);
        }
      }
    });
  }

  void _checkScroll(ScrollController controller) {
    if (!controller.hasClients) return;
    final maxScroll = controller.position.maxScrollExtent;
    final currentScroll = controller.offset;
    if (currentScroll >= maxScroll - 200) {
      ref.read(ticketActionsProvider).loadMore();
    }
  }

  void _onSearchChanged(String value) {
    setState(() => _query = value);
    _debounceTimer?.cancel();
    _debounceTimer = Timer(const Duration(milliseconds: 380), () {
      final currentFilter = ref.read(ticketFilterProvider);
      final trimmed = value.trim();
      final newSearch = trimmed.isEmpty ? null : trimmed;
      if (currentFilter.search != newSearch) {
        ref.read(ticketFilterProvider.notifier).update(
          currentFilter.copyWith(search: newSearch),
        );
      }
    });
  }

  void _onSearchClear() {
    setState(() => _query = '');
    _searchController.clear();
    _debounceTimer?.cancel();
    final currentFilter = ref.read(ticketFilterProvider);
    if (currentFilter.search != null) {
      ref.read(ticketFilterProvider.notifier).update(
        currentFilter.copyWith(search: null),
      );
    }
  }

  @override
  void dispose() {
    _debounceTimer?.cancel();
    _searchController.dispose();
    _doingScrollController.dispose();
    _doneScrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);

    final filter = ref.watch(ticketFilterProvider);
    final source = ref.watch(ticketsProvider);
    final tickets = [...ref.watch(effectiveTicketsProvider)]
      ..sort((a, b) {
        final int idA = int.tryParse(a.id) ?? 0;
        final int idB = int.tryParse(b.id) ?? 0;
        if (idA != idB) return idB.compareTo(idA);
        return b.updatedAt.compareTo(a.updatedAt);
      });

    final doing = tickets
        .where((ticket) => ticket.status != TicketStatus.done)
        .where(_matchesQuery)
        .toList();
    final done = tickets
        .where((ticket) => ticket.status == TicketStatus.done)
        .where(_matchesQuery)
        .toList();

    final urgentCount = doing
        .where((t) => t.priority == TicketPriority.p1 || t.isOverdue)
        .length;

    return AppScaffold(
      title: 'Ticket hỗ trợ',
      showAppBar: false,
      wrapSafeArea: false,
      body: ColoredBox(
        color: Theme.of(context).scaffoldBackgroundColor,
        child: SafeArea(
          child: source.when(
            loading: () => const LoadingView(),
            error: (e, _) => ErrorView(
              error: e,
              onRetry: () {
                ref.read(ticketOverrideProvider.notifier).set(null);
                ref.read(ticketHasMoreProvider.notifier).state = true;
                ref.invalidate(ticketsProvider);
              },
            ),
            data: (_) => Column(
              children: [
                _TicketHeader(
                  doingCount: doing.length,
                  urgentCount: urgentCount,
                  onCreateTicket: () => context.push('/tickets/new'),
                ),
                const SizedBox(height: 8),
                _TicketSearchBar(
                  controller: _searchController,
                  query: _query,
                  isFilterActive: !filter.isEmpty,
                  onChanged: _onSearchChanged,
                  onClear: _onSearchClear,
                  onOpenFilter: () {
                    showModalBottomSheet<void>(
                      context: context,
                      backgroundColor: Colors.transparent,
                      isScrollControlled: true,
                      builder: (_) => _TicketFilterSheet(initialFilter: filter),
                    );
                  },
                ),
                const SizedBox(height: 12),
                _TicketTabs(
                  selected: _tab,
                  doingCount: doing.length,
                  doneCount: done.length,
                  onChanged: (value) => setState(() => _tab = value),
                ),
                const SizedBox(height: 8),
                Expanded(
                  child: AnimatedSwitcher(
                    duration: 450.ms,
                    switchInCurve: Curves.easeOutCubic,
                    switchOutCurve: Curves.easeOutCubic,
                    child: _tab == 0
                        ? _TicketList(
                            key: const ValueKey('doing'),
                            tickets: doing,
                            done: false,
                            scrollController: _doingScrollController,
                          )
                        : _TicketList(
                            key: const ValueKey('done'),
                            tickets: done,
                            done: true,
                            scrollController: _doneScrollController,
                          ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  bool _matchesQuery(Ticket ticket) {
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) return true;
    return '${ticket.title} ${ticket.description ?? ''}'.toLowerCase().contains(
      q,
    );
  }
}

class _TicketHeader extends StatelessWidget {
  const _TicketHeader({
    required this.doingCount,
    required this.urgentCount,
    required this.onCreateTicket,
  });

  final int doingCount;
  final int urgentCount;
  final VoidCallback onCreateTicket;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: const Color(0xFFF97316).withValues(alpha: isDark ? 0.18 : 0.12),
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Icon(
              LucideIcons.ticket,
              color: Color(0xFFF97316),
              size: 18,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Ticket hỗ trợ',
                  style: TextStyle(
                    color: isDark ? AppColors.darkTextPrimary : AppColors.textPrimary,
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    height: 1.2,
                  ),
                ),
                const SizedBox(height: 2),
                Row(
                  children: [
                    Text(
                      '$doingCount đang xử lý',
                      style: TextStyle(
                        color: isDark ? AppColors.darkTextSecondary : AppColors.textSecondary,
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        fontFeatures: AppTextStyles.tabularFigures,
                      ),
                    ),
                    if (urgentCount > 0) ...[
                      Text(
                        '  ·  ',
                        style: TextStyle(
                          color: isDark ? AppColors.darkTextMuted : AppColors.textMuted,
                          fontSize: 12,
                        ),
                      ),
                      Text(
                        '$urgentCount khẩn cấp',
                        style: const TextStyle(
                          color: AppColors.danger,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          fontFeatures: AppTextStyles.tabularFigures,
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          PressableScale(
            onTap: onCreateTicket,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: const Color(0xFFF97316),
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(LucideIcons.plus, color: Colors.white, size: 15),
                  SizedBox(width: 4),
                  Text(
                    'Tạo ticket',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _TicketSearchBar extends StatelessWidget {
  const _TicketSearchBar({
    this.controller,
    required this.query,
    required this.isFilterActive,
    required this.onChanged,
    required this.onClear,
    required this.onOpenFilter,
  });

  final TextEditingController? controller;
  final String query;
  final bool isFilterActive;
  final ValueChanged<String> onChanged;
  final VoidCallback onClear;
  final VoidCallback onOpenFilter;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Row(
        children: [
          Expanded(
            child: Container(
              height: 50,
              decoration: BoxDecoration(
                color: isDark ? const Color(0xFF1E293B) : const Color(0xFFF0F3F8),
                borderRadius: BorderRadius.circular(16),
                border: isDark
                    ? Border.all(color: Colors.white.withValues(alpha: 0.08))
                    : null,
              ),
              child: TextField(
                controller: controller,
                onChanged: onChanged,
                style: TextStyle(
                  color: isDark ? Colors.white : const Color(0xFF0F172A),
                  fontSize: 15,
                ),
                decoration: InputDecoration(
                  hintText: 'Tìm kiếm ticket',
                  hintStyle: TextStyle(
                    color: isDark ? Colors.white38 : AppColors.textMuted,
                    fontSize: 15,
                    fontWeight: FontWeight.w500,
                  ),
                  prefixIcon: Icon(
                    LucideIcons.search,
                    color: isDark ? Colors.white60 : AppColors.textMuted,
                    size: 20,
                  ),
                  suffixIcon: query.isEmpty
                      ? null
                      : IconButton(
                          onPressed: onClear,
                          icon: Icon(
                            LucideIcons.x,
                            color: isDark ? Colors.white70 : AppColors.textMuted,
                            size: 19,
                          ),
                        ),
                  border: InputBorder.none,
                  contentPadding: const EdgeInsets.symmetric(vertical: 14),
                ),
              ),
            ),
          ),
          const SizedBox(width: 10),
          PressableScale(
            onTap: onOpenFilter,
            child: Container(
              width: 50,
              height: 50,
              decoration: BoxDecoration(
                color: isFilterActive
                    ? const Color(0xFFF97316)
                    : (isDark ? const Color(0xFF1E293B) : const Color(0xFFF0F3F8)),
                borderRadius: BorderRadius.circular(16),
                border: isDark && !isFilterActive
                    ? Border.all(color: Colors.white.withValues(alpha: 0.08))
                    : null,
              ),
              child: Icon(
                LucideIcons.slidersHorizontal,
                color: isFilterActive ? Colors.white : (isDark ? Colors.white70 : AppColors.textMuted),
                size: 20,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _TicketTabs extends StatelessWidget {
  const _TicketTabs({
    required this.selected,
    required this.doingCount,
    required this.doneCount,
    required this.onChanged,
  });

  final int selected;
  final int doingCount;
  final int doneCount;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Container(
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
              color: isDark
                  ? Colors.white.withValues(alpha: 0.08)
                  : AppColors.border,
              width: 1,
            ),
          ),
        ),
        child: Row(
          children: [
            _TicketTabButton(
              label: 'Đang xử lý',
              count: doingCount,
              selected: selected == 0,
              activeColor: const Color(0xFFF97316),
              activeColorDeep: const Color(0xFFEA580C),
              onTap: () => onChanged(0),
            ),
            _TicketTabButton(
              label: 'Hoàn thành',
              count: doneCount,
              selected: selected == 1,
              activeColor: const Color(0xFF10B981),
              activeColorDeep: const Color(0xFF059669),
              onTap: () => onChanged(1),
            ),
          ],
        ),
      ),
    );
  }
}

class _TicketTabButton extends StatelessWidget {
  const _TicketTabButton({
    required this.label,
    required this.count,
    required this.selected,
    required this.activeColor,
    required this.activeColorDeep,
    required this.onTap,
  });

  final String label;
  final int count;
  final bool selected;
  final Color activeColor;
  final Color activeColorDeep;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Expanded(
      child: PressableScale(
        onTap: onTap,
        scale: 0.99,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          height: 40,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(
                color: selected ? activeColor : Colors.transparent,
                width: 2.5,
              ),
            ),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: selected
                      ? (isDark ? Colors.white : AppColors.textPrimary)
                      : (isDark ? AppColors.darkTextSecondary : AppColors.textSecondary),
                  fontSize: 13.5,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                ),
              ),
              const SizedBox(width: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: selected
                      ? activeColor.withValues(alpha: isDark ? 0.2 : 0.14)
                      : (isDark
                          ? Colors.white.withValues(alpha: 0.08)
                          : AppColors.border.withValues(alpha: 0.7)),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  '$count',
                  style: TextStyle(
                    color: selected
                        ? activeColor
                        : (isDark ? AppColors.darkTextMuted : AppColors.textMuted),
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    fontFeatures: AppTextStyles.tabularFigures,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TicketList extends ConsumerWidget {
  const _TicketList({
    super.key,
    required this.tickets,
    required this.done,
    required this.scrollController,
  });

  final List<Ticket> tickets;
  final bool done;
  final ScrollController scrollController;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isLoadingMore = ref.watch(ticketIsLoadingMoreProvider);

    if (tickets.isEmpty) {
      return RefreshIndicator(
        onRefresh: () async {
          ref.read(ticketOverrideProvider.notifier).set(null);
          ref.read(ticketHasMoreProvider.notifier).state = true;
          ref.invalidate(ticketsProvider);
          try {
            await ref.read(ticketsProvider.future);
          } catch (_) {}
        },
        child: ListView(
          controller: scrollController,
          physics: const AlwaysScrollableScrollPhysics(),
          children: [
            SizedBox(height: MediaQuery.of(context).size.height * 0.15),
            Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  done ? 'Chưa có ticket hoàn thành.' : 'Không có ticket đang xử lý.',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: AppColors.textSecondary,
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
          ],
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: () async {
        ref.read(ticketOverrideProvider.notifier).set(null);
        ref.read(ticketHasMoreProvider.notifier).state = true;
        ref.invalidate(ticketsProvider);
        try {
          await ref.read(ticketsProvider.future);
        } catch (_) {}
      },
      child: ListView.separated(
        controller: scrollController,
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 112),
        itemCount: tickets.length + (isLoadingMore ? 1 : 0),
        separatorBuilder: (_, _) => const SizedBox(height: 10),
        itemBuilder: (context, index) {
          if (index >= tickets.length) {
            return const Padding(
              padding: EdgeInsets.symmetric(vertical: 14),
              child: Center(
                child: SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    valueColor: AlwaysStoppedAnimation<Color>(Color(0xFFF97316)),
                  ),
                ),
              ),
            );
          }
          final ticket = tickets[index];
          return done
              ? _TicketCard(ticket: ticket, done: true)
              : _OpenTicketCard(ticket: ticket);
        },
      ),
    );
  }
}

class _OpenTicketCard extends ConsumerWidget {
  const _OpenTicketCard({required this.ticket});

  final Ticket ticket;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final canChangeStatus = ref.watch(canChangeTicketStatusProvider);
    return Dismissible(
      key: ValueKey(ticket.id),
      direction: canChangeStatus
          ? DismissDirection.startToEnd
          : DismissDirection.none,
      background: Container(
        alignment: Alignment.centerLeft,
        padding: const EdgeInsets.only(left: 24),
        decoration: BoxDecoration(
          gradient: AppColors.successGrad,
          borderRadius: BorderRadius.circular(20),
        ),
        child: const Icon(LucideIcons.check, color: Colors.white, size: 26),
      ),
      confirmDismiss: (_) => _confirmComplete(context, ticket),
      onDismissed: (_) {
        ref
            .read(ticketActionsProvider)
            .updateStatus(ticket.id, TicketStatus.done);
      },
      child: _TicketCard(ticket: ticket, done: false),
    );
  }
}

class _TicketCard extends StatelessWidget {
  const _TicketCard({required this.ticket, required this.done});

  final Ticket ticket;
  final bool done;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final rawDesc = cleanHtmlText(ticket.description);
    final desc = rawDesc.isNotEmpty ? rawDesc : null;
    final isOverdue = ticket.isOverdue;
    final accentColor = done
        ? AppColors.success
        : (isOverdue ? AppColors.danger : _priorityColor(ticket.priority));
    final displayDate = ticket.deadline ?? ticket.createdAt;
    final hasPartner =
        ticket.partnerName != null && ticket.partnerName!.trim().isNotEmpty;
    final hasAssignee =
        ticket.assignedUserName != null &&
        ticket.assignedUserName!.trim().isNotEmpty;

    final isHighUrgency =
        !done &&
        (isOverdue ||
            ticket.priority == TicketPriority.p1 ||
            ticket.priority == TicketPriority.p2);
    final showStatusPill = ticket.status == TicketStatus.todo;

    return PressableScale(
      onTap: () => context.push('/tickets/${ticket.id}'),
      scale: 0.99,
      child: Container(
        decoration: BoxDecoration(
          color: isDark ? const Color(0xFF1E293B) : Colors.white,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: isDark
                ? Colors.white.withValues(alpha: 0.1)
                : AppColors.border.withValues(alpha: 0.8),
            width: 1,
          ),
          boxShadow: isDark
              ? null
              : const [
                  BoxShadow(
                    color: Color(0x080F172A),
                    blurRadius: 10,
                    offset: Offset(0, 3),
                  ),
                ],
        ),
        child: IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Inset rounded indicator bar only for high-urgency / overdue tickets
              if (isHighUrgency)
                Container(
                  width: 3.5,
                  margin: const EdgeInsets.only(left: 8, top: 14, bottom: 14),
                  decoration: BoxDecoration(
                    color: accentColor,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
              Expanded(
                child: Padding(
                  padding: EdgeInsets.fromLTRB(
                    isHighUrgency ? 10 : 14,
                    12,
                    14,
                    12,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Row 1: Priority badge (left) + Date/SLA (flush right)
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: _priorityColor(ticket.priority)
                                  .withValues(alpha: isDark ? 0.2 : 0.12),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              '${ticket.priority.label} · ${ticket.priority.displayName}',
                              style: TextStyle(
                                color: _priorityColor(ticket.priority),
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          if (showStatusPill) ...[
                            const SizedBox(width: 8),
                            Container(
                              width: 6,
                              height: 6,
                              decoration: BoxDecoration(
                                color: _statusColor(ticket.status),
                                shape: BoxShape.circle,
                              ),
                            ),
                            const SizedBox(width: 4),
                            Text(
                              _statusText(ticket.status),
                              style: TextStyle(
                                color: isDark
                                    ? AppColors.darkTextSecondary
                                    : AppColors.textSecondary,
                                fontSize: 12,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ],
                          const Spacer(),
                          if (isOverdue)
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(
                                  LucideIcons.alertTriangle,
                                  size: 12,
                                  color: AppColors.danger,
                                ),
                                const SizedBox(width: 4),
                                Text(
                                  Dates.slaLabelVi(displayDate),
                                  style: const TextStyle(
                                    color: AppColors.danger,
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w600,
                                    fontFeatures: AppTextStyles.tabularFigures,
                                  ),
                                ),
                              ],
                            )
                          else
                            Text(
                              Dates.dateVi(displayDate),
                              style: TextStyle(
                                color: isDark
                                    ? AppColors.darkTextMuted
                                    : AppColors.textMuted,
                                fontSize: 11.5,
                                fontWeight: FontWeight.w500,
                                fontFeatures: AppTextStyles.tabularFigures,
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      // Row 2: Title
                      Text(
                        ticket.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: done
                              ? (isDark
                                  ? AppColors.darkTextMuted
                                  : AppColors.textSecondary)
                              : Theme.of(context).colorScheme.onSurface,
                          fontSize: 15,
                          height: 1.3,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      // Row 3: Description (only if present)
                      if (desc != null) ...[
                        const SizedBox(height: 4),
                        Text(
                          desc,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: isDark
                                ? AppColors.darkTextMuted
                                : AppColors.textSecondary,
                            fontSize: 13,
                            fontWeight: FontWeight.w400,
                          ),
                        ),
                      ],
                      // Row 4: Clean balanced footer (Partner left · Assignee flush right)
                      if (hasPartner || hasAssignee) ...[
                        const SizedBox(height: 10),
                        Divider(
                          height: 1,
                          color: isDark
                              ? Colors.white.withValues(alpha: 0.06)
                              : AppColors.border.withValues(alpha: 0.6),
                        ),
                        const SizedBox(height: 8),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            if (hasPartner)
                              Expanded(
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      LucideIcons.building2,
                                      size: 12,
                                      color: isDark
                                          ? AppColors.darkTextMuted
                                          : AppColors.textMuted,
                                    ),
                                    const SizedBox(width: 4),
                                    Flexible(
                                      child: Text(
                                        ticket.partnerName!.trim(),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: isDark
                                              ? AppColors.darkTextSecondary
                                              : AppColors.textSecondary,
                                          fontSize: 12,
                                          fontWeight: FontWeight.w500,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              )
                            else
                              const SizedBox.shrink(),
                            if (hasAssignee) ...[
                              const SizedBox(width: 10),
                              ConstrainedBox(
                                constraints: const BoxConstraints(maxWidth: 164),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 3,
                                  ),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFF97316)
                                        .withValues(alpha: isDark ? 0.2 : 0.1),
                                    borderRadius: BorderRadius.circular(6),
                                    border: Border.all(
                                      color: const Color(0xFFF97316)
                                          .withValues(alpha: isDark ? 0.35 : 0.22),
                                    ),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      const Icon(
                                        LucideIcons.userCheck,
                                        size: 12,
                                        color: Color(0xFFEA580C),
                                      ),
                                      const SizedBox(width: 4),
                                      Flexible(
                                        child: Text(
                                          ticket.assignedUserName!.trim(),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            color: isDark
                                                ? const Color(0xFFFDBA74)
                                                : const Color(0xFFC2410C),
                                            fontSize: 11.5,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ],
                      if (done) ...[
                        const SizedBox(height: 10),
                        Align(
                          alignment: Alignment.centerRight,
                          child: _ReopenTicketButton(ticket: ticket),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ReopenTicketButton extends ConsumerStatefulWidget {
  const _ReopenTicketButton({required this.ticket});

  final Ticket ticket;

  @override
  ConsumerState<_ReopenTicketButton> createState() => _ReopenTicketButtonState();
}

class _ReopenTicketButtonState extends ConsumerState<_ReopenTicketButton> {
  bool _loading = false;

  @override
  Widget build(BuildContext context) {
    return PressableScale(
      onTap: _loading
          ? null
          : () async {
              setState(() => _loading = true);
              try {
                await ref
                    .read(ticketActionsProvider)
                    .updateStatus(widget.ticket.id, TicketStatus.doing);
                if (mounted && context.mounted) {
                  AppToast.success(
                    context,
                    title: 'Đã mở lại ticket',
                    message: 'Ticket "${widget.ticket.title}" đã chuyển về tab Đang xử lý.',
                  );
                }
              } catch (e, st) {
                if (mounted && context.mounted) {
                  showCopyableErrorDialog(
                    context,
                    title: 'Lỗi Mở Lại Ticket',
                    error: e,
                    stackTrace: st,
                  );
                }
              } finally {
                if (mounted) setState(() => _loading = false);
              }
            },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
        decoration: BoxDecoration(
          color: const Color(0xFFD97706).withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: const Color(0xFFD97706).withValues(alpha: 0.4),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_loading)
              const SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: Color(0xFFD97706),
                ),
              )
            else
              const Icon(
                LucideIcons.rotateCcw,
                size: 14,
                color: Color(0xFFD97706),
              ),
            const SizedBox(width: 6),
            Text(
              _loading ? 'Đang mở lại...' : 'Mở lại ticket',
              style: const TextStyle(
                color: Color(0xFFD97706),
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

Future<bool?> _confirmComplete(BuildContext context, Ticket ticket) {
  return showDialog<bool>(
    context: context,
    builder: (_) => AlertDialog(
      title: const Text('Hoàn thành ticket?'),
      content: Text('Đánh dấu "${ticket.title}" là hoàn thành?'),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Hủy'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          style: FilledButton.styleFrom(backgroundColor: AppColors.success),
          child: const Text('Hoàn thành'),
        ),
      ],
    ),
  );
}

Color _priorityColor(TicketPriority priority) => switch (priority) {
  TicketPriority.p1 => AppColors.danger,
  TicketPriority.p2 => const Color(0xFFF97316),
  TicketPriority.p3 => const Color(0xFF2563EB),
  TicketPriority.p4 => const Color(0xFF64748B),
};

Color _statusColor(TicketStatus status) => switch (status) {
  TicketStatus.todo => const Color(0xFF64748B),
  TicketStatus.doing => const Color(0xFFD97706),
  TicketStatus.done => const Color(0xFF10B981),
};

String _statusText(TicketStatus status) => switch (status) {
  TicketStatus.todo => 'Chờ xử lý',
  TicketStatus.doing => 'Đang xử lý',
  TicketStatus.done => 'Hoàn thành',
};

class _TicketFilterSheet extends ConsumerStatefulWidget {
  const _TicketFilterSheet({required this.initialFilter});

  final TicketFilter initialFilter;

  @override
  ConsumerState<_TicketFilterSheet> createState() => _TicketFilterSheetState();
}

class _TicketFilterSheetState extends ConsumerState<_TicketFilterSheet> {
  late TicketPriority? _selectedPriority;
  late int? _selectedTeamId;

  @override
  void initState() {
    super.initState();
    _selectedPriority = widget.initialFilter.priority;
    _selectedTeamId = widget.initialFilter.teamId;
  }

  @override
  Widget build(BuildContext context) {
    final teamsAsync = ref.watch(ticketTeamsProvider);
    final isDark = context.isDarkMode;

    return Container(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E293B) : Colors.white,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        border: isDark
            ? Border(
                top: BorderSide(color: Colors.white.withValues(alpha: 0.1), width: 0.8),
                left: BorderSide(color: Colors.white.withValues(alpha: 0.1), width: 0.8),
                right: BorderSide(color: Colors.white.withValues(alpha: 0.1), width: 0.8),
              )
            : null,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Center(
            child: Container(
              width: 38,
              height: 4,
              decoration: BoxDecoration(
                color: isDark ? Colors.white24 : const Color(0xFFCBD5E1),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          const SizedBox(height: 16),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Bộ lọc Ticket',
                style: TextStyle(
                  color: isDark ? Colors.white : const Color(0xFF0F172A),
                  fontSize: 18,
                  fontWeight: FontWeight.w900,
                ),
              ),
              IconButton(
                onPressed: () => Navigator.pop(context),
                icon: Icon(
                  LucideIcons.x,
                  size: 20,
                  color: isDark ? Colors.white70 : const Color(0xFF475569),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Text(
            'Mức độ ưu tiên',
            style: TextStyle(
              color: isDark ? Colors.white70 : const Color(0xFF64748B),
              fontSize: 13,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _FilterChoiceChip(
                label: 'Tất cả',
                selected: _selectedPriority == null,
                onSelected: (_) => setState(() => _selectedPriority = null),
              ),
              for (final p in TicketPriority.values)
                _FilterChoiceChip(
                  label: '${p.label} · ${p.displayName}',
                  selected: _selectedPriority == p,
                  onSelected: (_) => setState(() => _selectedPriority = p),
                ),
            ],
          ),
          const SizedBox(height: 18),
          Text(
            'Đội hỗ trợ',
            style: TextStyle(
              color: isDark ? Colors.white70 : const Color(0xFF64748B),
              fontSize: 13,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 8),
          teamsAsync.when(
            data: (teams) => Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _FilterChoiceChip(
                  label: 'Tất cả',
                  selected: _selectedTeamId == null,
                  onSelected: (_) => setState(() => _selectedTeamId = null),
                ),
                for (final team in teams)
                  _FilterChoiceChip(
                    label: team.name,
                    selected: _selectedTeamId == team.id,
                    onSelected: (_) => setState(() => _selectedTeamId = team.id),
                  ),
              ],
            ),
            loading: () => const SizedBox(
              height: 32,
              child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
            ),
            error: (_, _) => Text(
              'Không thể tải danh sách team',
              style: TextStyle(color: isDark ? Colors.white38 : context.textMuted, fontSize: 12),
            ),
          ),
          const SizedBox(height: 20),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: () {
                    setState(() {
                      _selectedPriority = null;
                      _selectedTeamId = null;
                    });
                  },
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    side: BorderSide(color: isDark ? Colors.white24 : context.borderColor),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  child: Text(
                    'Xóa bộ lọc',
                    style: TextStyle(color: isDark ? Colors.white70 : context.textSecondary),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton(
                  onPressed: () {
                    ref.read(ticketFilterProvider.notifier).update(
                          TicketFilter(
                            priority: _selectedPriority,
                            teamId: _selectedTeamId,
                          ),
                        );
                    Navigator.pop(context);
                  },
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.primary,
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  child: const Text('Áp dụng'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _FilterChoiceChip extends StatelessWidget {
  const _FilterChoiceChip({
    required this.label,
    required this.selected,
    required this.onSelected,
  });

  final String label;
  final bool selected;
  final ValueChanged<bool> onSelected;

  @override
  Widget build(BuildContext context) {
    final isDark = context.isDarkMode;
    return ChoiceChip(
      label: Text(
        label,
        style: TextStyle(
          color: selected
              ? Colors.white
              : (isDark ? Colors.white70 : const Color(0xFF334155)),
          fontSize: 12,
          fontWeight: FontWeight.w700,
        ),
      ),
      selected: selected,
      onSelected: onSelected,
      selectedColor: const Color(0xFF2563EB),
      backgroundColor: isDark ? const Color(0xFF0F172A) : const Color(0xFFF1F5F9),
      showCheckmark: false,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(
          color: selected
              ? const Color(0xFF2563EB)
              : (isDark ? Colors.white12 : const Color(0xFFE2E8F0)),
        ),
      ),
    );
  }
}
