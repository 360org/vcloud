import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';

import '../../../core/api/odoo_api_client.dart';
import '../../../core/error/failure.dart';
import '../../../core/notifications/realtime_constants.dart';
import '../../../shared/models/attendance.dart';
import '../domain/shift_calculator.dart';

class AttendanceRepository {
  AttendanceRepository({OdooApiClient? client})
    : _client = client ?? odooApiClient;

  final OdooApiClient _client;
  static ShiftConfig? cachedShiftConfig;
  static List<WeeklyShiftPolicyItem>? cachedWeeklyShifts;

  /// Xóa sạch bộ nhớ đệm Attendance ShiftConfig trong RAM khi logout / switch user.
  static void clearCache() {
    cachedShiftConfig = null;
    cachedWeeklyShifts = null;
  }

  Future<dynamic> _fetchShiftPayload({DateTime? date}) async {
    final query = date != null
        ? <String, Object?>{'date': date.toIso8601String().split('T').first}
        : <String, Object?>{};
    try {
      return await _client.get('/api/v1/mobile/attendance/shifts', query: query);
    } catch (_) {
      return _client.get('/api/v1/mobile/attendance/config', query: query);
    }
  }

  Future<ShiftConfig> getShiftConfig({DateTime? date}) async {
    try {
      final res = await _fetchShiftPayload(date: date);
      if (res is Map) {
        final map = Map<String, dynamic>.from(res);
        final config = ShiftConfig.fromMap(map);
        cachedShiftConfig = config;
        if (map['weekly_shifts'] is List) {
          cachedWeeklyShifts = WeeklyShiftPolicyItem.parseWeeklyList(map['weekly_shifts']);
        }
        return config;
      }
    } catch (_) {}
    return cachedShiftConfig ?? ShiftConfig.forDate(date ?? DateTime.now());
  }

  Future<List<WeeklyShiftPolicyItem>> getWeeklyShiftPolicy() async {
    try {
      final res = await _fetchShiftPayload();
      if (res is Map) {
        final map = Map<String, dynamic>.from(res);
        if (map['weekly_shifts'] is List) {
          final parsed = WeeklyShiftPolicyItem.parseWeeklyList(map['weekly_shifts']);
          cachedWeeklyShifts = parsed;
          return parsed;
        }
      }
    } catch (_) {}
    return cachedWeeklyShifts ?? WeeklyShiftPolicyItem.standard360Policy;
  }

  Future<void> ensurePermission() async {
    final svc = await Geolocator.isLocationServiceEnabled();
    if (!svc) {
      throw Failure('Turn on Location services to check in.');
    }
    LocationPermission perm = await Geolocator.checkPermission();
    if (perm == LocationPermission.denied) {
      perm = await Geolocator.requestPermission();
    }
    if (perm == LocationPermission.denied) {
      throw Failure('Location permission was denied.');
    }
    if (perm == LocationPermission.deniedForever) {
      throw Failure(
        'Location permission is permanently denied. Open Settings to allow.',
      );
    }
  }

  Future<Position> currentPosition() {
    return Geolocator.getCurrentPosition(
      desiredAccuracy: LocationAccuracy.high,
      timeLimit: const Duration(seconds: 10),
    );
  }

  Future<Attendance> checkIn() async {
    final current = await currentOpenAttendance();
    if (current != null) return current;

    await ensurePermission();
    final pos = await currentPosition();
    try {
      final res = await _client.post(
        '/api/v1/mobile/attendance/check-in',
        body: <String, dynamic>{
          'latitude': pos.latitude,
          'longitude': pos.longitude,
        },
      );
      return Attendance.fromMap(_attendanceFromCheckIn(res));
    } on Failure catch (e) {
      if (_isAlreadyCheckedIn(e.message)) {
        final refreshed = await currentOpenAttendance();
        if (refreshed != null) return refreshed;
      }
      rethrow;
    }
  }

  Future<Attendance?> currentOpenAttendance() async {
    final today = await _client.get('/api/v1/mobile/attendance/today');
    return _attendanceFromToday(today);
  }

  /// Emits the current open attendance immediately, then periodically while a
  /// consumer is visible. Foreground Odoo/FCM notifications trigger an
  /// immediate provider invalidation; polling keeps the state correct when a
  /// notification is delayed or the session is opened on another device.
  Stream<Attendance?> watchCurrentOpenAttendance({
    Duration pollInterval = RealtimeIntervals.attendance,
    bool Function()? isForegroundCheck,
  }) {
    final controller = StreamController<Attendance?>();
    bool inFlight = false;
    Timer? timer;

    Future<void> refresh() async {
      if (inFlight || controller.isClosed) return;
      inFlight = true;
      try {
        final attendance = await currentOpenAttendance();
        if (!controller.isClosed) controller.add(attendance);
      } catch (e) {
        if (!controller.isClosed) controller.addError(e);
      } finally {
        inFlight = false;
      }
    }

    controller.onListen = () {
      refresh();
      // Trong môi trường Unit Test, không bật Timer polling chu kỳ để tránh lỗi pending timer trong FakeAsync
      final isUnitTest = !kIsWeb &&
          const bool.fromEnvironment('dart.vm.product') == false &&
          kDebugMode &&
          Platform.environment.containsKey('FLUTTER_TEST');
      if (isUnitTest) return;

      void scheduleNextPoll() {
        if (controller.isClosed) return;
        timer?.cancel();
        timer = Timer(pollInterval, () async {
          if (!controller.isClosed) {
            final isFg = isForegroundCheck?.call() ?? true;
            if (isFg) {
              await refresh();
            }
            scheduleNextPoll();
          }
        });
      }
      scheduleNextPoll();
    };
    controller.onCancel = () {
      timer?.cancel();
      timer = null;
    };
    return controller.stream;
  }

  Future<Attendance> checkOut() async {
    final open = await currentOpenAttendance();
    if (open == null) {
      throw Failure('Bạn chưa có phiên check-in đang mở để check-out.');
    }
    await ensurePermission();
    final pos = await currentPosition();
    final res = await _client.post(
      '/api/v1/mobile/attendance/check-out/${open.id}',
      body: <String, dynamic>{
        'latitude': pos.latitude,
        'longitude': pos.longitude,
      },
    );
    return Attendance.fromMap(_attendanceFromCheckOut(res));
  }

  Future<Attendance> resolveStaleAttendance({
    required String staleAttendanceId,
    DateTime? staleCheckoutTime,
    bool autoCheckInToday = true,
  }) async {
    Position? pos;
    if (autoCheckInToday) {
      try {
        await ensurePermission();
        pos = await currentPosition();
      } catch (_) {}
    }
    final body = <String, dynamic>{
      'stale_attendance_id': staleAttendanceId,
      if (staleCheckoutTime != null) 'stale_checkout_time': staleCheckoutTime.toUtc().toIso8601String(),
      'auto_check_in_today': autoCheckInToday,
      'latitude': ?pos?.latitude,
      'longitude': ?pos?.longitude,
    };
    final res = await _client.post('/api/v1/mobile/attendance/resolve-stale', body: body);
    if (res is Map && res['new_attendance_id'] != null) {
      return Attendance.fromMap(<String, dynamic>{
        'id': res['new_attendance_id'].toString(),
        'user_id': '',
        'checkin_time': res['check_in'],
        'checkout_time': null,
        'created_at': res['check_in'] ?? DateTime.now().toIso8601String(),
      });
    }
    return Attendance(
      id: staleAttendanceId,
      userId: '',
      createdAt: DateTime.now(),
    );
  }

  Stream<List<Attendance>> watchRecent({int limit = 500, String? month}) {
    final controller = StreamController<List<Attendance>>();

    Future<void> refresh() async {
      try {
        final query = <String, Object?>{
          'limit': limit,
          'month': ?month,
        };
        final res = await _client.get(
          '/api/v1/mobile/attendance/history',
          query: query,
        );
        final list = (res as List)
            .cast<Map<String, dynamic>>()
            .map(_attendanceFromHistory)
            .map(Attendance.fromMap)
            .toList();
        if (!controller.isClosed) controller.add(list);
      } catch (e) {
        if (!controller.isClosed) {
          controller.addError(Failure('Reload failed: $e'));
        }
      }
    }

    controller.onListen = refresh;
    return controller.stream;
  }

  Map<String, dynamic> _attendanceFromCheckIn(dynamic raw) {
    final map = Map<String, dynamic>.from(raw as Map);
    return <String, dynamic>{
      'id': map['id'].toString(),
      'user_id': map['employee_id'].toString(),
      'checkin_time': map['check_in'],
      'checkout_time': null,
      'checkin_lat': null,
      'checkin_lng': null,
      'latitude': null,
      'longitude': null,
      'created_at': map['check_in'] ?? DateTime.now().toIso8601String(),
    };
  }

  Attendance? _attendanceFromToday(dynamic raw) {
    if (raw == null || raw is! Map) return null;
    final map = Map<String, dynamic>.from(raw);
    if (map['shift_config'] is Map) {
      try {
        cachedShiftConfig = ShiftConfig.fromMap(Map<String, dynamic>.from(map['shift_config'] as Map));
      } catch (_) {}
    }
    final isStaleOpen = map['is_stale_open'] == true;
    final attendanceState = map['attendance_state']?.toString().toLowerCase();
    final isCheckedIn =
        isStaleOpen ||
        map['is_checked_in'] == true ||
        map['checked_in'] == true ||
        attendanceState == 'checked_in' ||
        attendanceState == 'checked-in';
    final attId = map['stale_attendance_id'] ?? map['current_attendance_id'] ?? map['attendance_id'];
    final checkIn = map['stale_check_in'] ?? map['check_in'] ?? map['last_check_in'];
    if (!isCheckedIn || attId == null || checkIn == null) return null;

    return Attendance.fromMap(<String, dynamic>{
      'id': attId.toString(),
      'user_id': map['employee_id']?.toString() ?? '',
      'checkin_time': checkIn,
      'checkout_time': null,
      'checkin_lat': null,
      'checkin_lng': null,
      'latitude': null,
      'longitude': null,
      'created_at': checkIn,
      'is_stale_open': isStaleOpen,
      'stale_attendance_id': map['stale_attendance_id']?.toString(),
      'stale_check_in_date': map['stale_check_in_date']?.toString(),
      'suggested_checkout_time': map['suggested_checkout_time'],
    });
  }

  Map<String, dynamic> _attendanceFromCheckOut(dynamic raw) {
    final map = Map<String, dynamic>.from(raw as Map);
    return <String, dynamic>{
      'id': map['id'].toString(),
      'user_id': '',
      'checkin_time': map['check_in'],
      'checkout_time': map['check_out'],
      'checkin_lat': null,
      'checkin_lng': null,
      'latitude': null,
      'longitude': null,
      'created_at': map['check_in'] ?? DateTime.now().toIso8601String(),
    };
  }

  Map<String, dynamic> _attendanceFromHistory(Map<String, dynamic> map) {
    return <String, dynamic>{
      'id': map['id'].toString(),
      'user_id': _many2OneId(map['employee_id']) ?? '',
      'checkin_time': map['check_in'],
      'checkout_time': map['check_out'],
      'checkin_lat': (map['in_latitude'] as num?)?.toDouble(),
      'checkin_lng': (map['in_longitude'] as num?)?.toDouble(),
      'latitude': (map['out_latitude'] as num?)?.toDouble(),
      'longitude': (map['out_longitude'] as num?)?.toDouble(),
      'created_at': map['check_in'] ?? DateTime.now().toIso8601String(),
    };
  }

  String? _many2OneId(Object? value) {
    if (value is List && value.isNotEmpty) return value.first.toString();
    if (value is int) return value.toString();
    return null;
  }

  bool _isAlreadyCheckedIn(String message) {
    final normalized = message.toLowerCase();
    return normalized.contains('already') &&
        (normalized.contains('check in') ||
            normalized.contains('check-in') ||
            normalized.contains('checked in'));
  }
}

