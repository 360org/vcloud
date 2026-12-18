import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_flutter/lucide_flutter.dart';

import '../../../core/api/odoo_api_client.dart';
import '../../../core/error/failure.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/date_format.dart';
import '../../../core/utils/html_text.dart';
import '../../../shared/models/task.dart';
import '../../../shared/models/task_message.dart';
import '../../../shared/models/timesheet.dart';
import '../../../shared/widgets/app_scaffold.dart';
import '../../../shared/widgets/app_toast.dart';
import '../../../shared/widgets/ui_kit.dart';
import '../application/task_controller.dart';
import '../application/timesheet_controller.dart';
import 'widgets/checklist_editor.dart';
import 'widgets/today_tasks_section.dart';

import '../../../shared/widgets/copyable_error_dialog.dart';

class TimesheetListScreen extends ConsumerStatefulWidget {
  const TimesheetListScreen({super.key});

  @override
  ConsumerState<TimesheetListScreen> createState() =>
      _TimesheetListScreenState();
}

class _TimesheetListScreenState extends ConsumerState<TimesheetListScreen>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  Timer? _ticker;
  DateTime? _startedAt;
  Duration _elapsedBeforePause = Duration.zero;
  bool _running = false;
  int _selectedTaskTab = 0; // 0: Cần làm, 1: Đã hoàn thành
  String _searchQuery = '';
  final _taskStatusOverrides = <String, _TaskWorkflowStatus>{};
  final _scrollController = ScrollController();
  final List<TimesheetEntry> _extraLoadedEntries = [];
  bool _isLoadingMore = false;
  bool _hasMore = true;
  int _offset = 0;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final tasksState = ref.read(todayTasksProvider);
      final timesheetState = ref.read(timesheetStreamProvider);
      if (tasksState.hasError || timesheetState.hasError) {
        _onRefresh();
      }
    });
  }

  Future<void> _onRefresh() async {
    setState(() {
      _offset = 0;
      _hasMore = true;
      _extraLoadedEntries.clear();
    });
    refreshTimesheetData(ref);
    await Future.delayed(const Duration(milliseconds: 300));
  }

  void _onScroll() {
    if (_scrollController.hasClients &&
        _scrollController.position.pixels >=
            _scrollController.position.maxScrollExtent - 200) {
      _loadMore();
    }
  }

  Future<void> _loadMore() async {
    if (_isLoadingMore || !_hasMore) return;
    setState(() {
      _isLoadingMore = true;
    });
    try {
      final repo = ref.read(timesheetRepositoryProvider);
      final filter = ref.read(timesheetFilterProvider);
      final baseEntries = ref.read(filteredTimesheetEntriesProvider).valueOrNull ??
          ref.read(timesheetStreamProvider).valueOrNull ??
          const <TimesheetEntry>[];
      final loadedCount = baseEntries.length + _extraLoadedEntries.length;
      final effectiveOffset = _offset > loadedCount ? _offset : loadedCount;
      final dateFromStr = filter.dateFrom != null ? Dates.isoDate(filter.dateFrom!) : null;
      final dateToStr = filter.dateTo != null ? Dates.isoDate(filter.dateTo!) : null;
      final newEntries = await repo.fetchPage(
        limit: 20,
        offset: effectiveOffset,
        dateFrom: dateFromStr,
        dateTo: dateToStr,
        projectId: filter.projectId,
      );
      if (newEntries.isEmpty) {
        _hasMore = false;
      } else {
        final existingIds = {
          for (final e in baseEntries) e.id,
          for (final e in _extraLoadedEntries) e.id,
        };
        final uniqueNew = newEntries.where((e) => !existingIds.contains(e.id)).toList();
        _offset = effectiveOffset + newEntries.length;
        if (newEntries.length < 20) {
          _hasMore = false;
        }
        if (uniqueNew.isNotEmpty) {
          setState(() {
            _extraLoadedEntries.addAll(uniqueNew);
          });
        }
      }
    } catch (_) {
    } finally {
      if (mounted) {
        setState(() {
          _isLoadingMore = false;
        });
      }
    }
  }

  @override
  void dispose() {
    _scrollController.dispose();
    _ticker?.cancel();
    super.dispose();
  }

  Duration get _elapsed {
    if (!_running || _startedAt == null) return _elapsedBeforePause;
    return _elapsedBeforePause + DateTime.now().difference(_startedAt!);
  }

  void _startTimer() {
    HapticFeedback.selectionClick();
    setState(() {
      _running = true;
      _startedAt = DateTime.now();
    });
    _ticker?.cancel();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  void _pauseTimer() {
    HapticFeedback.selectionClick();
    _ticker?.cancel();
    setState(() {
      _elapsedBeforePause = _elapsed;
      _running = false;
      _startedAt = null;
    });
  }

  void _resetTimer() {
    HapticFeedback.selectionClick();
    _ticker?.cancel();
    setState(() {
      _running = false;
      _startedAt = null;
      _elapsedBeforePause = Duration.zero;
    });
  }

  Future<void> _saveTimer() async {
    final elapsed = _elapsed;
    if (elapsed.inSeconds == 0) {
      showTopNotification(
        context,
        message: 'Bấm bắt đầu để đếm giờ trước.',
        isError: true,
      );
      return;
    }

    final result = await _openTimerSaveSheet(duration: elapsed);
    if (result == null) return;

    await _logTimerTime(
      task: result.task,
      note: result.note,
      elapsed: elapsed,
      projectIdOverride: result.projectId,
    );
    _resetTimer();
  }

  Future<_TimerSaveResult?> _openTimerSaveSheet({required Duration duration}) {
    HapticFeedback.lightImpact();
    return showModalBottomSheet<_TimerSaveResult>(
      context: context,
      isScrollControlled: true,
      enableDrag: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _TimerSaveSheet(duration: duration),
    );
  }

  Future<void> _completeTask(String taskId, _TaskLogResult result) async {
    try {
      await ref
          .read(taskActionsProvider)
          .complete(
            taskId: taskId,
            summary: result.note,
            duration: durationBucketForElapsed(result.duration),
            elapsed: result.duration,
          );
      if (mounted) {
        setState(() {
          _taskStatusOverrides[taskId] = _TaskWorkflowStatus.done;
        });
      }
      ref.invalidate(timesheetStreamProvider);
    } catch (e, stackTrace) {
      if (mounted) {
        await showCopyableErrorDialog(
          context,
          title: 'Lỗi Lưu Timesheet',
          error: e,
          stackTrace: stackTrace,
        );
      }
      rethrow;
    }
  }

  Future<void> _logTimerTime({
    Task? task,
    required String note,
    required Duration elapsed,
    int? projectIdOverride,
  }) async {
    try {
      final duration = durationBucketForElapsed(elapsed);
      if (task != null) {
        await ref
            .read(taskActionsProvider)
            .log(
              taskId: task.id,
              summary: note,
              duration: duration,
              elapsed: elapsed,
            );
        if (mounted) {
          setState(() {
            _taskStatusOverrides[task.id] = _TaskWorkflowStatus.inProgress;
          });
        }
      } else {
        // Free-form timesheet log: calls POST /api/v1/mobile/timesheet/log
        await ref.read(timesheetActionsProvider).add(
          taskName: note,
          category: TimesheetCategory.erp,
          duration: duration,
          projectIdOverride: projectIdOverride,
          workedDate: DateTime.now(),
        );
      }
      ref.invalidate(timesheetStreamProvider);
      ref.invalidate(timesheetSummaryProvider);
      ref.invalidate(todayTasksProvider);
    } catch (e, stackTrace) {
      if (mounted) {
        await showCopyableErrorDialog(
          context,
          title: 'Lỗi Lưu Timesheet',
          error: e,
          stackTrace: stackTrace,
        );
      }
      rethrow;
    }
  }

  /// Edit the logged work-time / note of an already-completed task.
  /// Pulls the matching timesheet entry out of the local
  /// [timesheetStreamProvider] cache so we know which
  Future<void> _updateTask(_TodayTask task, _TaskLogResult result) async {
    final entry = _entryByTaskId()[task.id];
    final timesheetEntryId = entry?.id ?? task.timesheetId ?? '';
    try {
      await ref
          .read(taskActionsProvider)
          .update(
            taskId: task.id,
            timesheetEntryId: timesheetEntryId,
            summary: result.note,
            duration: durationBucketForElapsed(result.duration),
          );
      ref.invalidate(timesheetStreamProvider);
      ref.invalidate(timesheetSummaryProvider);
    } catch (e) {
      if (mounted) {
        showTopNotification(
          context,
          message: 'Cập nhật task thất bại: ${describeError(e)}',
          isError: true,
        );
      }
      rethrow;
    }
  }

  /// Append a work-log entry against an **open** task without flipping
  /// it to done. The user can come back later and either keep logging
  /// more sessions or complete the task through the status picker.
  Future<void> _logTaskTime(_TodayTask task, _TaskLogResult result) async {
    try {
      await ref
          .read(taskActionsProvider)
          .log(
            taskId: task.id,
            summary: result.note,
            duration: durationBucketForElapsed(result.duration),
          );
      ref.invalidate(timesheetStreamProvider);
    } catch (e) {
      if (mounted) {
        showTopNotification(
          context,
          message: 'Lưu log thất bại: ${describeError(e)}',
          isError: true,
        );
      }
      rethrow;
    }
  }

  _TodayTask _taskFromApi(
    Task task, {
    Map<String, TimesheetEntry>? entryByTaskMap,
    Map<String, CompletedTaskLog>? completedLogsMap,
  }) {
    final entryMap = entryByTaskMap ?? _entryByTaskId();
    final logsMap = completedLogsMap ?? ref.read(completedTaskLogsProvider) ?? const <String, CompletedTaskLog>{};
    final entry = entryMap[task.id];
    final localLog = logsMap[task.id];
    final accent = _categoryColor(task.category);
    final done = task.isCompleted || localLog != null;
    return _TodayTask(
      id: task.id,
      userId: task.userId,
      title: task.title,
      description: task.description,
      tag: task.category.label,
      projectId: task.projectId,
      projectName: task.projectName,
      userName: task.userName,
      partnerName: task.partnerName,
      dateAssign: task.dateAssign,
      tags: task.tags,
      tagHexColors: task.tagHexColors,
      allocatedHours: task.allocatedHours,
      spentHours: task.spentHours,
      remainingHours: task.remainingHours,
      stageName: task.stageName,
      state: task.state,
      accent: accent,
      icon: _categoryIcon(task.category),
      dueDate: task.dueDate,
      createdAt: task.createdAt,
      workflowStatus: done
          ? _TaskWorkflowStatus.done
          : (_taskStatusOverrides[task.id] ??
              _TaskWorkflowStatus.fromRaw(
                isDone: done,
                state: task.state,
                stageName: task.stageName,
              )),
      done: done,
      subtasks: task.subtasks,
      // Ưu tiên entry hôm nay -> log hoàn thành local -> lần log gần nhất từ Odoo backend
      logged: entry != null
          ? Duration(minutes: entry.durationMinutes)
          : (localLog != null
              ? localLog.duration
              : (task.lastLogHours != null && task.lastLogHours! > 0
                  ? Duration(minutes: (task.lastLogHours! * 60).round())
                  : Duration.zero)),
      note: localLog?.summary ?? entry?.taskName ?? task.lastLogNote ?? '',
      completedAt: task.completedAt ?? localLog?.completedAt,
      // Ngày phát sinh công thực tế từ entry gần nhất (dùng cho _matchesFilter theo workedDate)
      lastLogDate: entry?.workedDate ?? localLog?.completedAt,
      timesheetId: entry?.id ?? localLog?.timesheetId ?? task.timesheetId,
    );
  }

  Map<String, TimesheetEntry> _entryByTaskId() {
    final entries =
        ref.read(timesheetStreamProvider).valueOrNull ??
        const <TimesheetEntry>[];
    final byTask = <String, TimesheetEntry>{};
    for (final entry in entries) {
      final taskId = entry.taskId;
      if (taskId == null) continue;
      final current = byTask[taskId];
      if (current == null || entry.createdAt.isAfter(current.createdAt)) {
        byTask[taskId] = entry;
      }
    }
    return byTask;
  }

  Future<void> _showTaskDetail(
    _TodayTask task, {
    _TaskWorkflowStatus? initialStatus,
  }) {
    HapticFeedback.lightImpact();
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      enableDrag: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _TaskDetailSheet(
        task: task,
        initialStatus: initialStatus,
        onComplete: (result) => _completeTask(task.id, result),
        onUpdate: (result) => _updateTask(task, result),
        onLogTime: (result) => _logTaskTime(task, result),
        onStatusChange: (status) => _updateTaskWorkflow(task, status),
        onStatusPicker: () => _pickTaskStatus(task),
      ),
    );
  }

  Future<_TaskWorkflowStatus?> _pickTaskStatus(_TodayTask task) {
    HapticFeedback.lightImpact();
    return showModalBottomSheet<_TaskWorkflowStatus>(
      context: context,
      isScrollControlled: true,
      enableDrag: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _TaskStatusPickerSheet(
        current: _taskStatusOverrides[task.id] ?? task.workflowStatus,
      ),
    );
  }

  Future<void> _openTaskStatusPopup(_TodayTask task) async {
    final status = await _pickTaskStatus(task);
    if (status == null) return;
    if (status == _TaskWorkflowStatus.done) {
      await _showTaskDetail(task, initialStatus: _TaskWorkflowStatus.done);
      return;
    }
    await _updateTaskWorkflow(task, status);
  }

  Future<void> _updateTaskWorkflow(
    _TodayTask task,
    _TaskWorkflowStatus status,
  ) async {
    try {
      await ref
          .read(taskActionsProvider)
          .updateWorkflow(taskId: task.id, status: status.apiValue);
      if (mounted) {
        setState(() => _taskStatusOverrides[task.id] = status);
      }
    } catch (e) {
      if (mounted) {
        AppToast.error(
          context,
          title: 'Đổi trạng thái thất bại',
          message: describeError(e),
        );
      }
      rethrow;
    }
  }

  Future<void> _confirmDeleteEntry(String entryId) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Xóa nhật ký giờ?'),
        content: const Text('Dòng ghi nhận thời gian này sẽ bị xóa khỏi Vua Hệ Thống.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Hủy'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: TextButton.styleFrom(foregroundColor: AppColors.danger),
            child: const Text('Xóa'),
          ),
        ],
      ),
    );
    if (ok == true) {
      try {
        await ref.read(timesheetActionsProvider).delete(entryId);
        if (mounted && _extraLoadedEntries.any((e) => e.id == entryId)) {
          setState(() {
            _extraLoadedEntries.removeWhere((e) => e.id == entryId);
          });
        }
        ref.invalidate(timesheetSummaryProvider);
      } catch (e) {
        if (mounted) {
          showTopNotification(
            context,
            message: 'Không thể xóa dòng ghi giờ: ${describeError(e)}',
            isError: true,
          );
        }
      }
    }
  }

  IconData _categoryIcon(TimesheetCategory category) {
    return switch (category) {
      TimesheetCategory.erp => LucideIcons.database,
      TimesheetCategory.crm => LucideIcons.users,
      TimesheetCategory.meeting => LucideIcons.calendarClock,
      TimesheetCategory.support => LucideIcons.headphones,
      TimesheetCategory.other => LucideIcons.circleDot,
    };
  }

  Color _categoryColor(TimesheetCategory category) {
    return switch (category) {
      TimesheetCategory.erp => AppColors.primary,
      TimesheetCategory.crm => AppColors.chat,
      TimesheetCategory.meeting => AppColors.timesheet,
      TimesheetCategory.support => AppColors.ticket,
      TimesheetCategory.other => AppColors.textMuted,
    };
  }

  bool _matchesQuery(_TodayTask t) {
    if (_searchQuery.trim().isEmpty) return true;
    final q = _searchQuery.trim().toLowerCase();
    return t.title.toLowerCase().contains(q) ||
        (t.projectName?.toLowerCase().contains(q) ?? false) ||
        (t.description?.toLowerCase().contains(q) ?? false) ||
        t.tags.any((tag) => tag.toLowerCase().contains(q));
  }

  bool _matchesFilter(_TodayTask t, TimesheetFilterState filter) {
    // 0. Lọc phân loại công việc: Việc của tôi vs Tất cả nhân sự
    if (filter.myTasksOnly) {
      final currentUid = odooApiClient.session?.uid.toString();
      if (currentUid != null && currentUid.isNotEmpty && t.userId != null && t.userId!.isNotEmpty) {
        if (t.userId != currentUid) {
          return false;
        }
      }
    }

    // 1. Lọc theo Dự án (Project) - Nếu có chọn dự án thì BẮT BUỘC task phải thuộc dự án đó
    if (filter.projectId != null && filter.projectId!.trim().isNotEmpty) {
      final targetProjectId = filter.projectId!.trim();
      final taskProjectId = t.projectId?.trim();
      final filterProjectName = filter.projectName?.trim().toLowerCase();
      final taskProjectName = t.projectName?.trim().toLowerCase();

      final matchesId = taskProjectId != null &&
          (taskProjectId == targetProjectId ||
              int.tryParse(taskProjectId) != null &&
                  int.tryParse(taskProjectId) == int.tryParse(targetProjectId));

      final matchesName = filterProjectName != null &&
          filterProjectName.isNotEmpty &&
          filterProjectName != 'tất cả dự án' &&
          taskProjectName != null &&
          taskProjectName == filterProjectName;

      if (!matchesId && !matchesName) {
        return false;
      }
    } else if (filter.projectName != null &&
        filter.projectName!.trim().isNotEmpty &&
        filter.projectName!.trim() != 'Tất cả dự án') {
      final filterProjectName = filter.projectName!.trim().toLowerCase();
      final taskProjectName = (t.projectName ?? '').trim().toLowerCase();
      if (taskProjectName != filterProjectName) {
        return false;
      }
    }

    // 2. Lọc theo Khoảng thời gian (Date range)
    // - Đối với Tab "Cần làm" (!t.done): Giữ lại toàn bộ các Task đang mở (Open / In Progress)
    //   để nhân viên luôn thấy việc cần làm và bấm giờ được.
    // - Đối với Tab "Đã hoàn thành" (t.done): So khớp khoảng ngày lọc với ngày hoàn thành thực tế
    //   (completedAt) hoặc ngày phát sinh công gần nhất (lastLogDate / workedDate).
    //   Nếu filter là 'Tất cả', hiển thị toàn bộ lịch sử hoàn thành.
    //   Nếu có mốc thời gian cụ thể (Hôm nay, Hôm qua, Tuần này, Tháng này...), chỉ hiện task hoàn tất trong mốc đó.
    if (filter.presetName != 'Tất cả' && (filter.dateFrom != null || filter.dateTo != null)) {
      final fromDay = filter.dateFrom != null
          ? DateTime(filter.dateFrom!.year, filter.dateFrom!.month, filter.dateFrom!.day)
          : null;
      final toDay = filter.dateTo != null
          ? DateTime(filter.dateTo!.year, filter.dateTo!.month, filter.dateTo!.day)
          : null;

      if (t.done) {
        // Tab Đã hoàn thành: Ưu tiên ngày phát sinh công gần nhất (lastLogDate) hoặc ngày hoàn thành (completedAt)
        final effectiveDoneDate = t.lastLogDate ?? t.completedAt;
        if (effectiveDoneDate == null) {
          // Task không có mốc thời gian hoàn thành/log cụ thể: chỉ hiện trong preset 'Tất cả'
          return false;
        }
        final doneDay = DateTime(effectiveDoneDate.year, effectiveDoneDate.month, effectiveDoneDate.day);
        if (fromDay != null && doneDay.isBefore(fromDay)) return false;
        if (toDay != null && doneDay.isAfter(toDay)) return false;
      }
    }

    return true;
  }

  Widget _buildTaskSections() {
    final tasks = ref.watch(todayTasksProvider);
    final filter = ref.watch(timesheetFilterProvider);
    return tasks.when(
      data: (_) {
        final split = ref.watch(todayTasksSplitProvider);
        final entryByTask = _entryByTaskId();
        final completedLogs = ref.watch(completedTaskLogsProvider);

        // Map tất cả open và done tasks sang model _TodayTask
        final allOpen = split.open
            .map((t) => _taskFromApi(t, entryByTaskMap: entryByTask, completedLogsMap: completedLogs))
            .toList();
        final allDone = split.done
            .map((t) => _taskFromApi(t, entryByTaskMap: entryByTask, completedLogsMap: completedLogs))
            .toList();

        // ponytail: Lọc task thuần túy theo tiêu chí _matchesFilter, không dùng OR ép giữ lại khi đổi tiêu chí
        final openTasks = allOpen
            .where((t) => _matchesQuery(t) && _matchesFilter(t, filter))
            .toList();
        final doneTasks = allDone
            .where((t) => _matchesQuery(t) && _matchesFilter(t, filter))
            .toList();

        final timesheetAsync = ref.watch(filteredTimesheetEntriesProvider);
        final baseEntries = timesheetAsync.valueOrNull ??
            ref.watch(timesheetStreamProvider).valueOrNull ??
            const <TimesheetEntry>[];
        final rawEntries = [...baseEntries, ..._extraLoadedEntries];
        final filteredEntries = rawEntries.where((e) {
          if (_searchQuery.trim().isNotEmpty) {
            final q = _searchQuery.trim().toLowerCase();
            if (!e.taskName.toLowerCase().contains(q)) return false;
          }
          if (filter.projectId != null && filter.projectId!.trim().isNotEmpty) {
            final targetProjectId = filter.projectId!.trim();
            final entryProjectId = e.projectId?.trim();
            final matchesId = entryProjectId != null &&
                (entryProjectId == targetProjectId ||
                    (int.tryParse(entryProjectId) != null &&
                        int.tryParse(entryProjectId) == int.tryParse(targetProjectId)));
            final filterProjectName = filter.projectName?.trim().toLowerCase();
            final entryProjectName = e.projectName?.trim().toLowerCase();
            final matchesName = filterProjectName != null &&
                filterProjectName.isNotEmpty &&
                filterProjectName != 'tất cả dự án' &&
                entryProjectName != null &&
                entryProjectName == filterProjectName;
            if (!matchesId && !matchesName) return false;
          }
          if (filter.presetName != 'Tất cả' && (filter.dateFrom != null || filter.dateTo != null)) {
            final fromDay = filter.dateFrom != null
                ? DateTime(filter.dateFrom!.year, filter.dateFrom!.month, filter.dateFrom!.day)
                : null;
            final toDay = filter.dateTo != null
                ? DateTime(filter.dateTo!.year, filter.dateTo!.month, filter.dateTo!.day)
                : null;
            final entryDay = DateTime(e.workedDate.year, e.workedDate.month, e.workedDate.day);
            if (fromDay != null && entryDay.isBefore(fromDay)) return false;
            if (toDay != null && entryDay.isAfter(toDay)) return false;
          }
          return true;
        }).toList();

        final hasFilterOrSearch = _searchQuery.trim().isNotEmpty ||
            filter.projectId != null ||
            filter.presetName != 'Hôm nay';

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Segmented Task Filter Tabs (3 tabs: Cần làm, Đã xong, Nhật ký giờ)
            _buildTaskFilterTabs(openTasks.length, doneTasks.length, filteredEntries.length),
            const SizedBox(height: 12),

            // Active Tab Task Section with Smooth Switcher
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 250),
              child: _selectedTaskTab == 0
                  ? _TaskSection(
                      key: const ValueKey('open_tasks_section'),
                      scrollController: _scrollController,
                      title: hasFilterOrSearch
                          ? 'Kết quả lọc (${openTasks.length})'
                          : 'Task cần làm hôm nay',
                      count: openTasks.length,
                      emptyText: hasFilterOrSearch
                          ? 'Không tìm thấy công việc phù hợp bộ lọc.'
                          : (doneTasks.isNotEmpty
                              ? 'Bạn đã hoàn thành ${doneTasks.length} công việc hôm nay'
                              : 'Bạn đã hoàn thành hết công việc hôm nay'),
                      tasks: openTasks,
                      done: false,
                      onTap: _showTaskDetail,
                      onChecklist: _openTaskStatusPopup,
                      emptyActionLabel: doneTasks.isNotEmpty
                          ? 'Xem task đã hoàn thành (${doneTasks.length})'
                          : 'Ghi nhận công việc ngay',
                      onEmptyAction: () {
                        if (doneTasks.isNotEmpty) {
                          HapticFeedback.selectionClick();
                          setState(() => _selectedTaskTab = 1);
                        } else if (!_running && _elapsedBeforePause == Duration.zero) {
                          _startTimer();
                        } else {
                          _saveTimer();
                        }
                      },
                    )
                  : (_selectedTaskTab == 1
                      ? _TaskSection(
                          key: const ValueKey('done_tasks_section'),
                          scrollController: _scrollController,
                          title: hasFilterOrSearch
                              ? 'Task đã xong phù hợp (${doneTasks.length})'
                              : 'Task đã hoàn thành',
                          count: doneTasks.length,
                          emptyText: hasFilterOrSearch
                              ? 'Không có task hoàn thành nào phù hợp bộ lọc.'
                              : 'Chưa có task nào được hoàn thành hôm nay.',
                          tasks: doneTasks,
                          done: true,
                          onTap: _showTaskDetail,
                          onChecklist: _openTaskStatusPopup,
                          emptyActionLabel: openTasks.isNotEmpty
                              ? 'Xem task cần làm (${openTasks.length})'
                              : null,
                          onEmptyAction: openTasks.isNotEmpty
                              ? () {
                                  HapticFeedback.selectionClick();
                                  setState(() => _selectedTaskTab = 0);
                                }
                              : null,
                        )
                      : _TimesheetEntriesSection(
                          key: const ValueKey('timesheet_entries_section'),
                          entries: filteredEntries,
                          filter: filter,
                          onSwitchToMonth: () {
                            HapticFeedback.selectionClick();
                            final now = DateTime.now();
                            ref.read(timesheetFilterProvider.notifier).state = filter.copyWith(
                              presetName: 'Tháng này',
                              dateFrom: DateTime(now.year, now.month, 1),
                              dateTo: DateTime(now.year, now.month + 1, 0),
                            );
                          },
                          onDelete: _confirmDeleteEntry,
                        )),
            ),
          ],
        );
      },
      loading: () => const _TasksStatusCard(
        icon: LucideIcons.loaderCircle,
        message: 'Đang tải task từ hệ thống...',
      ),
      error: (error, _) => _TasksStatusCard(
        icon: LucideIcons.triangleAlert,
        message: describeError(error),
        isError: true,
        onRetry: _onRefresh,
      ),
    );
  }

  Widget _buildTaskFilterTabs(int openCount, int doneCount, int entriesCount) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E293B) : const Color(0xFFF1F5F9),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isDark
              ? Colors.white.withValues(alpha: 0.08)
              : const Color(0xFFE2E8F0),
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: _buildFilterTabItem(
              index: 0,
              title: 'Cần làm',
              count: openCount,
              icon: LucideIcons.listTodo,
              activeColor: AppColors.timesheet,
              isSelected: _selectedTaskTab == 0,
            ),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: _buildFilterTabItem(
              index: 1,
              title: 'Xong',
              count: doneCount,
              icon: LucideIcons.checkCircle2,
              activeColor: const Color(0xFF10B981),
              isSelected: _selectedTaskTab == 1,
            ),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: _buildFilterTabItem(
              index: 2,
              title: 'Nhật ký',
              count: entriesCount,
              icon: LucideIcons.history,
              activeColor: const Color(0xFF0284C7),
              isSelected: _selectedTaskTab == 2,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFilterTabItem({
    required int index,
    required String title,
    required int count,
    required IconData icon,
    required Color activeColor,
    required bool isSelected,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return PressableScale(
      onTap: () {
        if (_selectedTaskTab != index) {
          HapticFeedback.selectionClick();
          setState(() => _selectedTaskTab = index);
        }
      },
      scale: 0.98,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeInOut,
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
        decoration: BoxDecoration(
          color: isSelected
              ? (isDark ? AppColors.darkSurfaceElevated : Colors.white)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(12),
          border: isSelected
              ? Border.all(
                  color: isDark ? AppColors.darkBorder : AppColors.border,
                )
              : null,
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              icon,
              size: 14,
              color: isSelected
                  ? activeColor
                  : (isDark ? AppColors.darkTextSecondary : AppColors.textSecondary),
            ),
            const SizedBox(width: 4),
            Flexible(
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
                  color: isSelected
                      ? (isDark ? Colors.white : AppColors.textPrimary)
                      : (isDark ? AppColors.darkTextSecondary : AppColors.textSecondary),
                ),
              ),
            ),
            const SizedBox(width: 4),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
              decoration: BoxDecoration(
                color: isSelected
                    ? activeColor.withValues(alpha: 0.14)
                    : (isDark
                        ? Colors.white.withValues(alpha: 0.08)
                        : AppColors.border),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                '$count',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  fontFeatures: AppTextStyles.tabularFigures,
                  color: isSelected
                      ? activeColor
                      : (isDark
                          ? const Color(0xFFCBD5E1)
                          : const Color(0xFF475569)),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);

    final filter = ref.watch(timesheetFilterProvider);
    ref.listen<TimesheetFilterState>(timesheetFilterProvider, (prev, next) {
      if (prev != next && mounted) {
        setState(() {
          _offset = 0;
          _hasMore = true;
          _extraLoadedEntries.clear();
        });
      }
    });
    final isFilterActive =
        filter.presetName != 'Hôm nay' || filter.projectId != null;

    return AppScaffold(
      title: 'Timesheet',
      showAppBar: false,
      wrapSafeArea: false,
      body: ColoredBox(
        color: Theme.of(context).scaffoldBackgroundColor,
        child: SafeArea(
          child: RefreshIndicator(
            color: AppColors.timesheet,
            backgroundColor: Theme.of(context).scaffoldBackgroundColor,
            onRefresh: _onRefresh,
            child: ListView(
              controller: _scrollController,
              physics: const AlwaysScrollableScrollPhysics(
                parent: BouncingScrollPhysics(),
              ),
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 112),
              children: [
                _TimesheetHeader(
                  onAddTask: () => showCreateTaskSheet(context, ref),
                ),
                const SizedBox(height: 8),
                _TimesheetSearchBar(
                  query: _searchQuery,
                  isFilterActive: isFilterActive,
                  onChanged: (val) => setState(() => _searchQuery = val),
                  onClear: () => setState(() => _searchQuery = ''),
                  onOpenFilter: () {
                    HapticFeedback.lightImpact();
                    showModalBottomSheet<void>(
                      context: context,
                      isScrollControlled: true,
                      backgroundColor: Colors.transparent,
                      builder: (_) =>
                          _TimesheetFilterSheet(initialFilter: filter),
                    );
                  },
                ),
                const SizedBox(height: 12),
                _StopwatchCard(
                  elapsed: _elapsed,
                  running: _running,
                  onStart: _startTimer,
                  onPause: _pauseTimer,
                  onReset: _resetTimer,
                  onSave: _saveTimer,
                ),
                const SizedBox(height: 12),
                _buildTaskSections(),
                if (_isLoadingMore) ...[
                  const SizedBox(height: 16),
                  const Center(
                    child: SizedBox(
                      width: 24,
                      height: 24,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.5,
                        color: AppColors.timesheet,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _TasksStatusCard extends StatelessWidget {
  const _TasksStatusCard({
    required this.icon,
    required this.message,
    this.isError = false,
    this.onRetry,
  });

  final IconData icon;
  final String message;
  final bool isError;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final color = isError ? AppColors.danger : AppColors.timesheet;
    return GlassCard(
      radius: 20,
      padding: const EdgeInsets.all(18),
      child: Row(
        children: [
          if (icon == LucideIcons.loaderCircle)
            SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(
                strokeWidth: 2.5,
                color: color,
              ),
            )
          else
            Icon(icon, color: color, size: 22),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              message,
              style: TextStyle(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
                fontSize: 14,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          if (isError && onRetry != null) ...[
            const SizedBox(width: 8),
            PressableScale(
              onTap: onRetry,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: AppColors.danger.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(LucideIcons.refreshCw, size: 14, color: AppColors.danger),
                    SizedBox(width: 4),
                    Text(
                      'Thử lại',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.bold,
                        color: AppColors.danger,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _TimesheetHeader extends StatelessWidget {
  const _TimesheetHeader({this.onAddTask});

  final VoidCallback? onAddTask;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            color: isDark ? AppColors.darkSurface : AppColors.surface,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: isDark ? AppColors.darkBorder : AppColors.border,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                LucideIcons.clock,
                color: AppColors.primary,
                size: 18,
              ),
              const SizedBox(width: 8),
              Text(
                'Timesheet',
                style: TextStyle(
                  color: isDark ? AppColors.darkTextPrimary : AppColors.textPrimary,
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
        if (onAddTask != null)
          PressableScale(
            onTap: onAddTask,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              decoration: BoxDecoration(
                color: AppColors.primary,
                borderRadius: BorderRadius.circular(12),
              ),
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(LucideIcons.plus, size: 16, color: Colors.white),
                  SizedBox(width: 6),
                  Text(
                    'Tạo việc',
                    style: TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w600,
                      fontSize: 13,
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class _TimesheetSearchBar extends StatelessWidget {
  const _TimesheetSearchBar({
    required this.query,
    required this.isFilterActive,
    required this.onChanged,
    required this.onClear,
    required this.onOpenFilter,
  });

  final String query;
  final bool isFilterActive;
  final ValueChanged<String> onChanged;
  final VoidCallback onClear;
  final VoidCallback onOpenFilter;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Row(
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
              onChanged: onChanged,
              style: TextStyle(
                color: isDark ? Colors.white : const Color(0xFF0F172A),
                fontSize: 15,
              ),
              decoration: InputDecoration(
                hintText: 'Tìm kiếm timesheet',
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
                  ? const Color(0xFF00C83A)
                  : (isDark
                      ? const Color(0xFF1E293B)
                      : const Color(0xFFF0F3F8)),
              borderRadius: BorderRadius.circular(16),
              border: isDark && !isFilterActive
                  ? Border.all(color: Colors.white.withValues(alpha: 0.08))
                  : null,
            ),
            child: Icon(
              LucideIcons.slidersHorizontal,
              color: isFilterActive
                  ? Colors.white
                  : (isDark ? Colors.white70 : AppColors.textMuted),
              size: 20,
            ),
          ),
        ),
      ],
    );
  }
}

class _StopwatchCard extends ConsumerWidget {
  const _StopwatchCard({
    required this.elapsed,
    required this.running,
    required this.onStart,
    required this.onPause,
    required this.onReset,
    required this.onSave,
  });

  final Duration elapsed;
  final bool running;
  final VoidCallback onStart;
  final VoidCallback onPause;
  final VoidCallback onReset;
  final VoidCallback onSave;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final canSave = elapsed.inSeconds > 0;
    final filter = ref.watch(timesheetFilterProvider);
    final summaryAsync = ref.watch(timesheetSummaryProvider);
    final summaryLabel = filter.projectName != null &&
            filter.projectName!.isNotEmpty &&
            filter.projectName != 'Tất cả dự án'
        ? '${filter.presetName} · ${filter.projectName}'
        : filter.presetName;
    return GlassCard(
      radius: 16,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: AppColors.soft(AppColors.primary, isDark: isDark),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(
                  LucideIcons.timer,
                  color: AppColors.primary,
                  size: 18,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  'Bộ đếm công việc',
                  style: TextStyle(
                    color: isDark ? AppColors.darkTextPrimary : AppColors.textPrimary,
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              StatusPill(
                label: running ? 'Đang chạy' : 'Sẵn sàng',
                color: running
                    ? AppColors.success
                    : (isDark ? AppColors.darkTextMuted : AppColors.textMuted),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Center(
            child: Text(
              Dates.hms(elapsed),
              style: TextStyle(
                color: isDark ? AppColors.darkTextPrimary : AppColors.textPrimary,
                fontSize: 36,
                fontWeight: FontWeight.w600,
                fontFeatures: AppTextStyles.tabularFigures,
                height: 1,
              ),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: GradientButton(
                  label: running
                      ? 'Tạm dừng'
                      : (canSave ? 'Tiếp tục' : 'Bắt đầu'),
                  icon: running ? LucideIcons.pause : LucideIcons.play,
                  gradient: const LinearGradient(
                    colors: [Color(0xFF00C83A), Color(0xFF00A832)],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  glowColor: Colors.transparent,
                  onPressed: running ? onPause : onStart,
                ),
              ),
              if (canSave) ...[
                const SizedBox(width: 12),
                Expanded(
                  child: GradientButton(
                    label: 'Lưu',
                    icon: LucideIcons.save,
                    loading: false,
                    gradient: const LinearGradient(
                      colors: [Color(0xFF2563EB), Color(0xFF1D4ED8)],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                    glowColor: Colors.transparent,
                    onPressed: onSave,
                  ),
                ),
              ],
            ],
          ),
          if (canSave) ...[
            const SizedBox(height: 8),
            Center(
              child: TextButton.icon(
                onPressed: onReset,
                icon: const Icon(LucideIcons.rotateCcw, size: 16),
                label: const Text('Đặt lại bộ đếm'),
              ),
            ),
          ],
          const SizedBox(height: 12),
          Divider(
            height: 1,
            color: isDark
                ? Colors.white.withValues(alpha: 0.08)
                : AppColors.border.withValues(alpha: 0.7),
          ),
          const SizedBox(height: 12),
          summaryAsync.when(
            data: (summary) {
              final hoursInt = summary.totalHours.floor();
              final minutesInt = ((summary.totalHours - hoursInt) * 60).round();
              final hoursText =
                  hoursInt > 0 ? '${hoursInt}h ${minutesInt}m' : '${minutesInt}m';
              return Row(
                children: [
                  Icon(
                    LucideIcons.clock,
                    size: 14,
                    color: isDark ? AppColors.darkTextMuted : AppColors.textMuted,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      'Tổng giờ · $summaryLabel',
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
                  const SizedBox(width: 8),
                  Text(
                    hoursText,
                    style: TextStyle(
                      color: isDark
                          ? AppColors.darkTextPrimary
                          : AppColors.textPrimary,
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      fontFeatures: AppTextStyles.tabularFigures,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.soft(AppColors.primary, isDark: isDark),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      '${summary.count} việc',
                      style: const TextStyle(
                        color: AppColors.primary,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        fontFeatures: AppTextStyles.tabularFigures,
                      ),
                    ),
                  ),
                ],
              );
            },
            loading: () => Row(
              children: [
                const SizedBox(
                  width: 12,
                  height: 12,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                const SizedBox(width: 8),
                Text(
                  'Đang tải thống kê giờ làm...',
                  style: TextStyle(
                    color: isDark
                        ? AppColors.darkTextMuted
                        : AppColors.textMuted,
                    fontSize: 12,
                  ),
                ),
              ],
            ),
            error: (_, _) => Row(
              children: [
                const Icon(
                  LucideIcons.clock,
                  size: 14,
                  color: AppColors.textMuted,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    'Tổng giờ làm: ${_formatMinutes(ref.watch(todayTotalMinutesProvider))}',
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
          ),
        ],
      ),
    );
  }
}

class _TaskSection extends StatefulWidget {
  const _TaskSection({
    super.key,
    required this.title,
    required this.count,
    required this.emptyText,
    required this.tasks,
    required this.done,
    required this.onTap,
    required this.onChecklist,
    this.scrollController,
    this.onEmptyAction,
    this.emptyActionLabel,
  });

  final String title;
  final int count;
  final String emptyText;
  final List<_TodayTask> tasks;
  final bool done;
  final ValueChanged<_TodayTask> onTap;
  final ValueChanged<_TodayTask> onChecklist;
  final ScrollController? scrollController;
  final VoidCallback? onEmptyAction;
  final String? emptyActionLabel;

  @override
  State<_TaskSection> createState() => _TaskSectionState();
}

class _TaskSectionState extends State<_TaskSection> {
  static const int _initialLimit = 15;
  static const int _pageSize = 20;
  int _limit = _initialLimit;

  @override
  void initState() {
    super.initState();
    widget.scrollController?.addListener(_onScroll);
  }

  @override
  void didUpdateWidget(covariant _TaskSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.scrollController != widget.scrollController) {
      oldWidget.scrollController?.removeListener(_onScroll);
      widget.scrollController?.addListener(_onScroll);
    }
    if (oldWidget.title != widget.title) {
      _limit = _initialLimit;
    }
  }

  @override
  void dispose() {
    widget.scrollController?.removeListener(_onScroll);
    super.dispose();
  }

  void _onScroll() {
    final controller = widget.scrollController;
    if (controller == null || !controller.hasClients) return;
    if (_limit >= widget.tasks.length) return;
    if (controller.position.pixels >=
        controller.position.maxScrollExtent - 200) {
      setState(() {
        _limit = (_limit + _pageSize).clamp(0, widget.tasks.length);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final tasks = widget.tasks;
    final visibleCount = _limit.clamp(0, tasks.length);
    final hasMore = tasks.length > visibleCount;

    return GlassCard(
      radius: 16,
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  widget.title,
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.onSurface,
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              GradientBadge(
                label: '${widget.count}',
                gradient: widget.done
                    ? AppColors.featureGrad(
                        AppColors.success,
                        AppColors.successLight,
                      )
                    : AppColors.featureGrad(
                        AppColors.timesheet,
                        AppColors.timesheetDeep,
                      ),
                fontSize: 12,
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (tasks.isEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    widget.emptyText,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (widget.onEmptyAction != null && widget.emptyActionLabel != null) ...[
                    const SizedBox(height: 12),
                    PressableScale(
                      onTap: widget.onEmptyAction!,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                        decoration: BoxDecoration(
                          color: AppColors.primary,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(LucideIcons.timer, size: 16, color: Colors.white),
                            const SizedBox(width: 8),
                            Text(
                              widget.emptyActionLabel!,
                              style: const TextStyle(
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
                ],
              ),
            )
          else ...[
            for (var i = 0; i < visibleCount; i++) ...[
              _TaskTile(
                task: tasks[i],
                done: widget.done,
                onTap: () => widget.onTap(tasks[i]),
                onChecklist: () => widget.onChecklist(tasks[i]),
              ),
              if (i != visibleCount - 1)
                Divider(
                  height: 1,
                  indent: 50,
                  color: Theme.of(context).brightness == Brightness.dark
                      ? Colors.white.withValues(alpha: 0.06)
                      : AppColors.border,
                ),
            ],
            if (hasMore) ...[
              const SizedBox(height: 8),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      'Đang tải thêm task ($visibleCount/${tasks.length})...',
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ] else if (tasks.length > _initialLimit) ...[
              const SizedBox(height: 6),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Center(
                  child: Text(
                    'Đã hiển thị tất cả ${tasks.length} task',
                    style: TextStyle(
                      color: Theme.of(context)
                          .colorScheme
                          .onSurfaceVariant
                          .withValues(alpha: 0.7),
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ),
            ],
          ],
        ],
      ),
    );
  }
}

class _TimesheetEntriesSection extends StatelessWidget {
  const _TimesheetEntriesSection({
    super.key,
    required this.entries,
    required this.onDelete,
    this.filter,
    this.onSwitchToMonth,
  });

  final List<TimesheetEntry> entries;
  final ValueChanged<String> onDelete;
  final TimesheetFilterState? filter;
  final VoidCallback? onSwitchToMonth;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    if (entries.isEmpty) {
      final isToday = filter?.presetName == 'Hôm nay';
      return GlassCard(
        radius: 20,
        padding: const EdgeInsets.symmetric(vertical: 36, horizontal: 20),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                LucideIcons.clockAlert,
                size: 40,
                color: isDark ? Colors.white38 : AppColors.textMuted,
              ),
              const SizedBox(height: 12),
              Text(
                isToday ? 'Chưa có nhật ký hôm nay' : 'Chưa có nhật ký giờ nào',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                  color: isDark ? Colors.white : AppColors.textPrimary,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                isToday
                    ? 'Bạn chưa ghi nhận giờ làm việc nào hôm nay. Bấm nút dưới để xem nhật ký của tháng này.'
                    : 'Bấm vào đồng hồ đếm giờ hoặc chọn task cần làm để ghi nhận thời gian.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 13,
                  color: isDark ? Colors.white60 : AppColors.textSecondary,
                ),
              ),
              if (isToday && onSwitchToMonth != null) ...[
                const SizedBox(height: 16),
                PressableScale(
                  onTap: onSwitchToMonth,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                    decoration: BoxDecoration(
                      color: AppColors.primary,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(LucideIcons.calendarRange, size: 16, color: Colors.white),
                        SizedBox(width: 8),
                        Text(
                          'Xem nhật ký tháng này',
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
            ],
          ),
        ),
      );
    }

    return Column(
      children: [
        for (final entry in entries)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: GlassCard(
              radius: 18,
              padding: const EdgeInsets.all(14),
              child: Row(
                children: [
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      color: const Color(0xFF00C83A).withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: const Icon(
                      LucideIcons.clock,
                      color: Color(0xFF00C83A),
                      size: 20,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          entry.taskName.isNotEmpty ? entry.taskName : 'Ghi nhận công việc',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w700,
                            color: isDark ? Colors.white : AppColors.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Row(
                          children: [
                            Icon(
                              LucideIcons.calendar,
                              size: 13,
                              color: isDark ? Colors.white54 : AppColors.textSecondary,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              Dates.dateVi(entry.workedDate),
                              style: TextStyle(
                                fontSize: 12,
                                color: isDark ? Colors.white60 : AppColors.textSecondary,
                              ),
                            ),
                            const SizedBox(width: 10),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                              decoration: BoxDecoration(
                                color: const Color(0xFF00C83A).withValues(alpha: 0.15),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(
                                '${entry.durationMinutes} phút',
                                style: const TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w800,
                                  color: Color(0xFF00C83A),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: Icon(
                      LucideIcons.trash2,
                      size: 18,
                      color: isDark ? Colors.white38 : AppColors.textMuted,
                    ),
                    tooltip: 'Xóa dòng ghi giờ',
                    onPressed: () => onDelete(entry.id),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class _TaskTile extends StatelessWidget {
  const _TaskTile({
    required this.task,
    required this.done,
    required this.onTap,
    required this.onChecklist,
  });

  final _TodayTask task;
  final bool done;
  final VoidCallback onTap;
  final VoidCallback onChecklist;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return PressableScale(
      onTap: onTap,
      scale: 0.99,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Row(
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: isDark ? const Color(0xFF0F172A) : AppColors.soft(task.accent),
                borderRadius: BorderRadius.circular(10),
                border: isDark
                    ? Border.all(color: Colors.white.withValues(alpha: 0.08))
                    : null,
              ),
              child: Icon(
                done
                    ? LucideIcons.checkCircle2
                    : LucideIcons.listTodo,
                color: done
                    ? const Color(0xFF00C83A)
                    : (isDark ? const Color(0xFF00C83A) : task.accent),
                size: 18,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    task.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: done
                          ? (isDark ? AppColors.darkTextMuted : AppColors.textSecondary)
                          : Theme.of(context).colorScheme.onSurface,
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      height: 1.3,
                      decoration: done ? TextDecoration.lineThrough : null,
                    ),
                  ),
                  if (task.projectName != null &&
                      task.projectName!.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        const Icon(
                          LucideIcons.folderKanban,
                          color: AppColors.textMuted,
                          size: 12,
                        ),
                        const SizedBox(width: 4),
                        Flexible(
                          child: Text(
                            task.projectName!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: isDark ? AppColors.darkTextMuted : AppColors.textSecondary,
                              fontSize: 12,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                        if (task.userName != null && task.userName!.isNotEmpty) ...[
                          const SizedBox(width: 8),
                          Icon(LucideIcons.user, size: 12, color: isDark ? Colors.white38 : AppColors.textMuted),
                          const SizedBox(width: 4),
                          Flexible(
                            child: Text(
                              task.userName!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: isDark ? AppColors.darkTextMuted : AppColors.textMuted,
                                fontSize: 12,
                                fontWeight: FontWeight.w400,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ] else if (task.userName != null && task.userName!.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        Icon(LucideIcons.user, size: 12, color: isDark ? Colors.white38 : AppColors.textMuted),
                        const SizedBox(width: 4),
                        Expanded(
                          child: Text(
                            task.userName!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: isDark ? AppColors.darkTextMuted : AppColors.textMuted,
                              fontSize: 12,
                              fontWeight: FontWeight.w400,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],

                  if ((task.tag.trim().isNotEmpty &&
                          task.tag.trim().toLowerCase() != 'công việc') ||
                      task.tags.isNotEmpty ||
                      done) ...[
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        if (task.tag.trim().isNotEmpty &&
                            task.tag.trim().toLowerCase() != 'công việc')
                          _TagPill(label: task.tag, color: task.accent),
                        for (final tag in task.tags)
                          _TagPill(
                            label: tag,
                            color:
                                AppColors.fromHex(task.tagHexColors[tag]) ??
                                AppColors.textMuted,
                          ),
                        if (done) ...[
                          Text(
                            _formatTaskDuration(task.logged),
                            style: const TextStyle(
                              color: AppColors.textSecondary,
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                  if (done && task.note.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      task.note,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: AppColors.textMuted,
                        fontSize: 12,
                        fontWeight: FontWeight.w400,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 8),
            PressableScale(
              onTap: onChecklist,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: AppColors.soft(task.workflowStatus.color),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: task.workflowStatus.color.withValues(alpha: 0.14),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      task.workflowStatus.icon,
                      color: task.workflowStatus.color,
                      size: 14,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      task.workflowStatus.label,
                      style: TextStyle(
                        color: task.workflowStatus.color,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TaskDetailSheet extends ConsumerStatefulWidget {
  const _TaskDetailSheet({
    required this.task,
    required this.onComplete,
    required this.onUpdate,
    required this.onLogTime,
    required this.onStatusChange,
    required this.onStatusPicker,
    this.initialStatus,
  });

  final _TodayTask task;

  final Future<void> Function(_TaskLogResult result) onComplete;
  final Future<void> Function(_TaskLogResult result) onUpdate;
  final Future<void> Function(_TaskLogResult result) onLogTime;
  final Future<void> Function(_TaskWorkflowStatus status) onStatusChange;
  final Future<_TaskWorkflowStatus?> Function() onStatusPicker;
  final _TaskWorkflowStatus? initialStatus;

  @override
  ConsumerState<_TaskDetailSheet> createState() => _TaskDetailSheetState();
}

class _TaskDetailSheetState extends ConsumerState<_TaskDetailSheet> {
  late final TextEditingController _noteController;
  late _TaskWorkflowStatus _status;
  late TimesheetDuration _duration;
  bool _saving = false;
  bool _noteError = false;
  String? _validationError;
  _TodayTask? _detailedTask;

  _TodayTask get task => _detailedTask ?? widget.task;

  @override
  void initState() {
    super.initState();
    _noteController = TextEditingController(text: task.note);
    _status = widget.initialStatus ?? task.workflowStatus;
    _duration = durationBucketForElapsed(
      task.logged == Duration.zero ? const Duration(minutes: 30) : task.logged,
    );
    _loadTaskDetail();
  }

  Future<void> _loadTaskDetail() async {
    try {
      final repo = ref.read(taskRepositoryProvider);
      final fullTask = await repo.getTaskDetail(widget.task.id);
      if (mounted) {
        final lastLogDuration = (widget.task.logged != Duration.zero)
            ? widget.task.logged
            : ((fullTask.lastLogHours != null && fullTask.lastLogHours! > 0)
                ? Duration(minutes: (fullTask.lastLogHours! * 60).round())
                : Duration.zero);
        final lastLogNote = widget.task.note.trim().isNotEmpty
            ? widget.task.note
            : (fullTask.lastLogNote ?? '');

        setState(() {
          _detailedTask = _TodayTask(
            id: fullTask.id,
            userId: fullTask.userId,
            title: fullTask.title,
            description: (fullTask.description != null &&
                    fullTask.description!.trim().isNotEmpty)
                ? fullTask.description
                : widget.task.description,
            tag: fullTask.category.label,
            projectId: fullTask.projectId ?? widget.task.projectId,
            projectName: fullTask.projectName ?? widget.task.projectName,
            userName: fullTask.userName ?? widget.task.userName,
            partnerName: fullTask.partnerName ?? widget.task.partnerName,
            dateAssign: fullTask.dateAssign ?? widget.task.dateAssign,
            tags: fullTask.tags.isNotEmpty ? fullTask.tags : widget.task.tags,
            tagHexColors: fullTask.tagHexColors.isNotEmpty ? fullTask.tagHexColors : widget.task.tagHexColors,
            allocatedHours: fullTask.allocatedHours ?? widget.task.allocatedHours,
            spentHours: fullTask.spentHours ?? widget.task.spentHours,
            remainingHours: fullTask.remainingHours ?? widget.task.remainingHours,
            stageName: fullTask.stageName ?? widget.task.stageName,
            state: fullTask.state ?? widget.task.state,
            workflowStatus: widget.task.workflowStatus,
            accent: widget.task.accent,
            icon: widget.task.icon,
            dueDate: fullTask.dueDate,
            createdAt: fullTask.createdAt,
            done: widget.task.done,
            logged: lastLogDuration,
            note: lastLogNote,
            completedAt: fullTask.completedAt ?? widget.task.completedAt,
            lastLogDate: widget.task.lastLogDate,
            timesheetId: widget.task.timesheetId,
            subtasks: fullTask.subtasks.isNotEmpty
                ? fullTask.subtasks
                : widget.task.subtasks,
          );
          if (_noteController.text.trim().isEmpty && lastLogNote.isNotEmpty) {
            _noteController.text = lastLogNote;
          }
          if (widget.task.logged == Duration.zero && lastLogDuration > Duration.zero) {
            _duration = durationBucketForElapsed(lastLogDuration);
          }
        });
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    _noteController.dispose();
    super.dispose();
  }

  Future<void> _saveComplete() async {
    final note = _noteController.text.trim();
    if (note.isEmpty) {
      HapticFeedback.mediumImpact();
      setState(() {
        _noteError = true;
        _validationError =
            'Vui lòng nhập nội dung công việc đã làm trước khi lưu.';
      });
      showTopNotification(
        context,
        message: 'Vui lòng nhập nội dung công việc đã làm.',
        isError: true,
      );
      return;
    }
    setState(() {
      _noteError = false;
      _validationError = null;
      _saving = true;
    });
    try {
      final result = _TaskLogResult(note: note, duration: _duration.duration);
      if (task.done) {
        // Already completed → update the only timesheet entry we own.
        await widget.onUpdate(result);
      } else if (_status == _TaskWorkflowStatus.done) {
        // User flipped the workflow status to "Hoàn thành" inside this
        // sheet → write a fresh entry and mark the task done atomically.
        await widget.onComplete(result);
      } else {
        if (_status != task.workflowStatus) {
          await widget.onStatusChange(_status);
        }
        // Task đang mở: lưu workflow đã chọn rồi thêm dòng timesheet mới.
        await widget.onLogTime(result);
      }
      if (mounted) Navigator.pop(context);
    } catch (_) {
      // Parent action already shows the backend error.
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _openStatusPicker() async {
    final status = await widget.onStatusPicker();
    if (status == null) return;
    setState(() => _status = status);
  }

  /// Outbound label for the editor's save button — communicates the
  /// three-way save semantics so the user always knows what tapping
  /// the button actually does.
  String _editorSaveLabel() {
    if (task.done) return 'Cập nhật task';
    if (_status == _TaskWorkflowStatus.done) {
      return 'Lưu & đánh dấu hoàn thành';
    }
    return 'Lưu log công việc';
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.only(
          left: 12,
          right: 12,
          bottom: MediaQuery.viewInsetsOf(context).bottom + 10,
        ),
        child: Container(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.88,
          ),
          padding: const EdgeInsets.fromLTRB(18, 10, 18, 18),
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF1E293B) : Colors.white,
            borderRadius: BorderRadius.circular(28),
            border: isDark
                ? Border.all(color: Colors.white.withValues(alpha: 0.08))
                : null,
            boxShadow: const [
              BoxShadow(
                color: Color(0x3F000000),
                blurRadius: 24,
                offset: Offset(0, -8),
              ),
            ],
          ),
          child: SingleChildScrollView(
            physics: const ClampingScrollPhysics(),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 44,
                    height: 5,
                    decoration: BoxDecoration(
                      color: isDark ? Colors.white24 : AppColors.border,
                      borderRadius: BorderRadius.circular(99),
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    IconButton(
                      onPressed: () => Navigator.of(context).pop(),
                      icon: Icon(
                        LucideIcons.x,
                        color: isDark ? Colors.white70 : AppColors.textSecondary,
                      ),
                      tooltip: 'Hủy',
                      visualDensity: VisualDensity.compact,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      'Chi tiết task',
                      style: TextStyle(
                        color: isDark ? Colors.white : AppColors.textPrimary,
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: isDark
                            ? const Color(0xFF0F172A)
                            : AppColors.soft(task.accent),
                        borderRadius: BorderRadius.circular(12),
                        border: isDark
                            ? Border.all(color: Colors.white.withValues(alpha: 0.08))
                            : null,
                      ),
                      child: Icon(
                        task.done ? LucideIcons.checkCircle2 : LucideIcons.listTodo,
                        color: const Color(0xFF00C83A),
                        size: 20,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            task.title,
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: isDark ? Colors.white : AppColors.textPrimary,
                              fontSize: 17,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              _TagPill(label: task.tag, color: task.accent),
                              StatusPill(
                                label: _status.label,
                                color: _status.color,
                                icon: _status.icon,
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                if (task.projectName != null &&
                    task.projectName!.isNotEmpty) ...[
                  const SizedBox(height: 14),
                  _TaskInfoBlock(
                    icon: LucideIcons.folderKanban,
                    label: 'Project',
                    value: task.projectName!,
                  ),
                ],
                if (task.userName != null && task.userName!.isNotEmpty) ...[
                  const SizedBox(height: 14),
                  _TaskInfoBlock(
                    icon: LucideIcons.user,
                    label: 'Người thực hiện',
                    value: task.userName!,
                  ),
                ],
                if (task.dateAssign != null) ...[
                  const SizedBox(height: 14),
                  _TaskInfoBlock(
                    icon: LucideIcons.calendar,
                    label: 'Ngày phân công',
                    value: Dates.isoDate(task.dateAssign!),
                  ),
                ],
                if (task.partnerName != null &&
                    task.partnerName!.isNotEmpty) ...[
                  const SizedBox(height: 14),
                  _TaskInfoBlock(
                    icon: LucideIcons.building2,
                    label: 'Khách hàng',
                    value: task.partnerName!,
                  ),
                ],
                const SizedBox(height: 14),
                _TaskInfoBlock(
                  icon: LucideIcons.alignLeft,
                  label: 'Mô tả task',
                  value: task.description?.trim().isNotEmpty == true
                      ? task.description!.trim()
                      : 'Chưa có mô tả.',
                  multiline: true,
                ),
                if (task.tags.isNotEmpty) ...[
                  const SizedBox(height: 14),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final tag in task.tags)
                        _TagPill(
                          label: tag,
                          color:
                              AppColors.fromHex(task.tagHexColors[tag]) ??
                              AppColors.textMuted,
                        ),
                    ],
                  ),
                ],
                const SizedBox(height: 18),
                Row(
                  children: [
                    Expanded(
                      child: _TaskDetailMetric(
                        icon: LucideIcons.timer,
                        label: 'Lần log gần nhất',
                        value: _formatTaskDuration(task.logged),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: _TaskDetailMetric(
                        icon: LucideIcons.checkCircle2,
                        label: 'Hoàn thành lúc',
                        value: task.completedAt == null
                            ? 'Đang thực hiện'
                            : Dates.hm(task.completedAt!),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: _TaskDetailMetric(
                        icon: LucideIcons.hourglass,
                        label: 'Tổng thời gian cho phép',
                        value: _formatHours(task.allocatedHours),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: _TaskDetailMetric(
                        icon: LucideIcons.activity,
                        label: 'Tổng thời gian đã làm',
                        value: _formatHours(task.spentHours),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: _TaskDetailMetric(
                        icon: LucideIcons.gauge,
                        label: 'Còn lại',
                        value: _formatHours(task.remainingHours),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: _TaskDetailMetric(
                        icon: LucideIcons.workflow,
                        label: 'Stage',
                        value: task.stageName ?? 'Chưa có dữ liệu',
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 18),
                Text(
                  'Trạng thái task',
                  style: TextStyle(
                    color: isDark ? Colors.white : AppColors.textPrimary,
                    fontSize: 14,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                const SizedBox(height: 10),
                _TaskChecklistButton(
                  status: _status,
                  enabled: !task.done,
                  onTap: task.done ? null : _openStatusPicker,
                ),
                const SizedBox(height: 16),
                // Always-on edit affordance: the user can record time/note
                // on any task — open or done. Save semantics depend on the
                // workflow status (see [_saveComplete]).
                TaskChecklistEditor(
                  noteController: _noteController,
                  duration: _duration,
                  saving: _saving,
                  hasError: _noteError,
                  errorMessage: _validationError,
                  initialSubtasks: task.subtasks,
                  onDurationChanged: _saving
                      ? null
                      : (duration) {
                          setState(() => _duration = duration);
                        },
                  onSave: _saving ? null : _saveComplete,
                  saveLabel: _editorSaveLabel(),
                ),
                const SizedBox(height: 20),
                _TaskChatterSection(taskId: widget.task.id),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _TaskInfoBlock extends StatelessWidget {
  const _TaskInfoBlock({
    required this.icon,
    required this.label,
    required this.value,
    this.multiline = false,
  });

  final IconData icon;
  final String label;
  final String value;
  final bool multiline;

  Widget _buildValueWidget(BuildContext context, String cleanValue) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    if (!multiline) {
      return Text(
        cleanValue,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          color: isDark ? Colors.white : AppColors.textPrimary,
          fontSize: 14,
          fontWeight: FontWeight.w800,
          height: 1.35,
        ),
      );
    }

    final defaultStyle = TextStyle(
      color: isDark ? Colors.white : AppColors.textPrimary,
      fontSize: 14,
      fontWeight: FontWeight.w700,
      height: 1.45,
    );

    final linkStyle = defaultStyle.copyWith(
      color: const Color(0xFF38BDF8),
      fontWeight: FontWeight.w800,
      decoration: TextDecoration.underline,
    );

    final regex = RegExp(
      r'((https?://[^\s<]+)|(www\.[^\s<]+)|([a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}))',
      caseSensitive: false,
    );

    final spans = <InlineSpan>[];
    int start = 0;

    for (final match in regex.allMatches(cleanValue)) {
      if (match.start > start) {
        spans.add(TextSpan(text: cleanValue.substring(start, match.start)));
      }
      final matchedText = match.group(0)!;
      spans.add(
        TextSpan(
          text: matchedText,
          style: linkStyle,
        ),
      );
      start = match.end;
    }

    if (start < cleanValue.length) {
      spans.add(TextSpan(text: cleanValue.substring(start)));
    }

    return SelectableText.rich(
      TextSpan(children: spans, style: defaultStyle),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final cleanValue = cleanHtmlText(value);
    final displayValue = cleanValue.isEmpty ? value : cleanValue;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF0F172A) : const Color(0xFFF3F6FC),
        borderRadius: BorderRadius.circular(16),
        border: isDark
            ? Border.all(color: Colors.white.withValues(alpha: 0.06))
            : null,
      ),
      child: Row(
        crossAxisAlignment: multiline
            ? CrossAxisAlignment.start
            : CrossAxisAlignment.center,
        children: [
          Icon(icon, color: const Color(0xFF00C83A), size: 18),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    color: isDark ? Colors.white60 : AppColors.textMuted,
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 4),
                _buildValueWidget(context, displayValue),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _TaskStatusChip extends StatelessWidget {
  const _TaskStatusChip({
    required this.status,
    required this.selected,
    required this.onTap,
  });

  final _TaskWorkflowStatus status;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return PressableScale(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
        decoration: BoxDecoration(
          color: selected
              ? (isDark ? status.color.withValues(alpha: 0.2) : AppColors.soft(status.color))
              : (isDark ? const Color(0xFF0F172A) : AppColors.surface),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: selected
                ? status.color
                : (isDark ? Colors.white.withValues(alpha: 0.08) : AppColors.border),
            width: selected ? 1.4 : 1,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(status.icon, size: 15, color: status.color),
            const SizedBox(width: 6),
            Text(
              status.label,
              style: TextStyle(
                color: selected
                    ? status.color
                    : (isDark ? Colors.white70 : AppColors.textSecondary),
                fontSize: 14,
                fontWeight: FontWeight.w900,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TaskChecklistButton extends StatelessWidget {
  const _TaskChecklistButton({
    required this.status,
    required this.enabled,
    required this.onTap,
  });

  final _TaskWorkflowStatus status;
  final bool enabled;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return PressableScale(
      onTap: onTap,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: isDark
              ? const Color(0xFF0F172A)
              : AppColors.soft(status.color),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: status.color.withValues(alpha: isDark ? 0.35 : 0.18),
          ),
        ),
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: status.color,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Icon(status.icon, color: Colors.white, size: 20),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                status.label,
                style: TextStyle(
                  color: status.color,
                  fontSize: 17,
                  fontWeight: FontWeight.w900,
                ),
              ),
            ),
            Icon(
              enabled ? LucideIcons.chevronDown : LucideIcons.lock,
              color: status.color,
              size: 20,
            ),
          ],
        ),
      ),
    );
  }
}

class _TaskStatusPickerSheet extends StatelessWidget {
  const _TaskStatusPickerSheet({required this.current});

  final _TaskWorkflowStatus current;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
        child: Container(
          padding: const EdgeInsets.fromLTRB(18, 10, 18, 18),
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF1E293B) : Colors.white,
            borderRadius: BorderRadius.circular(26),
            border: isDark
                ? Border.all(color: Colors.white.withValues(alpha: 0.08))
                : null,
            boxShadow: const [
              BoxShadow(
                color: Color(0x3F000000),
                blurRadius: 22,
                offset: Offset(0, -8),
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 44,
                  height: 5,
                  decoration: BoxDecoration(
                    color: isDark ? Colors.white24 : AppColors.border,
                    borderRadius: BorderRadius.circular(99),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Text(
                'Chọn trạng thái task',
                style: TextStyle(
                  color: isDark ? Colors.white : AppColors.textPrimary,
                  fontSize: 18,
                  fontWeight: FontWeight.w900,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                'Chỉ trạng thái Hoàn thành mới mở checklist nhập nội dung và thời gian.',
                style: TextStyle(
                  color: isDark ? Colors.white70 : AppColors.textSecondary,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  height: 1.35,
                ),
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final status in _TaskWorkflowStatus.values)
                    _TaskStatusChip(
                      status: status,
                      selected: current == status,
                      onTap: status == _TaskWorkflowStatus.approved
                          ? null // Disabled for Employee (Manager only)
                          : () => Navigator.pop(context, status),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

enum _TaskWorkflowStatus {
  inProgress,
  changeRequest,
  approved,
  canceled,
  done;

  static _TaskWorkflowStatus fromRaw({
    required bool isDone,
    String? state,
    String? stageName,
  }) {
    if (isDone) return _TaskWorkflowStatus.done;
    final raw = '${state ?? ''} ${stageName ?? ''}'.toLowerCase();
    if (raw.contains('done') || raw.contains('hoàn thành') || raw.contains('xong') || raw.contains('closed') || raw.contains('đã đóng')) {
      return done;
    }
    if (raw.contains('cancel') || raw.contains('hủy') || raw.contains('huỷ')) {
      return canceled;
    }
    if (raw.contains('approved') || raw.contains('chấp thuận')) {
      return approved;
    }
    if (raw.contains('change') || raw.contains('thay đổi')) {
      return changeRequest;
    }
    return inProgress;
  }

  String get label => switch (this) {
    inProgress => 'Đang làm',
    changeRequest => 'Thay đổi yêu cầu',
    approved => 'Được chấp thuận',
    canceled => 'Huỷ',
    done => 'Hoàn thành',
  };

  String get apiValue => switch (this) {
    inProgress => 'in_progress',
    changeRequest => 'changes_requested',
    approved => 'approved',
    canceled => 'canceled',
    done => 'done',
  };

  IconData get icon => switch (this) {
    inProgress => LucideIcons.loader,
    changeRequest => LucideIcons.refreshCcw,
    approved => LucideIcons.badgeCheck,
    canceled => LucideIcons.circleX,
    done => LucideIcons.checkCircle2,
  };

  Color get color => switch (this) {
    inProgress => const Color(0xFF3B82F6),
    changeRequest => AppColors.warning,
    approved => const Color(0xFF10B981),
    canceled => AppColors.danger,
    done => AppColors.success,
  };
}

class _TaskDetailMetric extends StatelessWidget {
  const _TaskDetailMetric({
    required this.icon,
    required this.label,
    required this.value,
  });

  final IconData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF0F172A) : const Color(0xFFF3F6FC),
        borderRadius: BorderRadius.circular(16),
        border: isDark
            ? Border.all(color: Colors.white.withValues(alpha: 0.06))
            : null,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: const Color(0xFF00C83A), size: 18),
          const SizedBox(height: 10),
          Text(
            label,
            style: TextStyle(
              color: isDark ? Colors.white60 : AppColors.textMuted,
              fontSize: 11,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: isDark ? Colors.white : AppColors.textPrimary,
              fontSize: 14,
              fontWeight: FontWeight.w900,
            ),
          ),
        ],
      ),
    );
  }
}

class _TimerSaveSheet extends ConsumerStatefulWidget {
  const _TimerSaveSheet({required this.duration});

  final Duration duration;

  @override
  ConsumerState<_TimerSaveSheet> createState() => _TimerSaveSheetState();
}

class _TimerSaveSheetState extends ConsumerState<_TimerSaveSheet> {
  final _note = TextEditingController();
  late Future<List<_TimerProjectTasks>> _projectTaskGroupsFuture;
  late Future<List<TimesheetProjectOption>> _allProjectsFuture;
  String? _expandedProjectId;
  Task? _selectedTask;
  TimesheetProjectOption? _selectedProject;
  String? _validationError;
  bool _noteError = false;
  bool _taskError = false;

  @override
  void initState() {
    super.initState();
    _projectTaskGroupsFuture = _loadProjectTaskGroups();
    _allProjectsFuture = _loadAllProjects();
  }

  Future<List<TimesheetProjectOption>> _loadAllProjects() async {
    try {
      final projects = await ref.read(taskActionsProvider).listProjects();
      if (projects.isNotEmpty) return projects;
    } catch (_) {}
    return const <TimesheetProjectOption>[];
  }

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  Future<List<_TimerProjectTasks>> _loadProjectTaskGroups() async {
    final actions = ref.read(taskActionsProvider);
    final allTasks = await actions.listAllTasks();

    final groupsMap = <String, ({TimesheetProjectOption project, List<Task> tasks})>{};
    for (final task in allTasks) {
      if (task.isCompleted) continue;
      final projId = task.projectId ?? '0';
      final projName = (task.projectName != null && task.projectName != 'Project' && task.projectName!.isNotEmpty)
          ? task.projectName!
          : 'Dự án khác';
      final existing = groupsMap[projId];
      if (existing == null) {
        groupsMap[projId] = (
          project: TimesheetProjectOption(id: projId, name: projName),
          tasks: [task],
        );
      } else {
        existing.tasks.add(task);
      }
    }

    return groupsMap.values
        .map((g) => _TimerProjectTasks(project: g.project, tasks: g.tasks))
        .toList();
  }

  void _toggleProject(_TimerProjectTasks group) {
    final project = group.project;
    final isExpanded = _expandedProjectId == project.id;
    setState(() {
      _expandedProjectId = isExpanded ? null : project.id;
      _selectedProject = project;
      if (!group.tasks.any((task) => task.id == _selectedTask?.id)) {
        _selectedTask = null;
      }
      _taskError = false;
      if (_validationError != null) {
        _validationError = null;
      }
    });
  }

  void _submit() {
    final note = _note.text.trim();
    if (note.isEmpty) {
      HapticFeedback.mediumImpact();
      setState(() {
        _noteError = true;
        _taskError = false;
        _validationError = 'Vui lòng nhập nội dung công việc đã làm trước khi lưu.';
      });
      showTopNotification(
        context,
        message: 'Vui lòng nhập nội dung công việc đã làm.',
        isError: true,
      );
      return;
    }
    final task = _selectedTask;
    final project = _selectedProject;
    final int? projectIdInt = int.tryParse(project?.id ?? task?.projectId ?? '');

    // RC-01: Bắt buộc chọn dự án hoặc task hợp lệ trước khi lưu
    if (task == null && (projectIdInt == null || projectIdInt <= 0)) {
      HapticFeedback.mediumImpact();
      setState(() {
        _taskError = true;
        _validationError = 'Vui lòng chọn Dự án hoặc Task để ghi nhận thời gian.';
      });
      showTopNotification(
        context,
        message: 'Vui lòng chọn Dự án hoặc Task để ghi nhận thời gian.',
        isError: true,
      );
      return;
    }

    Navigator.pop(
      context,
      _TimerSaveResult(
        task: task,
        note: note,
        projectId: projectIdInt,
        projectName: project?.name ?? task?.projectName,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.only(
          left: 12,
          right: 12,
          bottom: MediaQuery.viewInsetsOf(context).bottom + 10,
        ),
        child: Container(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.86,
          ),
          padding: const EdgeInsets.fromLTRB(18, 10, 18, 18),
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF1E293B) : Colors.white,
            borderRadius: BorderRadius.circular(28),
            border: isDark
                ? Border.all(color: Colors.white.withValues(alpha: 0.08))
                : null,
            boxShadow: const [
              BoxShadow(
                color: Color(0x3F000000),
                blurRadius: 24,
                offset: Offset(0, -8),
              ),
            ],
          ),
          child: SingleChildScrollView(
            physics: const ClampingScrollPhysics(),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 44,
                    height: 5,
                    decoration: BoxDecoration(
                      color: isDark ? Colors.white24 : AppColors.border,
                      borderRadius: BorderRadius.circular(99),
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    IconButton(
                      onPressed: () => Navigator.pop(context),
                      icon: Icon(
                        LucideIcons.x,
                        color: isDark ? Colors.white70 : AppColors.textSecondary,
                      ),
                      tooltip: 'Hủy',
                      visualDensity: VisualDensity.compact,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      'Hủy',
                      style: TextStyle(
                        color: isDark ? Colors.white70 : AppColors.textSecondary,
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: isDark
                            ? const Color(0xFF00C83A).withValues(alpha: 0.15)
                            : AppColors.soft(const Color(0xFF00C83A)),
                        borderRadius: BorderRadius.circular(15),
                      ),
                      child: const Icon(
                        LucideIcons.timer,
                        color: Color(0xFF00C83A),
                        size: 22,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Lưu thời gian',
                            style: TextStyle(
                              color: isDark ? Colors.white : AppColors.textPrimary,
                              fontSize: 19,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'Đã đếm ${_formatDuration(widget.duration)}',
                            style: TextStyle(
                              color: isDark ? Colors.white70 : AppColors.textSecondary,
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                if (_validationError != null) ...[
                  Container(
                    margin: const EdgeInsets.only(bottom: 12),
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    decoration: BoxDecoration(
                      color: isDark ? const Color(0xFF450A0A) : const Color(0xFFFFF0F2),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: AppColors.danger.withValues(alpha: 0.4)),
                    ),
                    child: Row(
                      children: [
                        const Icon(LucideIcons.triangleAlert, color: AppColors.danger, size: 18),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            _validationError!,
                            style: const TextStyle(
                              color: AppColors.danger,
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                TextField(
                  controller: _note,
                  maxLines: 4,
                  minLines: 3,
                  onChanged: (_) {
                    if (_noteError || _validationError != null) {
                      setState(() {
                        _noteError = false;
                        _validationError = null;
                      });
                    }
                  },
                  style: TextStyle(
                    color: isDark ? Colors.white : AppColors.textPrimary,
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                  decoration: InputDecoration(
                    hintText: 'Bạn đã làm những gì?',
                    hintStyle: TextStyle(
                      color: isDark ? Colors.white38 : AppColors.textMuted,
                      fontWeight: FontWeight.w500,
                    ),
                    filled: true,
                    fillColor: _noteError
                        ? (isDark ? const Color(0xFF450A0A) : const Color(0xFFFFF0F2))
                        : (isDark ? const Color(0xFF0F172A) : const Color(0xFFF3F6FC)),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(16),
                      borderSide: _noteError
                          ? const BorderSide(color: AppColors.danger, width: 1.5)
                          : (isDark
                              ? BorderSide(color: Colors.white.withValues(alpha: 0.08))
                              : BorderSide.none),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(16),
                      borderSide: _noteError
                          ? const BorderSide(color: AppColors.danger, width: 2.0)
                          : const BorderSide(color: Color(0xFF00C83A), width: 1.5),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  'Chọn project và task được giao',
                  style: TextStyle(
                    color: isDark ? Colors.white : AppColors.textPrimary,
                    fontSize: 14,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                const SizedBox(height: 8),
                FutureBuilder<List<_TimerProjectTasks>>(
                  future: _projectTaskGroupsFuture,
                  builder: (context, snapshot) {
                    if (snapshot.connectionState == ConnectionState.waiting) {
                      return const _TimerSheetStatus(
                        icon: LucideIcons.loaderCircle,
                        message: 'Đang tải project và task...',
                      );
                    }
                    if (snapshot.hasError) {
                      return _TimerSheetStatus(
                        icon: LucideIcons.triangleAlert,
                        message: describeError(snapshot.error!),
                        isError: true,
                      );
                    }
                    final groups =
                        snapshot.data ?? const <_TimerProjectTasks>[];
                    if (groups.isEmpty) {
                      return FutureBuilder<List<TimesheetProjectOption>>(
                        future: _allProjectsFuture,
                        builder: (context, projSnapshot) {
                          final projects = projSnapshot.data ?? const <TimesheetProjectOption>[];
                          if (projects.isEmpty) {
                            return const _TimerSheetStatus(
                              icon: LucideIcons.triangleAlert,
                              message: 'Chưa có dự án nào được phân quyền trên hệ thống Vua Hệ Thống.',
                              isError: true,
                            );
                          }
                          final activeProject = _selectedProject ?? projects.first;
                          return Container(
                            margin: const EdgeInsets.only(bottom: 8),
                            padding: const EdgeInsets.all(14),
                            decoration: BoxDecoration(
                              color: isDark
                                  ? const Color(0xFF0F172A)
                                  : const Color(0xFFF3F6FC),
                              borderRadius: BorderRadius.circular(18),
                              border: Border.all(
                                color: isDark
                                    ? Colors.white.withValues(alpha: 0.08)
                                    : AppColors.border,
                              ),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    const Icon(
                                      LucideIcons.sparkles,
                                      color: Color(0xFF00C83A),
                                      size: 18,
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        'Ghi nhận công việc tự do',
                                        style: TextStyle(
                                          color: isDark
                                              ? Colors.white
                                              : AppColors.textPrimary,
                                          fontSize: 13,
                                          fontWeight: FontWeight.w800,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  'Bạn chưa có task được giao. Thời gian sẽ được lưu vào dự án bạn chọn:',
                                  style: TextStyle(
                                    color: isDark
                                        ? Colors.white60
                                        : AppColors.textSecondary,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                                const SizedBox(height: 10),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                  ),
                                  decoration: BoxDecoration(
                                    color: isDark
                                        ? const Color(0xFF1E293B)
                                        : Colors.white,
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(
                                      color: isDark
                                          ? Colors.white.withValues(alpha: 0.1)
                                          : AppColors.border,
                                    ),
                                  ),
                                  child: DropdownButtonHideUnderline(
                                    child: DropdownButton<String>(
                                      value: activeProject.id,
                                      isExpanded: true,
                                      icon: const Icon(
                                        LucideIcons.chevronDown,
                                        size: 18,
                                      ),
                                      dropdownColor: isDark
                                          ? const Color(0xFF1E293B)
                                          : Colors.white,
                                      items: [
                                        for (final p in projects)
                                          DropdownMenuItem(
                                            value: p.id,
                                            child: Text(
                                              p.name,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                color: isDark
                                                    ? Colors.white
                                                    : AppColors.textPrimary,
                                                fontSize: 13,
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                          ),
                                      ],
                                      onChanged: (val) {
                                        if (val == null) return;
                                        final matched = projects.firstWhere(
                                          (p) => p.id == val,
                                          orElse: () => projects.first,
                                        );
                                        setState(() {
                                          _selectedProject = matched;
                                          if (_validationError != null) {
                                            _validationError = null;
                                          }
                                        });
                                      },
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          );
                        },
                      );
                    }
                    return Column(
                      children: [
                        for (final group in groups)
                          _ProjectTaskDropdown(
                            group: group,
                            expanded: _expandedProjectId == group.project.id,
                            selectedTaskId: _selectedTask?.id,
                            hasError: _taskError,
                            onProjectTap: () => _toggleProject(group),
                            onTaskTap: (task) => setState(() {
                              _selectedTask = task;
                              _selectedProject = group.project;
                              _taskError = false;
                              if (_validationError != null) {
                                _validationError = null;
                              }
                            }),
                          ),
                      ],
                    );
                  },
                ),
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  child: GradientButton(
                    label: _selectedTask != null
                        ? 'Lưu vào task'
                        : 'Lưu log công việc',
                    icon: LucideIcons.check,
                    gradient: const LinearGradient(
                      colors: [Color(0xFF00C83A), Color(0xFF009D2E)],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                    glowColor: const Color(0xFF00C83A),
                    onPressed: _submit,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _TimerSheetStatus extends StatelessWidget {
  const _TimerSheetStatus({
    required this.icon,
    required this.message,
    this.isError = false,
  });

  final IconData icon;
  final String message;
  final bool isError;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final color = isError ? AppColors.danger : (isDark ? Colors.white60 : AppColors.textMuted);
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF0F172A) : const Color(0xFFF3F6FC),
        borderRadius: BorderRadius.circular(16),
        border: isDark ? Border.all(color: Colors.white.withValues(alpha: 0.06)) : null,
      ),
      child: Row(
        children: [
          Icon(icon, color: color, size: 18),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: TextStyle(
                color: color,
                fontSize: 13,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _TimerProjectTasks {
  const _TimerProjectTasks({required this.project, required this.tasks});

  final TimesheetProjectOption project;
  final List<Task> tasks;
}

class _ProjectTaskDropdown extends StatelessWidget {
  const _ProjectTaskDropdown({
    required this.group,
    required this.expanded,
    required this.selectedTaskId,
    required this.onProjectTap,
    required this.onTaskTap,
    this.hasError = false,
  });

  final _TimerProjectTasks group;
  final bool expanded;
  final String? selectedTaskId;
  final VoidCallback onProjectTap;
  final ValueChanged<Task> onTaskTap;
  final bool hasError;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final selectedInProject = group.tasks.any(
      (task) => task.id == selectedTaskId,
    );
    final highlighted = expanded || selectedInProject;

    return AnimatedContainer(
      duration: const Duration(milliseconds: 180),
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: hasError
            ? (isDark ? const Color(0xFF450A0A) : const Color(0xFFFFF0F2))
            : (highlighted
                ? const Color(0xFF00C83A).withValues(alpha: isDark ? 0.15 : 0.08)
                : Colors.transparent),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: hasError
              ? AppColors.danger
              : (highlighted ? const Color(0xFF00C83A) : Colors.transparent),
          width: hasError ? 1.5 : 1.0,
        ),
      ),
      child: Column(
        children: [
          PressableScale(
            onTap: onProjectTap,
            child: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: highlighted
                    ? const Color(0xFF00C83A).withValues(alpha: isDark ? 0.15 : 0.08)
                    : (isDark ? const Color(0xFF0F172A) : const Color(0xFFF3F6FC)),
                borderRadius: BorderRadius.circular(16),
                border: isDark && !highlighted
                    ? Border.all(color: Colors.white.withValues(alpha: 0.06))
                    : null,
              ),
              child: Row(
                children: [
                  const Icon(
                    LucideIcons.folderKanban,
                    color: Color(0xFF00C83A),
                    size: 20,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      group.project.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: isDark ? Colors.white : AppColors.textPrimary,
                        fontSize: 14,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '${group.tasks.length}',
                    style: TextStyle(
                      color: isDark ? Colors.white70 : AppColors.textSecondary,
                      fontSize: 12,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                  const SizedBox(width: 8),
                  AnimatedRotation(
                    turns: expanded ? 0.5 : 0,
                    duration: const Duration(milliseconds: 180),
                    child: Icon(
                      LucideIcons.chevronDown,
                      color: isDark ? Colors.white60 : AppColors.textMuted,
                      size: 20,
                    ),
                  ),
                ],
              ),
            ),
          ),
          ClipRect(
            child: AnimatedSize(
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOutCubic,
              child: expanded
                  ? Padding(
                      padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
                      child: Column(
                        children: [
                          for (final task in group.tasks)
                            _ProjectTaskChoice(
                              task: task,
                              selected: selectedTaskId == task.id,
                              onTap: () => onTaskTap(task),
                            ),
                        ],
                      ),
                    )
                  : const SizedBox(width: double.infinity),
            ),
          ),
        ],
      ),
    );
  }
}

class _ProjectTaskChoice extends StatelessWidget {
  const _ProjectTaskChoice({
    required this.task,
    required this.selected,
    required this.onTap,
  });

  final Task task;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return PressableScale(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: selected
              ? const Color(0xFF00C83A).withValues(alpha: isDark ? 0.2 : 0.12)
              : (isDark ? const Color(0xFF0F172A) : const Color(0xFFF3F6FC)),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: selected
                ? const Color(0xFF00C83A)
                : (isDark ? Colors.white.withValues(alpha: 0.06) : Colors.transparent),
          ),
        ),
        child: Row(
          children: [
            const Icon(
              LucideIcons.listChecks,
              color: Color(0xFF00C83A),
              size: 20,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    task.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: isDark ? Colors.white : AppColors.textPrimary,
                      fontSize: 14,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  if (task.projectName != null &&
                      task.projectName!.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      task.projectName!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: isDark ? Colors.white60 : AppColors.textSecondary,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                  if (task.allocatedHours != null) ...[
                    const SizedBox(height: 4),
                    Text(
                      'Allocated: ${_formatHours(task.allocatedHours)}',
                      style: TextStyle(
                        color: isDark ? Colors.white60 : AppColors.textSecondary,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                  if (task.tags.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        for (final tag in task.tags)
                          _TagPill(
                            label: tag,
                            color:
                                AppColors.fromHex(task.tagHexColors[tag]) ??
                                (isDark ? Colors.white38 : AppColors.textMuted),
                          ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
            Icon(
              selected ? LucideIcons.checkCircle2 : LucideIcons.circle,
              color: selected ? const Color(0xFF00C83A) : (isDark ? Colors.white38 : AppColors.textMuted),
              size: 20,
            ),
          ],
        ),
      ),
    );
  }
}

class _TaskLogSheet extends StatefulWidget {
  const _TaskLogSheet({
    required this.task,
    required this.initialDuration,
    required this.allowDurationEdit,
  });

  final _TodayTask task;
  final Duration initialDuration;
  final bool allowDurationEdit;

  @override
  State<_TaskLogSheet> createState() => _TaskLogSheetState();
}

class _TaskLogSheetState extends State<_TaskLogSheet> {
  final _note = TextEditingController();
  late Duration _duration = widget.initialDuration;
  String? _validationError;
  bool _noteError = false;

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  void _submit() {
    final note = _note.text.trim();
    if (note.isEmpty) {
      HapticFeedback.mediumImpact();
      setState(() {
        _noteError = true;
        _validationError = 'Vui lòng nhập nội dung công việc đã làm trước khi lưu.';
      });
      showTopNotification(
        context,
        message: 'Vui lòng nhập nội dung công việc đã làm.',
        isError: true,
      );
      return;
    }
    Navigator.pop(
      context,
      _TaskLogResult(note: note, duration: _duration),
    );
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.only(
          left: 12,
          right: 12,
          bottom: MediaQuery.viewInsetsOf(context).bottom + 10,
        ),
        child: Container(
          padding: const EdgeInsets.fromLTRB(18, 10, 18, 18),
          decoration: BoxDecoration(
            color: Theme.of(context).cardColor,
            borderRadius: BorderRadius.circular(28),
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 44,
                    height: 5,
                    decoration: BoxDecoration(
                      color: AppColors.border,
                      borderRadius: BorderRadius.circular(99),
                    ),
                  ),
                ),
                const SizedBox(height: 18),
                Row(
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: AppColors.soft(widget.task.accent),
                        borderRadius: BorderRadius.circular(15),
                      ),
                      child: Icon(
                        widget.task.icon,
                        color: widget.task.accent,
                        size: 22,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Hoàn thành task',
                            style: TextStyle(
                              color: AppColors.textPrimary,
                              fontSize: 19,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            widget.task.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: AppColors.textSecondary,
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                if (_validationError != null) ...[
                  Container(
                    margin: const EdgeInsets.only(bottom: 12),
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFFF0F2),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: AppColors.danger.withValues(alpha: 0.4)),
                    ),
                    child: Row(
                      children: [
                        const Icon(LucideIcons.triangleAlert, color: AppColors.danger, size: 18),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            _validationError!,
                            style: const TextStyle(
                              color: AppColors.danger,
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                TextField(
                  controller: _note,
                  maxLines: 4,
                  minLines: 3,
                  onChanged: (_) {
                    if (_noteError || _validationError != null) {
                      setState(() {
                        _noteError = false;
                        _validationError = null;
                      });
                    }
                  },
                  style: const TextStyle(
                    color: AppColors.textPrimary,
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                  decoration: InputDecoration(
                    hintText: 'Bạn đã làm những gì?',
                    hintStyle: const TextStyle(
                      color: AppColors.textMuted,
                      fontWeight: FontWeight.w500,
                    ),
                    filled: true,
                    fillColor: _noteError ? const Color(0xFFFFF0F2) : const Color(0xFFF3F6FC),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(16),
                      borderSide: _noteError
                          ? const BorderSide(color: AppColors.danger, width: 1.5)
                          : BorderSide.none,
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(16),
                      borderSide: _noteError
                          ? const BorderSide(color: AppColors.danger, width: 2.0)
                          : const BorderSide(color: AppColors.timesheet, width: 1.5),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    const Icon(
                      LucideIcons.timer,
                      color: AppColors.textSecondary,
                      size: 18,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      'Thời gian: ${_formatDuration(_duration)}',
                      style: const TextStyle(
                        color: AppColors.textPrimary,
                        fontSize: 14,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
                if (widget.allowDurationEdit) ...[
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      _DurationChip(
                        label: '15 phút',
                        duration: const Duration(minutes: 15),
                        selected: _duration.inMinutes == 15,
                        onTap: _setDuration,
                      ),
                      _DurationChip(
                        label: '30 phút',
                        duration: const Duration(minutes: 30),
                        selected: _duration.inMinutes == 30,
                        onTap: _setDuration,
                      ),
                      _DurationChip(
                        label: '45 phút',
                        duration: const Duration(minutes: 45),
                        selected: _duration.inMinutes == 45,
                        onTap: _setDuration,
                      ),
                      _DurationChip(
                        label: '1 giờ',
                        duration: const Duration(hours: 1),
                        selected: _duration.inMinutes == 60,
                        onTap: _setDuration,
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: 18),
                SizedBox(
                  width: double.infinity,
                  child: GradientButton(
                    label: 'Lưu và hoàn thành',
                    icon: LucideIcons.check,
                    gradient: AppColors.featureGrad(
                      AppColors.timesheet,
                      AppColors.timesheetDeep,
                    ),
                    glowColor: AppColors.timesheet,
                    onPressed: _submit,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _setDuration(Duration duration) {
    setState(() => _duration = duration);
  }
}

class _DurationChip extends StatelessWidget {
  const _DurationChip({
    required this.label,
    required this.duration,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final Duration duration;
  final bool selected;
  final ValueChanged<Duration> onTap;

  @override
  Widget build(BuildContext context) {
    return PressableScale(
      onTap: () => onTap(duration),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
        decoration: BoxDecoration(
          color: selected ? AppColors.timesheet : const Color(0xFFF3F6FC),
          borderRadius: BorderRadius.circular(999),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: selected ? Colors.white : AppColors.textSecondary,
            fontSize: 13,
            fontWeight: FontWeight.w800,
          ),
        ),
      ),
    );
  }
}

class _TagPill extends StatelessWidget {
  const _TagPill({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: AppColors.soft(color),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: color,
          fontSize: 11,
          fontWeight: FontWeight.w900,
        ),
      ),
    );
  }
}

class _TodayTask {
  const _TodayTask({
    required this.id,
    this.userId,
    required this.title,
    this.description,
    required this.tag,
    this.projectId,
    this.projectName,
    this.userName,
    this.partnerName,
    this.dateAssign,
    this.tags = const <String>[],
    this.tagHexColors = const <String, String>{},
    this.allocatedHours,
    this.spentHours,
    this.remainingHours,
    this.stageName,
    this.state,
    required this.workflowStatus,
    required this.accent,
    required this.icon,
    this.dueDate,
    this.createdAt,
    this.done = false,
    this.logged = Duration.zero,
    this.note = '',
    this.completedAt,
    this.lastLogDate,
    this.timesheetId,
    this.subtasks = const <TaskChecklistItem>[],
  });

  final String id;
  final String? userId;
  final String title;
  final String? description;
  final String tag;
  final String? projectId;
  final String? projectName;
  final String? userName;
  final String? partnerName;
  final DateTime? dateAssign;
  final List<String> tags;

  final Map<String, String> tagHexColors;
  final double? allocatedHours;
  final double? spentHours;
  final double? remainingHours;
  final String? stageName;
  final String? state;
  final _TaskWorkflowStatus workflowStatus;
  final Color accent;
  final IconData icon;
  final DateTime? dueDate;
  final DateTime? createdAt;
  final bool done;
  final Duration logged;
  final String note;
  final DateTime? completedAt;
  final DateTime? lastLogDate;
  final String? timesheetId;
  final List<TaskChecklistItem> subtasks;

  _TodayTask copyWith({
    String? userId,
    bool? done,
    Duration? logged,
    String? note,
    DateTime? completedAt,
    DateTime? lastLogDate,
    DateTime? dueDate,
    DateTime? createdAt,
    String? timesheetId,
    List<TaskChecklistItem>? subtasks,
  }) {
    return _TodayTask(
      id: id,
      userId: userId ?? this.userId,
      title: title,
      description: description,
      tag: tag,
      projectId: projectId,
      projectName: projectName,
      userName: userName,
      partnerName: partnerName,
      dateAssign: dateAssign,
      tags: tags,
      tagHexColors: tagHexColors,
      allocatedHours: allocatedHours,
      spentHours: spentHours,
      remainingHours: remainingHours,
      stageName: stageName,
      state: state,
      workflowStatus: workflowStatus,
      accent: accent,
      icon: icon,
      dueDate: dueDate ?? this.dueDate,
      createdAt: createdAt ?? this.createdAt,
      done: done ?? this.done,
      logged: logged ?? this.logged,
      note: note ?? this.note,
      completedAt: completedAt ?? this.completedAt,
      lastLogDate: lastLogDate ?? this.lastLogDate,
      timesheetId: timesheetId ?? this.timesheetId,
      subtasks: subtasks ?? this.subtasks,
    );
  }
}

class _TaskLogResult {
  const _TaskLogResult({required this.note, required this.duration});

  final String note;
  final Duration duration;
}

class _TimerSaveResult {
  const _TimerSaveResult({
    this.task,
    required this.note,
    this.projectId,
    this.projectName,
  });

  final Task? task;
  final String note;
  final int? projectId;
  final String? projectName;
}

String _formatTaskDuration(Duration duration) {
  if (duration == Duration.zero) return 'Chưa log (0h)';
  return _formatDuration(duration);
}

String _formatHours(double? hours) {
  if (hours == null || hours == 0) return '0 giờ';
  final isNegative = hours < 0;
  final minutes = (hours.abs() * 60).round();
  if (minutes <= 0) return '0 giờ';
  final formatted = _formatMinutes(minutes);
  return isNegative ? '-$formatted' : formatted;
}

String _formatMinutes(int minutes) {
  if (minutes < 60) return '$minutes phút';
  final hours = minutes ~/ 60;
  final rest = minutes % 60;
  if (rest == 0) return '$hours giờ';
  return '$hours giờ $rest phút';
}

String _formatDuration(Duration duration) {
  final totalSeconds = duration.inSeconds;
  if (totalSeconds < 60) return '$totalSeconds giây';
  return _formatMinutes(duration.inMinutes);
}

class _TaskChatterSection extends ConsumerStatefulWidget {
  const _TaskChatterSection({
    required this.taskId,
  });

  final String taskId;

  @override
  ConsumerState<_TaskChatterSection> createState() => _TaskChatterSectionState();
}

class _TaskChatterSectionState extends ConsumerState<_TaskChatterSection> {
  final _commentController = TextEditingController();
  bool _sending = false;
  List<TaskMessage>? _localMessages;

  @override
  void dispose() {
    _commentController.dispose();
    super.dispose();
  }

  Future<void> _sendComment() async {
    final text = _commentController.text.trim();
    if (text.isEmpty || _sending) return;

    setState(() => _sending = true);
    try {
      final newMsg = await ref.read(taskActionsProvider).addMessage(
        taskId: widget.taskId,
        content: text,
      );
      if (mounted) {
        _commentController.clear();
        setState(() {
          _localMessages = [newMsg, ...(_localMessages ?? const [])];
        });
        showTopNotification(context, message: 'Đã gửi bình luận thành công');
      }
    } catch (e) {
      if (mounted) {
        showTopNotification(context, message: 'Lỗi gửi bình luận: $e', isError: true);
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final taskAsync = ref.watch(taskDetailProvider(widget.taskId));
    final messages = _localMessages ?? taskAsync.valueOrNull?.messages ?? const [];

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFE),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: isDark ? Colors.white.withValues(alpha: 0.08) : AppColors.border,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(LucideIcons.messageSquare, size: 18, color: Color(0xFF00C83A)),
              const SizedBox(width: 8),
              Text(
                'Trao đổi & Ghi chú (${messages.length})',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                  color: isDark ? Colors.white : AppColors.textPrimary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (messages.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Center(
                child: Text(
                  'Chưa có ghi chú nào.',
                  style: TextStyle(
                    color: isDark ? Colors.white60 : AppColors.textMuted,
                    fontSize: 13,
                  ),
                ),
              ),
            )
          else
            ListView.separated(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: messages.length,
              separatorBuilder: (_, _) => Divider(
                height: 16,
                color: isDark ? Colors.white.withValues(alpha: 0.06) : AppColors.border,
              ),
              itemBuilder: (ctx, index) {
                final msg = messages[index];
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          msg.authorName,
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 13,
                            color: isDark ? Colors.white : AppColors.textPrimary,
                          ),
                        ),
                        Text(
                          Dates.hm(msg.date),
                          style: TextStyle(
                            fontSize: 11,
                            color: isDark ? Colors.white60 : AppColors.textMuted,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      msg.body,
                      style: TextStyle(
                        fontSize: 13,
                        color: isDark ? Colors.white70 : AppColors.textSecondary,
                        height: 1.3,
                      ),
                    ),
                  ],
                );
              },
            ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _commentController,
                  enabled: !_sending,
                  style: TextStyle(
                    color: isDark ? Colors.white : AppColors.textPrimary,
                    fontSize: 13,
                  ),
                  decoration: InputDecoration(
                    hintText: 'Nhập bình luận...',
                    hintStyle: TextStyle(
                      fontSize: 13,
                      color: isDark ? Colors.white38 : AppColors.textMuted,
                    ),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    filled: true,
                    fillColor: isDark ? const Color(0xFF1E293B) : Colors.white,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide(
                        color: isDark ? Colors.white.withValues(alpha: 0.08) : AppColors.border,
                      ),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide(
                        color: isDark ? Colors.white.withValues(alpha: 0.08) : AppColors.border,
                      ),
                    ),
                    focusedBorder: const OutlineInputBorder(
                      borderRadius: BorderRadius.all(Radius.circular(12)),
                      borderSide: BorderSide(color: Color(0xFF00C83A), width: 1.5),
                    ),
                  ),
                  onSubmitted: (_) => _sendComment(),
                ),
              ),
              const SizedBox(width: 8),
              IconButton(
                onPressed: _sending ? null : _sendComment,
                style: IconButton.styleFrom(
                  backgroundColor: const Color(0xFF00C83A),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
                icon: _sending
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                      )
                    : const Icon(LucideIcons.send, size: 18, color: Colors.white),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _TimesheetFilterSheet extends ConsumerStatefulWidget {
  const _TimesheetFilterSheet({required this.initialFilter});

  final TimesheetFilterState initialFilter;

  @override
  ConsumerState<_TimesheetFilterSheet> createState() => _TimesheetFilterSheetState();
}

class _TimesheetFilterSheetState extends ConsumerState<_TimesheetFilterSheet> {
  late String _preset;
  late DateTime? _dateFrom;
  late DateTime? _dateTo;
  late String? _projectId;
  late String? _projectName;
  late bool _myTasksOnly;
  List<TimesheetProjectOption> _projects = const [];
  bool _loadingProjects = true;

  @override
  void initState() {
    super.initState();
    _preset = widget.initialFilter.presetName;
    _dateFrom = widget.initialFilter.dateFrom;
    _dateTo = widget.initialFilter.dateTo;
    _projectId = widget.initialFilter.projectId;
    _projectName = widget.initialFilter.projectName;
    _myTasksOnly = widget.initialFilter.myTasksOnly;
    _loadProjects();
  }

  Future<void> _loadProjects() async {
    try {
      final list = await ref.read(taskActionsProvider).listProjects();
      if (mounted) {
        setState(() {
          _projects = list;
          _loadingProjects = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loadingProjects = false);
    }
  }

  void _applyPreset(String preset) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    setState(() {
      _preset = preset;
      switch (preset) {
        case 'Hôm nay':
          _dateFrom = today;
          _dateTo = today;
          break;
        case 'Hôm qua':
          final yest = today.subtract(const Duration(days: 1));
          _dateFrom = yest;
          _dateTo = yest;
          break;
        case 'Tuần này':
          _dateFrom = today.subtract(Duration(days: today.weekday - 1));
          _dateTo = _dateFrom!.add(const Duration(days: 6));
          break;
        case 'Tuần trước':
          final startThis = today.subtract(Duration(days: today.weekday - 1));
          _dateFrom = startThis.subtract(const Duration(days: 7));
          _dateTo = startThis.subtract(const Duration(days: 1));
          break;
        case 'Tháng này':
          _dateFrom = DateTime(now.year, now.month, 1);
          _dateTo = DateTime(now.year, now.month + 1, 0);
          break;
        case 'Tháng trước':
          _dateFrom = DateTime(now.year, now.month - 1, 1);
          _dateTo = DateTime(now.year, now.month, 0);
          break;
        case 'Tùy chọn':
          break;
      }
    });
  }

  Future<void> _pickDateRange() async {
    final picked = await showDateRangePicker(
      context: context,
      initialDateRange: _dateFrom != null && _dateTo != null
          ? DateTimeRange(start: _dateFrom!, end: _dateTo!)
          : DateTimeRange(start: DateTime.now(), end: DateTime.now()),
      firstDate: DateTime(2020),
      lastDate: DateTime(2030),
    );
    if (picked != null) {
      setState(() {
        _preset = 'Tùy chọn';
        _dateFrom = picked.start;
        _dateTo = picked.end;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final presets = ['Hôm nay', 'Hôm qua', 'Tuần này', 'Tuần trước', 'Tháng này', 'Tháng trước', 'Tùy chọn'];

    return Container(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E293B) : Colors.white,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        border: isDark
            ? Border.all(color: Colors.white.withValues(alpha: 0.08))
            : null,
        boxShadow: const [
          BoxShadow(
            color: Color(0x3F000000),
            blurRadius: 24,
            offset: Offset(0, -8),
          ),
        ],
      ),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          physics: const ClampingScrollPhysics(),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 44,
                  height: 5,
                  decoration: BoxDecoration(
                    color: isDark ? Colors.white24 : AppColors.border,
                    borderRadius: BorderRadius.circular(99),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      color: isDark
                          ? const Color(0xFF00C83A).withValues(alpha: 0.15)
                          : AppColors.soft(const Color(0xFF00C83A)),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Icon(
                      LucideIcons.slidersHorizontal,
                      color: Color(0xFF00C83A),
                      size: 20,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      'Bộ lọc Timesheet',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        color: isDark ? Colors.white : AppColors.textPrimary,
                      ),
                    ),
                  ),
                  TextButton.icon(
                    onPressed: () {
                      HapticFeedback.lightImpact();
                      final now = DateTime.now();
                      setState(() {
                        _preset = 'Hôm nay';
                        _dateFrom = now;
                        _dateTo = now;
                        _projectId = null;
                        _projectName = null;
                        _myTasksOnly = true;
                      });
                    },
                    icon: const Icon(LucideIcons.rotateCcw, size: 15, color: Color(0xFF00C83A)),
                    label: const Text(
                      'Đặt lại',
                      style: TextStyle(
                        color: Color(0xFF00C83A),
                        fontWeight: FontWeight.w700,
                        fontSize: 13,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              Text(
                'Phân loại công việc',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: isDark ? Colors.white70 : AppColors.textSecondary,
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  ChoiceChip(
                    label: const Text('Việc của tôi'),
                    selected: _myTasksOnly,
                    onSelected: (val) {
                      if (val) {
                        HapticFeedback.selectionClick();
                        setState(() => _myTasksOnly = true);
                      }
                    },
                    selectedColor: const Color(0xFF00C83A),
                    labelStyle: TextStyle(
                      fontSize: 13,
                      fontWeight: _myTasksOnly ? FontWeight.w800 : FontWeight.w600,
                      color: _myTasksOnly ? Colors.white : (isDark ? Colors.white70 : AppColors.textPrimary),
                    ),
                    backgroundColor: isDark ? const Color(0xFF0F172A) : const Color(0xFFF1F5F9),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                      side: BorderSide(
                        color: _myTasksOnly
                            ? const Color(0xFF00C83A)
                            : (isDark ? Colors.white.withValues(alpha: 0.08) : AppColors.border),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  ChoiceChip(
                    label: const Text('Tất cả nhân sự'),
                    selected: !_myTasksOnly,
                    onSelected: (val) {
                      if (val) {
                        HapticFeedback.selectionClick();
                        setState(() => _myTasksOnly = false);
                      }
                    },
                    selectedColor: const Color(0xFF00C83A),
                    labelStyle: TextStyle(
                      fontSize: 13,
                      fontWeight: !_myTasksOnly ? FontWeight.w800 : FontWeight.w600,
                      color: !_myTasksOnly ? Colors.white : (isDark ? Colors.white70 : AppColors.textPrimary),
                    ),
                    backgroundColor: isDark ? const Color(0xFF0F172A) : const Color(0xFFF1F5F9),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                      side: BorderSide(
                        color: !_myTasksOnly
                            ? const Color(0xFF00C83A)
                            : (isDark ? Colors.white.withValues(alpha: 0.08) : AppColors.border),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              Text(
                'Khoảng thời gian',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: isDark ? Colors.white70 : AppColors.textSecondary,
                ),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final p in presets)
                    FilterChip(
                      label: Text(
                        p,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: _preset == p ? FontWeight.w800 : FontWeight.w600,
                          color: _preset == p
                              ? Colors.white
                              : (isDark ? Colors.white70 : AppColors.textPrimary),
                        ),
                      ),
                      selected: _preset == p,
                      selectedColor: const Color(0xFF00C83A),
                      checkmarkColor: Colors.white,
                      backgroundColor: isDark ? const Color(0xFF0F172A) : const Color(0xFFF1F5F9),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                        side: BorderSide(
                          color: _preset == p
                              ? const Color(0xFF00C83A)
                              : (isDark ? Colors.white.withValues(alpha: 0.08) : AppColors.border),
                          width: 1.0,
                        ),
                      ),
                      onSelected: (_) {
                        HapticFeedback.selectionClick();
                        _applyPreset(p);
                      },
                    ),
                ],
              ),
              if (_preset == 'Tùy chọn') ...[
                const SizedBox(height: 14),
                InkWell(
                  onTap: _pickDateRange,
                  borderRadius: BorderRadius.circular(14),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                    decoration: BoxDecoration(
                      color: isDark ? const Color(0xFF0F172A) : AppColors.soft(const Color(0xFF00C83A)),
                      border: Border.all(
                        color: const Color(0xFF00C83A).withValues(alpha: 0.5),
                      ),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Row(
                      children: [
                        const Icon(LucideIcons.calendar, size: 18, color: Color(0xFF00C83A)),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            _dateFrom != null && _dateTo != null
                                ? '${Dates.dateVi(_dateFrom!)} — ${Dates.dateVi(_dateTo!)}'
                                : 'Chọn khoảng ngày tùy chỉnh...',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: isDark ? Colors.white : AppColors.textPrimary,
                            ),
                          ),
                        ),
                        Icon(
                          LucideIcons.chevronRight,
                          size: 16,
                          color: isDark ? Colors.white38 : AppColors.textMuted,
                        ),
                      ],
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 20),
              Text(
                'Dự án',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: isDark ? Colors.white70 : AppColors.textSecondary,
                ),
              ),
              const SizedBox(height: 10),
              if (_loadingProjects)
                const SizedBox(
                  height: 48,
                  child: Center(
                    child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFF00C83A)),
                  ),
                )
              else
                DropdownButtonFormField<String?>(
                  initialValue: _projectId,
                  dropdownColor: isDark ? const Color(0xFF1E293B) : Colors.white,
                  style: TextStyle(
                    color: isDark ? Colors.white : AppColors.textPrimary,
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                  decoration: InputDecoration(
                    prefixIcon: const Icon(LucideIcons.folderKanban, size: 18, color: Color(0xFF00C83A)),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                    filled: true,
                    fillColor: isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: BorderSide(
                        color: isDark ? Colors.white.withValues(alpha: 0.1) : AppColors.border,
                      ),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: const BorderSide(color: Color(0xFF00C83A), width: 1.5),
                    ),
                  ),
                  items: [
                    DropdownMenuItem<String?>(
                      value: null,
                      child: Text(
                        'Tất cả dự án',
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 14,
                          color: isDark ? Colors.white : AppColors.textPrimary,
                        ),
                      ),
                    ),
                    for (final proj in _projects)
                      DropdownMenuItem<String?>(
                        value: proj.id,
                        child: Text(
                          proj.name,
                          style: TextStyle(
                            fontWeight: FontWeight.w600,
                            fontSize: 14,
                            color: isDark ? Colors.white : AppColors.textPrimary,
                          ),
                        ),
                      ),
                  ],
                  onChanged: (val) {
                    HapticFeedback.selectionClick();
                    setState(() {
                      _projectId = val;
                      _projectName = _projects
                          .firstWhere((p) => p.id == val, orElse: () => const TimesheetProjectOption(id: '', name: ''))
                          .name;
                    });
                  },
                ),
              const SizedBox(height: 24),
              SizedBox(
                width: double.infinity,
                height: 50,
                child: Container(
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      colors: [Color(0xFF00C83A), Color(0xFF009D2E)],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                    borderRadius: BorderRadius.circular(16),
                    boxShadow: [
                      BoxShadow(
                        color: const Color(0xFF00C83A).withValues(alpha: 0.35),
                        blurRadius: 12,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                  child: ElevatedButton(
                    onPressed: () {
                      HapticFeedback.mediumImpact();
                      final newFilter = TimesheetFilterState(
                        presetName: _preset,
                        dateFrom: _dateFrom,
                        dateTo: _dateTo,
                        projectId: _projectId,
                        projectName: _projectName,
                        myTasksOnly: _myTasksOnly,
                      );
                      ref.read(timesheetFilterProvider.notifier).state = newFilter;
                      // Kích hoạt làm mới dữ liệu để cập nhật summary & task tương ứng filter mới
                      ref.invalidate(timesheetSummaryProvider);
                      ref.invalidate(todayTasksProvider);
                      ref.invalidate(timesheetStreamProvider);
                      ref.invalidate(filteredTimesheetEntriesProvider);
                      Navigator.pop(context);
                    },
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.transparent,
                      foregroundColor: Colors.white,
                      shadowColor: Colors.transparent,
                      elevation: 0,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                    ),
                    child: const Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(LucideIcons.check, color: Colors.white, size: 20),
                        SizedBox(width: 8),
                        Text(
                          'Áp dụng bộ lọc',
                          style: TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w800,
                            fontSize: 15,
                          ),
                        ),
                      ],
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
}
