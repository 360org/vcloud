import 'package:flutter/foundation.dart';

/// Configuration for standard work shifts.
@immutable
class ShiftConfig {
  const ShiftConfig({
    this.shiftStartHour = 8,
    this.shiftStartMinute = 0,
    this.shiftEndHour = 17,
    this.shiftEndMinute = 0,
    this.lunchStartHour = 12,
    this.lunchStartMinute = 0,
    this.lunchEndHour = 13,
    this.lunchEndMinute = 0,
    this.morningTargetMinutes = 240, // 4 hours
    this.afternoonTargetMinutes = 240, // 4 hours
    this.targetWorkMinutes = 480, // 8 hours
    this.allowEarlyCheckinWorkHours = false,
    this.dayName = 'Ngày làm việc',
  });

  final int shiftStartHour;
  final int shiftStartMinute;
  final int shiftEndHour;
  final int shiftEndMinute;
  final int lunchStartHour;
  final int lunchStartMinute;
  final int lunchEndHour;
  final int lunchEndMinute;
  final int morningTargetMinutes;
  final int afternoonTargetMinutes;
  final int targetWorkMinutes;
  final bool allowEarlyCheckinWorkHours;
  final String dayName;

  factory ShiftConfig.fromMap(Map<String, dynamic> map) {
    final rawDayName = map['day_name']?.toString() ?? 'Ngày làm việc';
    final isSaturday = rawDayName.contains('Bảy') || rawDayName.toLowerCase().contains('saturday');

    var shiftEndH = (map['shift_end_hour'] as num?)?.toInt() ?? (isSaturday ? 16 : 17);
    var shiftEndM = (map['shift_end_minute'] as num?)?.toInt() ?? (isSaturday ? 30 : 0);
    final morningTarget = (map['morning_target_minutes'] as num?)?.toInt() ?? 240;
    var afternoonTarget = (map['afternoon_target_minutes'] as num?)?.toInt() ?? (isSaturday ? 210 : 240);
    var targetWork = (map['target_work_minutes'] as num?)?.toInt() ?? (isSaturday ? 450 : 480);

    // Standardize Saturday shift according to company policy (08:00 - 16:30, Lunch 12:00 - 13:00 => 7h30)
    if (isSaturday) {
      if (afternoonTarget > 210) afternoonTarget = 210;
      if (targetWork > 450) targetWork = 450;
      if (shiftEndH >= 17) {
        shiftEndH = 16;
        shiftEndM = 30;
      }
    }

    return ShiftConfig(
      shiftStartHour: (map['shift_start_hour'] as num?)?.toInt() ?? 8,
      shiftStartMinute: (map['shift_start_minute'] as num?)?.toInt() ?? 0,
      shiftEndHour: shiftEndH,
      shiftEndMinute: shiftEndM,
      lunchStartHour: (map['lunch_start_hour'] as num?)?.toInt() ?? 12,
      lunchStartMinute: (map['lunch_start_minute'] as num?)?.toInt() ?? 0,
      lunchEndHour: (map['lunch_end_hour'] as num?)?.toInt() ?? 13,
      lunchEndMinute: (map['lunch_end_minute'] as num?)?.toInt() ?? 0,
      morningTargetMinutes: morningTarget,
      afternoonTargetMinutes: afternoonTarget,
      targetWorkMinutes: targetWork,
      allowEarlyCheckinWorkHours: map['allow_early_checkin_work_hours'] == true,
      dayName: rawDayName,
    );
  }

  Map<String, dynamic> toMap() {
    return <String, dynamic>{
      'shift_start_hour': shiftStartHour,
      'shift_start_minute': shiftStartMinute,
      'shift_end_hour': shiftEndHour,
      'shift_end_minute': shiftEndMinute,
      'lunch_start_hour': lunchStartHour,
      'lunch_start_minute': lunchStartMinute,
      'lunch_end_hour': lunchEndHour,
      'lunch_end_minute': lunchEndMinute,
      'morning_target_minutes': morningTargetMinutes,
      'afternoon_target_minutes': afternoonTargetMinutes,
      'target_work_minutes': targetWorkMinutes,
      'allow_early_checkin_work_hours': allowEarlyCheckinWorkHours,
      'day_name': dayName,
    };
  }

  ShiftConfig copyWith({
    int? shiftStartHour,
    int? shiftStartMinute,
    int? shiftEndHour,
    int? shiftEndMinute,
    int? lunchStartHour,
    int? lunchStartMinute,
    int? lunchEndHour,
    int? lunchEndMinute,
    int? morningTargetMinutes,
    int? afternoonTargetMinutes,
    int? targetWorkMinutes,
    bool? allowEarlyCheckinWorkHours,
    String? dayName,
  }) {
    return ShiftConfig(
      shiftStartHour: shiftStartHour ?? this.shiftStartHour,
      shiftStartMinute: shiftStartMinute ?? this.shiftStartMinute,
      shiftEndHour: shiftEndHour ?? this.shiftEndHour,
      shiftEndMinute: shiftEndMinute ?? this.shiftEndMinute,
      lunchStartHour: lunchStartHour ?? this.lunchStartHour,
      lunchStartMinute: lunchStartMinute ?? this.lunchStartMinute,
      lunchEndHour: lunchEndHour ?? this.lunchEndHour,
      lunchEndMinute: lunchEndMinute ?? this.lunchEndMinute,
      morningTargetMinutes: morningTargetMinutes ?? this.morningTargetMinutes,
      afternoonTargetMinutes: afternoonTargetMinutes ?? this.afternoonTargetMinutes,
      targetWorkMinutes: targetWorkMinutes ?? this.targetWorkMinutes,
      allowEarlyCheckinWorkHours: allowEarlyCheckinWorkHours ?? this.allowEarlyCheckinWorkHours,
      dayName: dayName ?? this.dayName,
    );
  }

  /// Returns the standard shift configuration based on the day of the week:
  /// - Thứ Hai (T2): 07:30 - 17:00, lunch 12:00 - 13:00 (Sáng: 4h30, Chiều: 4h => 8h30 / 510m)
  /// - Thứ Bảy (T7): 08:00 - 16:30, lunch 12:00 - 13:00 (Sáng: 4h, Chiều: 3h30 => 7h30 / 450m)
  /// - Thứ Ba -> Thứ Sáu (T3-T6): 08:00 - 17:00, lunch 12:00 - 13:00 (Sáng: 4h, Chiều: 4h => 8h / 480m)
  /// - Chủ Nhật (CN): Ngày nghỉ
  static ShiftConfig forDate(DateTime date) {
    return forWeekday(date.weekday);
  }

  static ShiftConfig forWeekday(int weekday) {
    switch (weekday) {
      case DateTime.monday: // 1
        return const ShiftConfig(
          shiftStartHour: 7,
          shiftStartMinute: 30,
          shiftEndHour: 17,
          shiftEndMinute: 0,
          lunchStartHour: 12,
          lunchStartMinute: 0,
          lunchEndHour: 13,
          lunchEndMinute: 0,
          morningTargetMinutes: 270, // 4h30
          afternoonTargetMinutes: 240, // 4h00
          targetWorkMinutes: 510, // 8h30
          dayName: 'Thứ Hai',
        );
      case DateTime.saturday: // 6
        return const ShiftConfig(
          shiftStartHour: 8,
          shiftStartMinute: 0,
          shiftEndHour: 16,
          shiftEndMinute: 30,
          lunchStartHour: 12,
          lunchStartMinute: 0,
          lunchEndHour: 13,
          lunchEndMinute: 0,
          morningTargetMinutes: 240, // 4h00
          afternoonTargetMinutes: 210, // 3h30
          targetWorkMinutes: 450, // 7h30
          dayName: 'Thứ Bảy',
        );
      case DateTime.sunday: // 7
        return const ShiftConfig(
          shiftStartHour: 8,
          shiftStartMinute: 0,
          shiftEndHour: 17,
          shiftEndMinute: 0,
          lunchStartHour: 12,
          lunchStartMinute: 0,
          lunchEndHour: 13,
          lunchEndMinute: 0,
          morningTargetMinutes: 240,
          afternoonTargetMinutes: 240,
          targetWorkMinutes: 480,
          dayName: 'Chủ Nhật',
        );
      default: // Tuesday - Friday (2, 3, 4, 5)
        return const ShiftConfig(
          shiftStartHour: 8,
          shiftStartMinute: 0,
          shiftEndHour: 17,
          shiftEndMinute: 0,
          lunchStartHour: 12,
          lunchStartMinute: 0,
          lunchEndHour: 13,
          lunchEndMinute: 0,
          morningTargetMinutes: 240, // 4h00
          afternoonTargetMinutes: 240, // 4h00
          targetWorkMinutes: 480, // 8h00
          dayName: 'Thứ Ba - Thứ Sáu',
        );
    }
  }

  String get targetHoursFormatted {
    final h = targetWorkMinutes ~/ 60;
    final m = targetWorkMinutes % 60;
    if (m == 0) return '${h}h';
    return '${h}h${m.toString().padLeft(2, '0')}';
  }

  String get morningHoursFormatted {
    final h = morningTargetMinutes ~/ 60;
    final m = morningTargetMinutes % 60;
    if (m == 0) return '${h}h';
    return '${h}h${m.toString().padLeft(2, '0')}';
  }

  String get afternoonHoursFormatted {
    final h = afternoonTargetMinutes ~/ 60;
    final m = afternoonTargetMinutes % 60;
    if (m == 0) return '${h}h';
    return '${h}h${m.toString().padLeft(2, '0')}';
  }

  String get morningTimeRange {
    final sH = shiftStartHour.toString().padLeft(2, '0');
    final sM = shiftStartMinute.toString().padLeft(2, '0');
    final lH = lunchStartHour.toString().padLeft(2, '0');
    final lM = lunchStartMinute.toString().padLeft(2, '0');
    return '$sH:$sM - $lH:$lM';
  }

  String get lunchTimeRange {
    final lH = lunchStartHour.toString().padLeft(2, '0');
    final lM = lunchStartMinute.toString().padLeft(2, '0');
    final eH = lunchEndHour.toString().padLeft(2, '0');
    final eM = lunchEndMinute.toString().padLeft(2, '0');
    return '$lH:$lM - $eH:$eM';
  }

  String get afternoonTimeRange {
    final lH = lunchEndHour.toString().padLeft(2, '0');
    final lM = lunchEndMinute.toString().padLeft(2, '0');
    final eH = shiftEndHour.toString().padLeft(2, '0');
    final eM = shiftEndMinute.toString().padLeft(2, '0');
    return '$lH:$lM - $eH:$eM';
  }
}

/// Stage of the current work shift.
enum ShiftStage {
  notCheckedIn,
  earlyCheckin,
  morningShift,
  lunchBreak,
  afternoonShift,
  completed,
  overtime,
}

/// Result of shift calculation.
@immutable
class ShiftProgressResult {
  const ShiftProgressResult({
    required this.stage,
    required this.workedMinutes,
    required this.targetMinutes,
    required this.remainingMinutes,
    required this.earlyMinutes,
    required this.overtimeMinutes,
    required this.progress,
    required this.statusText,
    required this.badgeLabel,
    required this.estimatedCompletionTime,
    required this.config,
    this.morningWorkedMinutes = 0,
    this.morningTargetMinutes = 240,
    this.morningProgress = 0.0,
    this.afternoonWorkedMinutes = 0,
    this.afternoonTargetMinutes = 240,
    this.afternoonProgress = 0.0,
  });

  final ShiftStage stage;
  final int workedMinutes;
  final int targetMinutes;
  final int remainingMinutes;
  final int earlyMinutes;
  final int overtimeMinutes;
  final double progress; // 0.0 to 1.0
  final String statusText;
  final String badgeLabel;
  final DateTime? estimatedCompletionTime;
  final ShiftConfig config;

  final int morningWorkedMinutes;
  final int morningTargetMinutes;
  final double morningProgress;

  final int afternoonWorkedMinutes;
  final int afternoonTargetMinutes;
  final double afternoonProgress;

  bool get isCompleted => workedMinutes >= targetMinutes;
}

/// Core logic utility for calculating shift progress and worked hours.
class ShiftCalculator {
  const ShiftCalculator._();

  static ShiftProgressResult calculate({
    required DateTime? checkinTime,
    DateTime? now,
    ShiftConfig? config,
  }) {
    final effectiveDate = (checkinTime ?? now ?? DateTime.now()).toLocal();
    final effectiveConfig = config ?? ShiftConfig.forDate(effectiveDate);
    final targetMins = effectiveConfig.targetWorkMinutes;

    final today = DateTime.now();
    final isPastDate = checkinTime != null &&
        (effectiveDate.year < today.year ||
            (effectiveDate.year == today.year &&
                (effectiveDate.month < today.month ||
                    (effectiveDate.month == today.month && effectiveDate.day < today.day))));

    final shiftEnd = DateTime(
      effectiveDate.year,
      effectiveDate.month,
      effectiveDate.day,
      effectiveConfig.shiftEndHour,
      effectiveConfig.shiftEndMinute,
    );

    // If an attendance record from the past was not checked out (now == null),
    // cap the elapsed time to the end of that day's shift to avoid counting days of phantom work.
    DateTime currentTime;
    if (now != null) {
      currentTime = now;
    } else if (isPastDate) {
      currentTime = shiftEnd;
    } else {
      currentTime = DateTime.now();
    }

    if (checkinTime == null) {
      return ShiftProgressResult(
        stage: ShiftStage.notCheckedIn,
        workedMinutes: 0,
        targetMinutes: targetMins,
        remainingMinutes: targetMins,
        earlyMinutes: 0,
        overtimeMinutes: 0,
        progress: 0.0,
        statusText: 'Chưa vào ca làm việc',
        badgeLabel: 'Chưa vào ca',
        estimatedCompletionTime: null,
        config: effectiveConfig,
        morningWorkedMinutes: 0,
        morningTargetMinutes: effectiveConfig.morningTargetMinutes,
        morningProgress: 0.0,
        afternoonWorkedMinutes: 0,
        afternoonTargetMinutes: effectiveConfig.afternoonTargetMinutes,
        afternoonProgress: 0.0,
      );
    }

    final date = checkinTime.toLocal();
    final shiftStart = DateTime(
      date.year,
      date.month,
      date.day,
      effectiveConfig.shiftStartHour,
      effectiveConfig.shiftStartMinute,
    );
    final lunchStart = DateTime(
      date.year,
      date.month,
      date.day,
      effectiveConfig.lunchStartHour,
      effectiveConfig.lunchStartMinute,
    );
    final lunchEnd = DateTime(
      date.year,
      date.month,
      date.day,
      effectiveConfig.lunchEndHour,
      effectiveConfig.lunchEndMinute,
    );

    // 1. Calculate early arrival minutes
    var earlyMins = 0;
    if (checkinTime.isBefore(shiftStart)) {
      earlyMins = shiftStart.difference(checkinTime).inMinutes;
    }

    // 2. Determine effective start time for official work hours
    final effectiveStart = (!effectiveConfig.allowEarlyCheckinWorkHours && checkinTime.isBefore(shiftStart))
        ? shiftStart
        : checkinTime;

    // 3. Compute worked minutes up to currentTime (excluding lunch overlap)
    final workedMins = _calculateWorkedMinutes(
      start: effectiveStart,
      end: currentTime,
      lunchStart: lunchStart,
      lunchEnd: lunchEnd,
    );

    // 4. Calculate morning & afternoon segment breakdown
    var morningWorked = 0;
    final mStart = checkinTime.isBefore(shiftStart) ? shiftStart : checkinTime;
    final mEnd = currentTime.isBefore(lunchStart) ? currentTime : lunchStart;
    if (mEnd.isAfter(mStart)) {
      morningWorked = mEnd.difference(mStart).inMinutes.clamp(0, effectiveConfig.morningTargetMinutes);
    } else if (currentTime.isAfter(lunchStart)) {
      morningWorked = effectiveConfig.morningTargetMinutes;
    }

    var afternoonWorked = 0;
    if (currentTime.isAfter(lunchEnd)) {
      final aStart = lunchEnd;
      final aEnd = currentTime.isBefore(shiftEnd) ? currentTime : shiftEnd;
      if (aEnd.isAfter(aStart)) {
        afternoonWorked = aEnd.difference(aStart).inMinutes.clamp(0, effectiveConfig.afternoonTargetMinutes);
      } else if (currentTime.isAfter(shiftEnd)) {
        afternoonWorked = effectiveConfig.afternoonTargetMinutes;
      }
    }

    final morningProg = effectiveConfig.morningTargetMinutes > 0
        ? (morningWorked / effectiveConfig.morningTargetMinutes).clamp(0.0, 1.0)
        : 0.0;
    final afternoonProg = effectiveConfig.afternoonTargetMinutes > 0
        ? (afternoonWorked / effectiveConfig.afternoonTargetMinutes).clamp(0.0, 1.0)
        : 0.0;

    // 5. Calculate progress ratio
    final progress = targetMins > 0 ? (workedMins / targetMins).clamp(0.0, 1.0) : 0.0;
    final remainingMins = (targetMins - workedMins).clamp(0, targetMins);
    final overtimeMins = (workedMins > targetMins) ? (workedMins - targetMins) : 0;

    // 6. Estimated completion time
    final estCompletion = _calculateEstimatedCompletion(
      start: effectiveStart,
      lunchStart: lunchStart,
      lunchEnd: lunchEnd,
      targetWorkMinutes: targetMins,
    );

    // 7. Determine stage and human readable status text
    final stage = _determineStage(
      checkinTime: checkinTime,
      currentTime: currentTime,
      shiftStart: shiftStart,
      lunchStart: lunchStart,
      lunchEnd: lunchEnd,
      shiftEnd: shiftEnd,
      workedMinutes: workedMins,
      targetMinutes: targetMins,
    );

    final workedFormatted = _formatDurationVi(workedMins);
    final remainingFormatted = _formatDurationVi(remainingMins);
    final overtimeFormatted = _formatDurationVi(overtimeMins);
    final targetFormatted = effectiveConfig.targetHoursFormatted;

    String statusText;
    String badgeLabel;

    switch (stage) {
      case ShiftStage.notCheckedIn:
        badgeLabel = 'Chưa vào ca';
        statusText = 'Chưa vào ca làm việc';
        break;
      case ShiftStage.earlyCheckin:
        badgeLabel = 'Vào ca sớm ${earlyMins}m';
        statusText = 'Đến sớm $earlyMins phút • Ca làm bắt đầu lúc ${_formatTime(shiftStart)}';
        break;
      case ShiftStage.morningShift:
        badgeLabel = 'Đang ca sáng';
        statusText = 'Đang ca sáng • Đã làm $workedFormatted';
        break;
      case ShiftStage.lunchBreak:
        badgeLabel = 'Nghỉ trưa 🍱';
        statusText = 'Đang trong giờ nghỉ trưa (${_formatTime(lunchStart)} - ${_formatTime(lunchEnd)}) • Đã làm $workedFormatted';
        break;
      case ShiftStage.afternoonShift:
        badgeLabel = 'Đang ca chiều';
        statusText = 'Đang ca chiều • Đã làm $workedFormatted (Còn $remainingFormatted)';
        break;
      case ShiftStage.completed:
        badgeLabel = 'Hoàn thành $targetFormatted 🎉';
        statusText = '🎉 Chúc mừng! Đã hoàn thành $workedFormatted làm việc xuất sắc!';
        break;
      case ShiftStage.overtime:
        badgeLabel = 'Tăng ca OT';
        statusText = 'Đang tăng ca (OT): +$overtimeFormatted';
        break;
    }

    return ShiftProgressResult(
      stage: stage,
      workedMinutes: workedMins,
      targetMinutes: targetMins,
      remainingMinutes: remainingMins,
      earlyMinutes: earlyMins,
      overtimeMinutes: overtimeMins,
      progress: progress,
      statusText: statusText,
      badgeLabel: badgeLabel,
      estimatedCompletionTime: estCompletion,
      config: effectiveConfig,
      morningWorkedMinutes: morningWorked,
      morningTargetMinutes: effectiveConfig.morningTargetMinutes,
      morningProgress: morningProg,
      afternoonWorkedMinutes: afternoonWorked,
      afternoonTargetMinutes: effectiveConfig.afternoonTargetMinutes,
      afternoonProgress: afternoonProg,
    );
  }

  static int _calculateWorkedMinutes({
    required DateTime start,
    required DateTime end,
    required DateTime lunchStart,
    required DateTime lunchEnd,
  }) {
    if (end.isBefore(start)) return 0;

    final rawMinutes = end.difference(start).inMinutes;

    // Calculate overlap with lunch interval [lunchStart, lunchEnd]
    final overlapStart = start.isAfter(lunchStart) ? start : lunchStart;
    final overlapEnd = end.isBefore(lunchEnd) ? end : lunchEnd;

    var lunchMinutes = 0;
    if (overlapEnd.isAfter(overlapStart)) {
      lunchMinutes = overlapEnd.difference(overlapStart).inMinutes;
    }

    return (rawMinutes - lunchMinutes).clamp(0, 1440);
  }

  static DateTime _calculateEstimatedCompletion({
    required DateTime start,
    required DateTime lunchStart,
    required DateTime lunchEnd,
    required int targetWorkMinutes,
  }) {
    final lunchDurationMins = lunchEnd.difference(lunchStart).inMinutes;
    final endWithoutLunch = start.add(Duration(minutes: targetWorkMinutes));

    // If target range spans across lunch start, add lunch break duration
    if (start.isBefore(lunchStart) && endWithoutLunch.isAfter(lunchStart)) {
      return endWithoutLunch.add(Duration(minutes: lunchDurationMins));
    }
    return endWithoutLunch;
  }

  static ShiftStage _determineStage({
    required DateTime checkinTime,
    required DateTime currentTime,
    required DateTime shiftStart,
    required DateTime lunchStart,
    required DateTime lunchEnd,
    required DateTime shiftEnd,
    required int workedMinutes,
    required int targetMinutes,
  }) {
    if (currentTime.isBefore(shiftStart)) {
      return ShiftStage.earlyCheckin;
    }
    if (workedMinutes >= targetMinutes) {
      if (currentTime.isAfter(shiftEnd.add(const Duration(minutes: 15)))) {
        return ShiftStage.overtime;
      }
      return ShiftStage.completed;
    }
    if (currentTime.isAfter(lunchStart) && currentTime.isBefore(lunchEnd)) {
      return ShiftStage.lunchBreak;
    }
    if (currentTime.isBefore(lunchStart)) {
      return ShiftStage.morningShift;
    }
    return ShiftStage.afternoonShift;
  }

  static String _formatDurationVi(int minutes) {
    if (minutes <= 0) return '0h 0m';
    final h = minutes ~/ 60;
    final m = minutes % 60;
    if (h == 0) return '${m}m';
    if (m == 0) return '${h}h';
    return '${h}h ${m}m';
  }

  static String _formatTime(DateTime dt) {
    final h = dt.hour.toString().padLeft(2, '0');
    final m = dt.minute.toString().padLeft(2, '0');
    return '$h:$m';
  }
}

/// Một dòng cấu hình ca làm việc theo nhóm ngày trong tuần (từ `/api/v1/mobile/attendance/shifts`).
@immutable
class WeeklyShiftPolicyItem {
  const WeeklyShiftPolicyItem({
    required this.weekdays,
    required this.dayLabel,
    required this.isWorkingDay,
    this.shiftStartHour = 8,
    this.shiftStartMinute = 0,
    this.shiftEndHour = 17,
    this.shiftEndMinute = 0,
    this.lunchStartHour = 12,
    this.lunchStartMinute = 0,
    this.lunchEndHour = 13,
    this.lunchEndMinute = 0,
    this.morningTargetMinutes = 240,
    this.afternoonTargetMinutes = 240,
    this.targetWorkMinutes = 480,
  });

  final List<int> weekdays; // ISO 1=Mon .. 7=Sun
  final String dayLabel;
  final bool isWorkingDay;
  final int shiftStartHour;
  final int shiftStartMinute;
  final int shiftEndHour;
  final int shiftEndMinute;
  final int lunchStartHour;
  final int lunchStartMinute;
  final int lunchEndHour;
  final int lunchEndMinute;
  final int morningTargetMinutes;
  final int afternoonTargetMinutes;
  final int targetWorkMinutes;

  bool containsWeekday(int weekday) => weekdays.contains(weekday);

  static int _intOr(dynamic val, int fallback) {
    if (val == null || val == false) return fallback;
    if (val is num) return val.toInt();
    return int.tryParse(val.toString()) ?? fallback;
  }

  static String _pad2(int v) => v.toString().padLeft(2, '0');

  static String _fmtHm(int h, int m) => '${_pad2(h)}:${_pad2(m)}';

  static String _fmtDurationBadge(int mins) {
    final h = mins ~/ 60;
    final m = mins % 60;
    final hStr = '${h}h${m.toString().padLeft(2, '0')}';
    return '$hStr (${mins}p)';
  }

  static String _fmtHoursCompact(int mins) {
    final h = mins ~/ 60;
    final m = mins % 60;
    if (m == 0) return '${h}h';
    return '${h}h${m.toString().padLeft(2, '0')}';
  }

  String get timeRangeFormatted => isWorkingDay
      ? '${_fmtHm(shiftStartHour, shiftStartMinute)} – ${_fmtHm(shiftEndHour, shiftEndMinute)}'
      : 'Ngày nghỉ cuối tuần';

  String get lunchBreakFormatted => isWorkingDay
      ? 'Nghỉ trưa ${_fmtHm(lunchStartHour, lunchStartMinute)} – ${_fmtHm(lunchEndHour, lunchEndMinute)}'
      : 'Nghỉ ngơi theo chế độ công ty';

  String get breakdownFormatted => isWorkingDay
      ? 'Ca sáng: ${_fmtHm(shiftStartHour, shiftStartMinute)} - ${_fmtHm(lunchStartHour, lunchStartMinute)} (${_fmtHoursCompact(morningTargetMinutes)}) • Ca chiều: ${_fmtHm(lunchEndHour, lunchEndMinute)} - ${_fmtHm(shiftEndHour, shiftEndMinute)} (${_fmtHoursCompact(afternoonTargetMinutes)})'
      : 'Không tính định mức ca làm việc';

  String get totalHoursBadge =>
      isWorkingDay ? _fmtDurationBadge(targetWorkMinutes) : 'Nghỉ lễ/tuần';

  factory WeeklyShiftPolicyItem.fromMap(Map<String, dynamic> map) {
    final rawWeekdays = map['weekdays'];
    final parsedWeekdays = <int>[];
    if (rawWeekdays is List) {
      for (final w in rawWeekdays) {
        final parsed = _intOr(w, 0);
        if (parsed >= 1 && parsed <= 7) {
          parsedWeekdays.add(parsed);
        }
      }
    }
    final rawLabel = map['day_label'];
    final dayLabel = (rawLabel is String && rawLabel.trim().isNotEmpty)
        ? rawLabel.trim()
        : 'Ngày làm việc';
    final rawIsWorking = map['is_working_day'];
    final isWorkingDay = rawIsWorking == null
        ? _intOr(map['target_work_minutes'], 0) > 0
        : (rawIsWorking == true || rawIsWorking == 1 || rawIsWorking == 'true');

    return WeeklyShiftPolicyItem(
      weekdays: List.unmodifiable(parsedWeekdays),
      dayLabel: dayLabel,
      isWorkingDay: isWorkingDay,
      shiftStartHour: _intOr(map['shift_start_hour'], 8),
      shiftStartMinute: _intOr(map['shift_start_minute'], 0),
      shiftEndHour: _intOr(map['shift_end_hour'], 17),
      shiftEndMinute: _intOr(map['shift_end_minute'], 0),
      lunchStartHour: _intOr(map['lunch_start_hour'], 12),
      lunchStartMinute: _intOr(map['lunch_start_minute'], 0),
      lunchEndHour: _intOr(map['lunch_end_hour'], 13),
      lunchEndMinute: _intOr(map['lunch_end_minute'], 0),
      morningTargetMinutes: _intOr(map['morning_target_minutes'], isWorkingDay ? 240 : 0),
      afternoonTargetMinutes: _intOr(map['afternoon_target_minutes'], isWorkingDay ? 240 : 0),
      targetWorkMinutes: _intOr(map['target_work_minutes'], isWorkingDay ? 480 : 0),
    );
  }

  /// Bảng ca chuẩn mặc định của 360 CORP (bắt buộc làm fallback khi server không trả hoặc lỗi).
  static const List<WeeklyShiftPolicyItem> standard360Policy = [
    WeeklyShiftPolicyItem(
      weekdays: [DateTime.monday],
      dayLabel: 'Thứ Hai (T2)',
      isWorkingDay: true,
      shiftStartHour: 7,
      shiftStartMinute: 30,
      shiftEndHour: 17,
      shiftEndMinute: 0,
      lunchStartHour: 12,
      lunchStartMinute: 0,
      lunchEndHour: 13,
      lunchEndMinute: 0,
      morningTargetMinutes: 270,
      afternoonTargetMinutes: 240,
      targetWorkMinutes: 510,
    ),
    WeeklyShiftPolicyItem(
      weekdays: [DateTime.tuesday, DateTime.wednesday, DateTime.thursday, DateTime.friday],
      dayLabel: 'Thứ Ba – Thứ Sáu (T3 - T6)',
      isWorkingDay: true,
      shiftStartHour: 8,
      shiftStartMinute: 0,
      shiftEndHour: 17,
      shiftEndMinute: 0,
      lunchStartHour: 12,
      lunchStartMinute: 0,
      lunchEndHour: 13,
      lunchEndMinute: 0,
      morningTargetMinutes: 240,
      afternoonTargetMinutes: 240,
      targetWorkMinutes: 480,
    ),
    WeeklyShiftPolicyItem(
      weekdays: [DateTime.saturday],
      dayLabel: 'Thứ Bảy (T7)',
      isWorkingDay: true,
      shiftStartHour: 8,
      shiftStartMinute: 0,
      shiftEndHour: 16,
      shiftEndMinute: 30,
      lunchStartHour: 12,
      lunchStartMinute: 0,
      lunchEndHour: 13,
      lunchEndMinute: 0,
      morningTargetMinutes: 240,
      afternoonTargetMinutes: 210,
      targetWorkMinutes: 450,
    ),
    WeeklyShiftPolicyItem(
      weekdays: [DateTime.sunday],
      dayLabel: 'Chủ Nhật (CN)',
      isWorkingDay: false,
      shiftStartHour: 0,
      shiftStartMinute: 0,
      shiftEndHour: 0,
      shiftEndMinute: 0,
      lunchStartHour: 0,
      lunchStartMinute: 0,
      lunchEndHour: 0,
      lunchEndMinute: 0,
      morningTargetMinutes: 0,
      afternoonTargetMinutes: 0,
      targetWorkMinutes: 0,
    ),
  ];

  static List<WeeklyShiftPolicyItem> parseWeeklyList(dynamic raw) {
    if (raw is! List || raw.isEmpty) {
      return standard360Policy;
    }
    final items = raw
        .whereType<Map>()
        .map((m) => WeeklyShiftPolicyItem.fromMap(Map<String, dynamic>.from(m)))
        .where((item) => item.weekdays.isNotEmpty)
        .toList();
    return items.isEmpty ? standard360Policy : List.unmodifiable(items);
  }
}
