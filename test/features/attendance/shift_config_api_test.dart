import 'package:flutter_test/flutter_test.dart';
import 'package:vcloud/core/api/odoo_api_client.dart';
import 'package:vcloud/core/error/failure.dart';
import 'package:vcloud/features/attendance/data/attendance_repository.dart';
import 'package:vcloud/features/attendance/domain/shift_calculator.dart';

class _FakeShiftsOdooClient extends OdooApiClient {
  _FakeShiftsOdooClient(this.handler) : super(baseUrl: 'https://example.test');

  final Future<dynamic> Function(String path, Map<String, Object?> query) handler;
  final List<String> calledPaths = [];

  @override
  Future<dynamic> get(
    String path, {
    Map<String, Object?> query = const <String, Object?>{},
    bool auth = true,
  }) async {
    calledPaths.add(path);
    return handler(path, query);
  }
}

void main() {
  group('ShiftConfig Dynamic API Mapping & Calculation Tests', () {
    test('ShiftConfig.fromMap parses complete backend JSON payload accurately', () {
      final jsonPayload = <String, dynamic>{
        'day_name': 'Thứ Ba - Thứ Sáu',
        'shift_start_hour': 8,
        'shift_start_minute': 0,
        'shift_end_hour': 17,
        'shift_end_minute': 0,
        'lunch_start_hour': 12,
        'lunch_start_minute': 0,
        'lunch_end_hour': 13,
        'lunch_end_minute': 0,
        'morning_target_minutes': 240,
        'afternoon_target_minutes': 240,
        'target_work_minutes': 480,
        'allow_early_checkin_work_hours': false,
      };

      final config = ShiftConfig.fromMap(jsonPayload);

      expect(config.dayName, equals('Thứ Ba - Thứ Sáu'));
      expect(config.shiftStartHour, equals(8));
      expect(config.shiftEndHour, equals(17));
      expect(config.lunchStartHour, equals(12));
      expect(config.lunchEndHour, equals(13));
      expect(config.morningTargetMinutes, equals(240));
      expect(config.afternoonTargetMinutes, equals(240));
      expect(config.targetWorkMinutes, equals(480));
      expect(config.morningHoursFormatted, equals('4h'));
      expect(config.afternoonHoursFormatted, equals('4h'));
      expect(config.targetHoursFormatted, equals('8h'));
      expect(config.morningTimeRange, equals('08:00 - 12:00'));
      expect(config.lunchTimeRange, equals('12:00 - 13:00'));
      expect(config.afternoonTimeRange, equals('13:00 - 17:00'));
    });

    test('ShiftConfig.fromMap handles custom company shifts from Odoo resource.calendar', () {
      // Ví dụ ca làm việc đặc thù 07:30 - 16:30 (Sáng: 4h30, Chiều: 3h30 => 8h)
      final customPayload = <String, dynamic>{
        'day_name': 'Ca Đặc Thù',
        'shift_start_hour': 7,
        'shift_start_minute': 30,
        'shift_end_hour': 16,
        'shift_end_minute': 30,
        'lunch_start_hour': 12,
        'lunch_start_minute': 0,
        'lunch_end_hour': 13,
        'lunch_end_minute': 0,
        'morning_target_minutes': 270,
        'afternoon_target_minutes': 210,
        'target_work_minutes': 480,
        'allow_early_checkin_work_hours': true,
      };

      final config = ShiftConfig.fromMap(customPayload);

      expect(config.dayName, equals('Ca Đặc Thù'));
      expect(config.shiftStartHour, equals(7));
      expect(config.shiftStartMinute, equals(30));
      expect(config.morningHoursFormatted, equals('4h30'));
      expect(config.afternoonHoursFormatted, equals('3h30'));
      expect(config.morningTimeRange, equals('07:30 - 12:00'));
      expect(config.afternoonTimeRange, equals('13:00 - 16:30'));
    });

    test('ShiftCalculator calculates correct progress using dynamic API config', () {
      const config = ShiftConfig(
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
        dayName: 'Thứ Ba - Thứ Sáu',
      );

      final now = DateTime.now();
      // Giả lập checkin lúc 8:00 sáng
      final checkin = DateTime(now.year, now.month, now.day, 8, 0);

      final progress = ShiftCalculator.calculate(
        checkinTime: checkin,
        config: config,
      );

      expect(progress.config.dayName, equals('Thứ Ba - Thứ Sáu'));
      expect(progress.config.targetWorkMinutes, equals(480));
      expect(progress.config.morningTargetMinutes, equals(240));
    });

    test('ShiftConfig.toMap serializes accurately for local persistence', () {
      const config = ShiftConfig(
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
        dayName: 'Thứ Hai',
      );

      final map = config.toMap();
      expect(map['day_name'], equals('Thứ Hai'));
      expect(map['target_work_minutes'], equals(480));
      expect(map['morning_target_minutes'], equals(240));

      final restored = ShiftConfig.fromMap(map);
      expect(restored.dayName, equals(config.dayName));
      expect(restored.targetWorkMinutes, equals(config.targetWorkMinutes));
    });

    test('ShiftConfig.fromMap retains Saturday clamp (08:00 - 16:30 / 450m)', () {
      final satConfig = ShiftConfig.fromMap(<String, dynamic>{
        'day_name': 'Thứ Bảy',
        'shift_start_hour': 8,
        'shift_start_minute': 0,
        'shift_end_hour': 17,
        'shift_end_minute': 0,
        'afternoon_target_minutes': 240,
        'target_work_minutes': 480,
      });

      expect(satConfig.shiftEndHour, equals(16));
      expect(satConfig.shiftEndMinute, equals(30));
      expect(satConfig.afternoonTargetMinutes, equals(210));
      expect(satConfig.targetWorkMinutes, equals(450));
    });

    test('WeeklyShiftPolicyItem.parseWeeklyList parses dynamic payload and handles Odoo false/null safely', () {
      final parsed = WeeklyShiftPolicyItem.parseWeeklyList([
        {
          'weekdays': [1, 2, 3, 4, 5],
          'day_label': 'Thứ Hai – Thứ Sáu (T2 - T6)',
          'is_working_day': true,
          'shift_start_hour': 8,
          'shift_start_minute': false,
          'shift_end_hour': 17,
          'shift_end_minute': 30,
          'lunch_start_hour': 12,
          'lunch_start_minute': 0,
          'lunch_end_hour': 13,
          'lunch_end_minute': 30,
          'morning_target_minutes': 240,
          'afternoon_target_minutes': 240,
          'target_work_minutes': 480,
        },
        {
          'weekdays': [6, 7],
          'day_label': 'Cuối tuần (T7 - CN)',
          'is_working_day': false,
        },
      ]);

      expect(parsed.length, equals(2));
      expect(parsed[0].timeRangeFormatted, equals('08:00 – 17:30'));
      expect(parsed[0].lunchBreakFormatted, equals('Nghỉ trưa 12:00 – 13:30'));
      expect(parsed[0].containsWeekday(DateTime.wednesday), isTrue);
      expect(parsed[1].isWorkingDay, isFalse);
      expect(parsed[1].totalHoursBadge, equals('Nghỉ lễ/tuần'));
    });

    test('AttendanceRepository reads /api/v1/mobile/attendance/shifts and caches weekly_shifts', () async {
      AttendanceRepository.clearCache();
      final client = _FakeShiftsOdooClient((path, _) async {
        expect(path, equals('/api/v1/mobile/attendance/shifts'));
        return <String, dynamic>{
          'day_name': 'Ca Custom',
          'shift_start_hour': 9,
          'shift_start_minute': 0,
          'shift_end_hour': 18,
          'shift_end_minute': 0,
          'lunch_start_hour': 12,
          'lunch_start_minute': 0,
          'lunch_end_hour': 13,
          'lunch_end_minute': 0,
          'morning_target_minutes': 180,
          'afternoon_target_minutes': 300,
          'target_work_minutes': 480,
          'weekly_shifts': [
            {
              'weekdays': [1, 2, 3, 4, 5],
              'day_label': 'Thứ Hai – Thứ Sáu',
              'is_working_day': true,
              'shift_start_hour': 9,
              'shift_start_minute': 0,
              'shift_end_hour': 18,
              'shift_end_minute': 0,
              'lunch_start_hour': 12,
              'lunch_start_minute': 0,
              'lunch_end_hour': 13,
              'lunch_end_minute': 0,
              'morning_target_minutes': 180,
              'afternoon_target_minutes': 300,
              'target_work_minutes': 480,
            },
          ],
        };
      });

      final repo = AttendanceRepository(client: client);
      final cfg = await repo.getShiftConfig();
      expect(cfg.shiftStartHour, equals(9));
      expect(client.calledPaths, equals(['/api/v1/mobile/attendance/shifts']));

      final weekly = await repo.getWeeklyShiftPolicy();
      expect(weekly.length, equals(1));
      expect(weekly.first.dayLabel, equals('Thứ Hai – Thứ Sáu'));
    });

    test('AttendanceRepository safely falls back to standard 360 CORP policy on 404/error (Odoo 17)', () async {
      AttendanceRepository.clearCache();
      final client = _FakeShiftsOdooClient((path, _) async {
        if (path == '/api/v1/mobile/attendance/shifts') {
          throw Failure('Not Found', statusCode: 404);
        }
        return <String, dynamic>{
          'day_name': 'Thứ Ba - Thứ Sáu',
          'shift_start_hour': 8,
          'shift_start_minute': 0,
          'shift_end_hour': 17,
          'shift_end_minute': 0,
          'lunch_start_hour': 12,
          'lunch_start_minute': 0,
          'lunch_end_hour': 13,
          'lunch_end_minute': 0,
          'morning_target_minutes': 240,
          'afternoon_target_minutes': 240,
          'target_work_minutes': 480,
        };
      });

      final repo = AttendanceRepository(client: client);
      final cfg = await repo.getShiftConfig();
      expect(cfg.shiftStartHour, equals(8));
      expect(client.calledPaths, equals(['/api/v1/mobile/attendance/shifts', '/api/v1/mobile/attendance/config']));

      final weekly = await repo.getWeeklyShiftPolicy();
      expect(weekly.length, equals(4));
      expect(weekly.first.dayLabel, equals('Thứ Hai (T2)'));
      expect(weekly[2].timeRangeFormatted, equals('08:00 – 16:30'));
    });
  });
}
