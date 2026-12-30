import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/mobile_attachment_repository.dart';
import '../../../shared/models/activity_log.dart';
import '../../../shared/models/ticket.dart';
import '../../../shared/models/ticket_comment.dart';
import '../data/activity_log_repository.dart';
import '../data/ticket_comment_repository.dart';
import '../data/ticket_repository.dart';

import '../../../shared/models/ticket_activity.dart';

final ticketRepositoryProvider = Provider<TicketRepository>(
  (_) => TicketRepository(),
);

class TicketFilterNotifier extends Notifier<TicketFilter> {
  @override
  TicketFilter build() => const TicketFilter();

  void update(TicketFilter filter) {
    ref.read(ticketOverrideProvider.notifier).set(null);
    ref.read(ticketHasMoreProvider.notifier).state = true;
    state = filter;
  }

  void clear() {
    ref.read(ticketOverrideProvider.notifier).set(null);
    ref.read(ticketHasMoreProvider.notifier).state = true;
    state = const TicketFilter();
  }
}

final ticketFilterProvider =
    NotifierProvider<TicketFilterNotifier, TicketFilter>(
      TicketFilterNotifier.new,
    );

final ticketHasMoreProvider = StateProvider<bool>((ref) => true);
final ticketIsLoadingMoreProvider = StateProvider<bool>((ref) => false);

final ticketsProvider = StreamProvider<List<Ticket>>((ref) {
  final filter = ref.watch(ticketFilterProvider);
  return ref.read(ticketRepositoryProvider).watchAssigned(filter: filter);
});

/// Server-side ticket counts matching the current filter (never changes on loadMore).
final ticketSummaryProvider = FutureProvider<TicketSummary?>((ref) {
  final filter = ref.watch(ticketFilterProvider);
  return ref.read(ticketRepositoryProvider).fetchSummary(filter: filter);
});

final ticketTeamsProvider = FutureProvider<List<TicketTeamOption>>(
  (ref) => ref.read(ticketRepositoryProvider).teams(),
);

final ticketTagsProvider = FutureProvider<List<TicketTagOption>>(
  (ref) => ref.read(ticketRepositoryProvider).tags(),
);

final ticketActivitiesProvider =
    FutureProvider.family<List<TicketActivity>, String>((ref, ticketId) async {
      return ref.read(ticketRepositoryProvider).activities(ticketId);
    });


/// Lightweight notifier that holds an *override* list used for
/// optimistic status updates. When non-null, the rest of the app
/// reads it in place of [ticketsProvider]; when null, the source
/// stream is used.
class TicketOverride extends Notifier<List<Ticket>?> {
  @override
  List<Ticket>? build() => null;

  void set(List<Ticket>? next) => state = next;
}

final ticketOverrideProvider = NotifierProvider<TicketOverride, List<Ticket>?>(
  TicketOverride.new,
);

final effectiveTicketsProvider = Provider<List<Ticket>>((ref) {
  final override = ref.watch(ticketOverrideProvider);
  if (override != null) return override;
  return ref.watch(ticketsProvider).valueOrNull ?? const <Ticket>[];
});

class TicketActions {
  TicketActions(this._repo, this._ref);
  final TicketRepository _repo;
  final Ref _ref;

  Future<Ticket> create({
    required String title,
    required String? description,
    TicketPriority priority = TicketPriority.p3,
    String? category,
    List<int> tagIds = const <int>[],
    List<MobileAttachmentUpload> attachments = const <MobileAttachmentUpload>[],
    int? partnerId,
    DateTime? dateDeadline,
  }) async {
    final t = await _repo.create(
      title: title,
      description: description,
      priority: priority,
      category: category,
      tagIds: tagIds,
      attachments: attachments,
      partnerId: partnerId,
      dateDeadline: dateDeadline,
    );
    _ref.read(ticketOverrideProvider.notifier).set(null);
    _ref.read(ticketHasMoreProvider.notifier).state = true;
    _ref.invalidate(ticketsProvider);
    _ref.invalidate(ticketSummaryProvider);
    return t;
  }

  /// Tải thêm trang vé tiếp theo (Infinite Scroll / Phân trang vô hạn).
  Future<bool> loadMore() async {
    final hasMore = _ref.read(ticketHasMoreProvider);
    final isLoadingMore = _ref.read(ticketIsLoadingMoreProvider);
    if (!hasMore || isLoadingMore) return false;

    _ref.read(ticketIsLoadingMoreProvider.notifier).state = true;
    try {
      final cur = _ref.read(effectiveTicketsProvider);
      final filter = _ref.read(ticketFilterProvider);
      final fetched = await _repo.fetchTickets(
        filter: filter,
        limit: 20,
        offset: cur.length,
      );
      if (fetched.isEmpty) {
        _ref.read(ticketHasMoreProvider.notifier).state = false;
        return false;
      }
      if (fetched.length < 20) {
        _ref.read(ticketHasMoreProvider.notifier).state = false;
      }
      final existingIds = cur.map((t) => t.id).toSet();
      final newUnique = fetched.where((t) => !existingIds.contains(t.id)).toList();
      if (newUnique.isNotEmpty) {
        final nextList = [...cur, ...newUnique];
        TicketRepository.appendCachedTickets(newUnique);
        _ref.read(ticketOverrideProvider.notifier).set(nextList);
      }
      return true;
    } catch (_) {
      return false;
    } finally {
      _ref.read(ticketIsLoadingMoreProvider.notifier).state = false;
    }
  }

  /// Optimistic status update. We patch the override, fire the API,
  /// and roll the override back to null on success/failure — letting
  /// the source stream re-emit authoritative data on the next tick.
  Future<void> updateStatus(String id, TicketStatus status) async {
    final cur = _ref.read(ticketsProvider).valueOrNull ?? const <Ticket>[];
    final patched = [
      for (final t in cur) t.id == id ? t.copyWith(status: status) : t,
    ];
    _ref.read(ticketOverrideProvider.notifier).set(patched);
    try {
      await _repo.updateStatus(id, status);
    } catch (_) {
      _ref.read(ticketOverrideProvider.notifier).set(null);
      _ref.invalidate(ticketsProvider);
      rethrow;
    }
    _ref.read(ticketOverrideProvider.notifier).set(null);
    _ref.invalidate(ticketsProvider);
    _ref.invalidate(ticketSummaryProvider);
  }

  Future<void> delete(String id) async {
    await _repo.delete(id);
    final current = _ref.read(ticketOverrideProvider);
    if (current != null) {
      _ref.read(ticketOverrideProvider.notifier).set(
        current.where((t) => t.id != id).toList(),
      );
    }
    _ref.invalidate(ticketsProvider);
    _ref.invalidate(ticketSummaryProvider);
  }

  Future<void> updatePriority(String id, TicketPriority priority) async {
    await _repo.updatePriority(id, priority);
    _ref.invalidate(ticketsProvider);
    _ref.invalidate(ticketSummaryProvider);
  }

  Future<void> updateCategory(String id, String? category) async {
    await _repo.updateCategory(id, category);
    _ref.invalidate(ticketsProvider);
  }

  Future<Ticket> update(
    String id, {
    String? title,
    String? description,
    TicketPriority? priority,
    String? category,
    int? assigneeId,
  }) async {
    final t = await _repo.update(
      id,
      title: title,
      description: description,
      priority: priority,
      category: category,
      assigneeId: assigneeId,
    );
    _ref.invalidate(ticketsProvider);
    _ref.invalidate(ticketSummaryProvider);
    return t;
  }

  Future<Ticket> assignUser(String id, int userId) async {
    final t = await _repo.assignUser(id, userId);
    _ref.invalidate(ticketsProvider);
    _ref.invalidate(ticketSummaryProvider);
    return t;
  }

  Future<void> sendContact(String ticketId, int partnerId) async {
    await _repo.sendContact(ticketId, partnerId);
    _ref.invalidate(ticketCommentsProvider(ticketId));
    _ref.invalidate(activityLogProvider(ticketId));
  }
}

final ticketActionsProvider = Provider(
  (ref) => TicketActions(ref.read(ticketRepositoryProvider), ref),
);

final openTicketsCountProvider = Provider<int>((ref) {
  final list = ref.watch(effectiveTicketsProvider);
  return list.where((t) => t.status.isOpen).length;
});

// --- Ticket Comments ---

final ticketCommentRepositoryProvider = Provider<TicketCommentRepository>(
  (_) => TicketCommentRepository(),
);

/// Watch comments for a specific ticket.
final ticketCommentsProvider = StreamProvider.autoDispose
    .family<List<TicketComment>, String>(
      (ref, ticketId) =>
          ref.read(ticketCommentRepositoryProvider).watchByTicket(ticketId),
    );

class TicketCommentActions {
  TicketCommentActions(this._repo, this._ref);
  final TicketCommentRepository _repo;
  final Ref _ref;

  Future<TicketComment> add(
    String ticketId,
    String content, {
    List<int>? attachmentIds,
  }) async {
    final comment = await _repo.add(ticketId, content, attachmentIds: attachmentIds);
    _ref.invalidate(ticketCommentsProvider(ticketId));
    _ref.invalidate(activityLogProvider(ticketId));
    return comment;
  }

  Future<void> delete(String commentId) async {
    await _repo.delete(commentId);
  }
}

final ticketCommentActionsProvider = Provider(
  (ref) => TicketCommentActions(ref.read(ticketCommentRepositoryProvider), ref),
);

// --- Activity Log ---

final activityLogRepositoryProvider = Provider<ActivityLogRepository>(
  (_) => ActivityLogRepository(),
);

/// Watch activity log for a specific ticket.
final activityLogProvider = StreamProvider.autoDispose
    .family<List<ActivityLog>, String>(
      (ref, ticketId) =>
          ref.read(activityLogRepositoryProvider).watchByTicket(ticketId),
    );

final ticketAssigneesProvider = FutureProvider<List<Map<String, dynamic>>>(
  (ref) => ref.read(ticketRepositoryProvider).assignees(),
);

final ticketPartnersProvider = FutureProvider<List<Map<String, dynamic>>>(
  (ref) => ref.read(ticketRepositoryProvider).partners(),
);

final ticketActivityTypesProvider = FutureProvider<List<Map<String, dynamic>>>(
  (ref) => ref.read(activityLogRepositoryProvider).activityTypes(),
);

class ActivityLogActions {
  ActivityLogActions(this._repo, this._ref);
  final ActivityLogRepository _repo;
  final Ref _ref;

  Future<void> log({
    required String? ticketId,
    required String action,
    Map<String, dynamic>? details,
  }) async {
    await _repo.log(ticketId: ticketId, action: action, details: details);
    if (ticketId != null) {
      _ref.invalidate(activityLogProvider(ticketId));
      _ref.invalidate(ticketActivitiesProvider(ticketId));
    }
  }

  Future<void> markDone(int activityId, {String? ticketId, String? feedback}) async {
    await _repo.markDone(activityId, feedback: feedback);
    if (ticketId != null) {
      _ref.invalidate(activityLogProvider(ticketId));
      _ref.invalidate(ticketActivitiesProvider(ticketId));
    }
  }
}

final activityLogActionsProvider = Provider(
  (ref) => ActivityLogActions(ref.read(activityLogRepositoryProvider), ref),
);

/// Reset toàn bộ state tạm thời của Ticket khi logout hoặc switch user (Protocol V2.1).
void resetTicketState({Ref? ref, ProviderContainer? container}) {
  if (ref != null) {
    ref.read(ticketFilterProvider.notifier).clear();
    ref.read(ticketOverrideProvider.notifier).set(null);
    ref.read(ticketHasMoreProvider.notifier).state = true;
    ref.read(ticketIsLoadingMoreProvider.notifier).state = false;
    ref.invalidate(ticketsProvider);
    ref.invalidate(effectiveTicketsProvider);
    ref.invalidate(ticketSummaryProvider);
  } else if (container != null) {
    container.read(ticketFilterProvider.notifier).clear();
    container.read(ticketOverrideProvider.notifier).set(null);
    container.read(ticketHasMoreProvider.notifier).state = true;
    container.read(ticketIsLoadingMoreProvider.notifier).state = false;
    container.invalidate(ticketsProvider);
    container.invalidate(effectiveTicketsProvider);
    container.invalidate(ticketSummaryProvider);
  }
}
