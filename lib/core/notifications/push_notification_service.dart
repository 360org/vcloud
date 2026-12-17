import 'dart:async';
import 'dart:convert';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:uuid/uuid.dart';

import '../config/env.dart';
import '../../features/chat_v2/application/chat_v2_callkit_service.dart';
import 'firebase_push_options.dart';
import 'push_notification_repository.dart';

const _installationIdKey = 'vcloud_push_installation_id';
const _deviceTokenKey = 'vcloud_push_device_token';

const AndroidNotificationChannel vcloudHighImportanceChannel =
    AndroidNotificationChannel(
  'vcloud_high_importance_channel',
  'Thông báo quan trọng VCloud',
  description: 'Kênh nhận thông báo tin nhắn và phiếu hỗ trợ nổi',
  importance: Importance.max,
);

@pragma('vm:entry-point')
Future<void> vcloudFirebaseMessagingBackgroundHandler(
  RemoteMessage message,
) async {
  if (!Env.firebasePushConfigured) return;
  try {
    await Firebase.initializeApp(options: VCloudFirebaseOptions.currentPlatform);

    // Kích hoạt CallKit Incoming Call khi nhận FCM wake-up ở Background / Lock screen
    final data = message.data;
    final eventType = (data['event_type'] ?? data['event'] ?? data['type'] ?? '').toString();
    if (eventType == 'vmobile_call_ended') {
      await ChatV2CallKitService.instance.endAllCalls();
    } else if (eventType == 'vmobile_call_incoming') {
      final channelId = int.tryParse(data['channel_id']?.toString() ?? '0') ?? 0;
      final callerId = int.tryParse(data['caller_id']?.toString() ?? '0') ?? 0;
      final callId = int.tryParse(data['call_id']?.toString() ?? '0') ?? 0;
      final callerName = data['caller_name']?.toString() ?? 'Đồng nghiệp';
      final callerAvatar = data['caller_avatar']?.toString();
      final callUuid = data['call_uuid']?.toString() ?? 'call_${channelId}_${DateTime.now().millisecondsSinceEpoch}';

      if (channelId > 0) {
        await ChatV2CallKitService.instance.showIncomingCall(
          callUuid: callUuid,
          callerName: callerName,
          callerAvatar: callerAvatar,
          channelId: channelId,
          callerId: callerId,
          callId: callId,
        );
      }
    }
  } catch (e) {
    debugPrint('Background handler Firebase init error: $e');
  }
}

/// Ngoại lệ khi người dùng từ chối hoặc tắt quyền nhận thông báo trong Cài đặt thiết bị.
class NotificationPermissionDeniedException implements Exception {
  const NotificationPermissionDeniedException();

  @override
  String toString() =>
      'Bạn đã tắt quyền thông báo trong Cài đặt. Vui lòng bật lại để nhận tin nhắn và cập nhật mới.';
}

class PushNotificationService {
  PushNotificationService({
    PushNotificationRepository? repository,
    FlutterSecureStorage? storage,
    this._messaging,
  }) : _repository = repository ?? PushNotificationRepository(),
       _storage = storage ??
           const FlutterSecureStorage(
             aOptions: AndroidOptions(
               encryptedSharedPreferences: true,
               resetOnError: false,
             ),
           );

  final PushNotificationRepository _repository;
  final FlutterSecureStorage _storage;
  final FlutterLocalNotificationsPlugin _localNotifications =
      FlutterLocalNotificationsPlugin();
  FirebaseMessaging? _messaging;

  bool _initialized = false;

  /// Phân loại push cuộc gọi (CallKit / WebRTC), không thả OS banner trùng lặp.
  static bool isCallPush(Map<String, dynamic> data) {
    final eventType = (data['event_type'] ?? data['event'] ?? data['type'] ?? '')
        .toString()
        .toLowerCase();
    return eventType == 'vmobile_call_incoming' ||
        eventType == 'incoming_call' ||
        eventType == 'vmobile_call_ended' ||
        eventType == 'call_ended' ||
        eventType == 'call_cancelled';
  }

  /// Phân loại push tin nhắn Chat V2 / Discuss.
  /// Không phân loại chỉ dựa vào `res_id` vì Ticket/Task/Chatter đều mang `res_id`.
  static bool isChatPush(Map<String, dynamic> data) {
    if (isCallPush(data)) return false;
    final eventType = (data['event_type'] ?? data['event'] ?? data['type'] ?? '')
        .toString()
        .toLowerCase();
    final model = (data['model'] ?? data['res_model'] ?? '')
        .toString()
        .toLowerCase();
    if (eventType.contains('ticket') ||
        eventType.contains('helpdesk') ||
        eventType.contains('task') ||
        eventType.contains('timesheet') ||
        eventType.contains('attendance') ||
        eventType == 'mail_notification' ||
        model.contains('helpdesk') ||
        model.contains('project.task') ||
        model.contains('hr.attendance') ||
        model.contains('hr.applicant')) {
      return false;
    }
    final rawChannelId =
        (data['channel_id'] ?? data['discuss_channel_id'] ?? data['chat_id'] ?? '')
            .toString();
    return eventType == 'chat_message' ||
        eventType.contains('chat') ||
        eventType.contains('discuss') ||
        model == 'discuss.channel' ||
        (rawChannelId.isNotEmpty &&
            rawChannelId != '0' &&
            rawChannelId != 'false');
  }

  /// Broadcast sink for foreground FCM messages. Lazily wired to
  /// [FirebaseMessaging.onMessage] on first access on native platforms; on
  /// web (or when FCM isn't configured) it stays an empty stream so callers
  /// can subscribe unconditionally without per-platform branches.
  ///
  /// This service is a dumb transport — it surfaces `RemoteMessage`s and does
  /// no cache invalidation. The auth controller decides what to refetch.
  final StreamController<RemoteMessage> _onMessageController =
      StreamController<RemoteMessage>.broadcast();
  final StreamController<RemoteMessage> _onMessageOpenedAppController =
      StreamController<RemoteMessage>.broadcast();
  StreamSubscription<RemoteMessage>? _onMessageSubscription;
  StreamSubscription<RemoteMessage>? _onMessageOpenedAppSubscription;
  StreamSubscription<String>? _tokenRefreshSubscription;
  RemoteMessage? _initialLocalNotificationMessage;
  bool _onMessageWired = false;
  bool _onMessageOpenedAppWired = false;

  Stream<RemoteMessage> get onMessageStream {
    if (!Env.firebasePushConfigured) {
      return const Stream<RemoteMessage>.empty();
    }
    _ensureInitialized().then((ok) {
      if (!ok || _onMessageWired) return;
      _onMessageWired = true;
      try {
        _onMessageSubscription = FirebaseMessaging.onMessage.listen(
          (message) {
            final title = message.notification?.title ?? message.data['title'] ?? '(Không có tiêu đề)';
            final body = message.notification?.body ?? message.data['body'] ?? '(Không có nội dung)';
            debugPrint('╔══════════════════════════════════════════════════════════════════╗');
            debugPrint('║ 📩 [FCM PUSH RECEIVED] NHẬN THÔNG BÁO PUSH THÀNH CÔNG            ║');
            debugPrint('╠══════════════════════════════════════════════════════════════════╣');
            debugPrint('║ 📌 Tiêu đề: $title');
            debugPrint('║ 💬 Nội dung: $body');
            debugPrint('║ 📦 Payload: ${message.data}');
            debugPrint('╚══════════════════════════════════════════════════════════════════╝');

            final data = message.data;
            final eventType = (data['event_type'] ?? data['event'] ?? data['type'] ?? '').toString();
            if (eventType == 'vmobile_call_ended') {
              ChatV2CallKitService.instance.endAllCalls();
            } else if (eventType == 'vmobile_call_incoming') {
              final channelId = int.tryParse(data['channel_id']?.toString() ?? '0') ?? 0;
              final callerId = int.tryParse(data['caller_id']?.toString() ?? '0') ?? 0;
              final callId = int.tryParse(data['call_id']?.toString() ?? '0') ?? 0;
              final callerName = data['caller_name']?.toString() ?? 'Đồng nghiệp';
              final callerAvatar = data['caller_avatar']?.toString();
              final callUuid = data['call_uuid']?.toString() ?? 'call_${channelId}_${DateTime.now().millisecondsSinceEpoch}';

              if (channelId > 0) {
                ChatV2CallKitService.instance.showIncomingCall(
                  callUuid: callUuid,
                  callerName: callerName,
                  callerAvatar: callerAvatar,
                  channelId: channelId,
                  callerId: callerId,
                  callId: callId,
                );
              }
            }

            if (!kIsWeb &&
                (defaultTargetPlatform == TargetPlatform.android ||
                    defaultTargetPlatform == TargetPlatform.iOS)) {
              if (!isCallPush(data) && !isChatPush(data)) {
                final rawTitle =
                    message.notification?.title ?? data['title']?.toString();
                final rawBody =
                    message.notification?.body ?? data['body']?.toString();
                final hasContent =
                    (rawTitle != null && rawTitle.isNotEmpty) ||
                        (rawBody != null && rawBody.isNotEmpty);
                if (hasContent) {
                  final badgeNumber = int.tryParse(
                          data['badge']?.toString() ??
                              data['unread_count']?.toString() ??
                              '') ??
                      1;
                  final stableId = (data['message_id'] ??
                          data['event_id'] ??
                          message.messageId ??
                          message.notification.hashCode)
                      .hashCode;
                  _localNotifications.show(
                    id: stableId,
                    title: rawTitle ?? '',
                    body: rawBody ?? '',
                    notificationDetails: NotificationDetails(
                      android: AndroidNotificationDetails(
                        vcloudHighImportanceChannel.id,
                        vcloudHighImportanceChannel.name,
                        channelDescription:
                            vcloudHighImportanceChannel.description,
                        importance: Importance.max,
                        priority: Priority.high,
                        icon: '@mipmap/ic_launcher',
                        number: badgeNumber,
                      ),
                      iOS: const DarwinNotificationDetails(
                        presentAlert: true,
                        presentBadge: true,
                        presentSound: true,
                      ),
                    ),
                    payload: jsonEncode(data),
                  );
                }
              }
            }
            _onMessageController.add(message);
          },
          onError: (e) {
            debugPrint('❌ [FCM PUSH ERROR] FCM onMessage error: $e');
            _onMessageController.addError(e);
          },
        );
      } catch (e) {
        debugPrint('❌ [FCM PUSH EXCEPTION] FCM onMessage listen exception: $e');
      }
    }).catchError((e) {
      debugPrint('ensureInitialized error in onMessageStream: $e');
    });
    return _onMessageController.stream;
  }

  Stream<RemoteMessage> get onMessageOpenedAppStream {
    if (!Env.firebasePushConfigured) {
      return const Stream<RemoteMessage>.empty();
    }
    _ensureInitialized().then((ok) {
      if (!ok || _onMessageOpenedAppWired) return;
      _onMessageOpenedAppWired = true;
      try {
        _onMessageOpenedAppSubscription = FirebaseMessaging.onMessageOpenedApp.listen(
          (message) {
            final title = message.notification?.title ?? message.data['title'] ?? '(Không có tiêu đề)';
            debugPrint('╔══════════════════════════════════════════════════════════════════╗');
            debugPrint('║ 📲 [FCM TAP NOTIFICATION] NGƯỜI DÙNG NHẤN VÀO THÔNG BÁO          ║');
            debugPrint('╠══════════════════════════════════════════════════════════════════╣');
            debugPrint('║ 📌 Tiêu đề: $title');
            debugPrint('║ 📦 Payload: ${message.data}');
            debugPrint('╚══════════════════════════════════════════════════════════════════╝');
            _onMessageOpenedAppController.add(message);
          },
          onError: (e) {
            debugPrint('❌ [FCM PUSH ERROR] FCM onMessageOpenedApp error: $e');
            _onMessageOpenedAppController.addError(e);
          },
        );
      } catch (e) {
        debugPrint('❌ [FCM PUSH EXCEPTION] FCM onMessageOpenedApp listen exception: $e');
      }
    }).catchError((e) {
      debugPrint('ensureInitialized error in onMessageOpenedAppStream: $e');
    });
    return _onMessageOpenedAppController.stream;
  }

  Future<RemoteMessage?> getInitialMessage() async {
    try {
      if (!await _ensureInitialized()) return null;
      final fcmInitial = await _messaging?.getInitialMessage();
      if (fcmInitial != null) return fcmInitial;
      return _initialLocalNotificationMessage;
    } catch (e) {
      debugPrint('getInitialMessage error: $e');
      return null;
    }
  }

  bool _isRegistering = false;

  Future<String?> registerCurrentDevice() async {
    if (_isRegistering) return _currentTokenIfAvailable();
    _isRegistering = true;

    try {
      if (!await _ensureInitialized()) return null;

      final messaging = _messaging!;
      final permission = await messaging.requestPermission(
        alert: true,
        badge: true,
        sound: true,
      );
      if (permission.authorizationStatus == AuthorizationStatus.denied) {
        throw const NotificationPermissionDeniedException();
      }

      if (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS) {
        String? apnsToken = await messaging.getAPNSToken();
        if (apnsToken == null) {
          for (int i = 0; i < 15; i++) {
            await Future.delayed(const Duration(seconds: 1));
            apnsToken = await messaging.getAPNSToken();
            if (apnsToken != null) break;
          }
        }
      }

      if (!kIsWeb) {
        try {
          await messaging.subscribeToTopic('all_devices');
          if (defaultTargetPlatform == TargetPlatform.iOS) {
            await messaging.subscribeToTopic('all_ios');
          } else if (defaultTargetPlatform == TargetPlatform.android) {
            await messaging.subscribeToTopic('all_android');
          }
        } catch (_) {}
      }

      _tokenRefreshSubscription ??= messaging.onTokenRefresh.listen((newToken) async {
        if (newToken.isEmpty) return;
        try {
          final installationId = await _installationId();
          final packageInfo = await PackageInfo.fromPlatform();
          await _repository.registerDevice(
            deviceToken: newToken,
            platform: _platformName,
            deviceName: _deviceName,
            installationId: installationId,
            appVersion: '${packageInfo.version}+${packageInfo.buildNumber}',
          );
          await _storage.write(key: _deviceTokenKey, value: newToken);
        } catch (_) {}
      });

      String? token;
      for (int retry = 0; retry < 3; retry++) {
        try {
          token = await messaging.getToken(
            vapidKey: kIsWeb ? Env.firebaseVapidKey : null,
          );
          if (token != null && token.isNotEmpty) break;
        } catch (e) {
          if (retry == 2) rethrow;
          await Future.delayed(const Duration(seconds: 2));
        }
      }

      if (token == null || token.isEmpty) {
        throw Exception('FCM Token trả về rỗng từ Firebase.');
      }

      final installationId = await _installationId();
      final packageInfo = await PackageInfo.fromPlatform();

      debugPrint('🔔 Push notification token registered ($_platformName, ${packageInfo.version}+${packageInfo.buildNumber}).');

      final regResult = await _repository.registerDevice(
        deviceToken: token,
        platform: _platformName,
        deviceName: _deviceName,
        installationId: installationId,
        appVersion: '${packageInfo.version}+${packageInfo.buildNumber}',
      );

      debugPrint('╔══════════════════════════════════════════════════════════════════╗');
      debugPrint('║ 🔔 [FCM PUSH TOKEN] ĐĂNG KÝ THIẾT BỊ LÊN BACKEND THÀNH CÔNG      ║');
      debugPrint('╠══════════════════════════════════════════════════════════════════╣');
      debugPrint('║ 📱 Nền tảng : $_platformName ($_deviceName)');
      debugPrint('║ 🆔 Device ID: ${regResult.deviceId} (Status: ${regResult.status})');
      debugPrint('║ 🔑 FCM Token: $token');
      debugPrint('╚══════════════════════════════════════════════════════════════════╝');

      await _storage.write(key: _deviceTokenKey, value: token);
      return token;
    } finally {
      _isRegistering = false;
    }
  }

  Future<Map<String, String>> getDeviceInfo() async {
    final installationId = await _installationId();
    final packageInfo = await PackageInfo.fromPlatform();
    final storedToken = await _storage.read(key: _deviceTokenKey);
    final token = storedToken ?? await _currentTokenIfAvailable() ?? 'Chưa tạo token';

    return {
      'platform': _platformName,
      'deviceName': _deviceName,
      'installationId': installationId,
      'appVersion': '${packageInfo.version}+${packageInfo.buildNumber}',
      'token': token,
    };
  }

  Future<void> unregisterCurrentDevice() async {
    try {
      final storedToken = await _storage.read(key: _deviceTokenKey);
      final token = storedToken ?? await _currentTokenIfAvailable();
      if (token == null || token.isEmpty) return;
      await _repository.unregisterDevice(deviceToken: token);
      await _storage.delete(key: _deviceTokenKey);
      debugPrint('📴 [FCM PUSH] Đã hủy đăng ký token thiết bị thành công.');
    } catch (e) {
      debugPrint('⚠️ [FCM PUSH UNREGISTER ERROR]: $e');
    }
  }

  /// Releases FCM subscriptions. Called on logout so a listener
  /// never survives a session.
  void dispose() {
    _onMessageSubscription?.cancel();
    _onMessageSubscription = null;
    _onMessageWired = false;
    _onMessageOpenedAppSubscription?.cancel();
    _onMessageOpenedAppSubscription = null;
    _onMessageOpenedAppWired = false;
    _tokenRefreshSubscription?.cancel();
    _tokenRefreshSubscription = null;
  }

  Future<bool> _ensureInitialized() async {
    if (!Env.firebasePushConfigured) return false;
    if (_initialized) return true;

    try {
      await Firebase.initializeApp(
        options: VCloudFirebaseOptions.currentPlatform,
      );
      _messaging ??= FirebaseMessaging.instance;
      if (!kIsWeb) {
        FirebaseMessaging.onBackgroundMessage(
          vcloudFirebaseMessagingBackgroundHandler,
        );
      }
      await _messaging!.setForegroundNotificationPresentationOptions(
        alert: false,
        badge: true,
        sound: false,
      );
      if (!kIsWeb &&
          (defaultTargetPlatform == TargetPlatform.android ||
              defaultTargetPlatform == TargetPlatform.iOS)) {
        const androidInit = AndroidInitializationSettings('@mipmap/ic_launcher');
        const iosInit = DarwinInitializationSettings(
          requestAlertPermission: false,
          requestBadgePermission: false,
          requestSoundPermission: false,
          defaultPresentAlert: true,
          defaultPresentSound: true,
          defaultPresentBadge: true,
        );
        await _localNotifications.initialize(
          settings: const InitializationSettings(
            android: androidInit,
            iOS: iosInit,
          ),
          onDidReceiveNotificationResponse: (response) {
            final msg = _parseLocalNotificationPayload(response.payload);
            if (msg != null) {
              _onMessageOpenedAppController.add(msg);
            }
          },
        );

        final details = await _localNotifications.getNotificationAppLaunchDetails();
        if (details != null && details.didNotificationLaunchApp) {
          _initialLocalNotificationMessage = _parseLocalNotificationPayload(
            details.notificationResponse?.payload,
          );
        }

        if (defaultTargetPlatform == TargetPlatform.android) {
          await _localNotifications
              .resolvePlatformSpecificImplementation<
                  AndroidFlutterLocalNotificationsPlugin>()
              ?.createNotificationChannel(vcloudHighImportanceChannel);
        }

        try {
          await _localNotifications.cancel(id: 8001);
          await _localNotifications.cancel(id: 8002);
        } catch (_) {}
      }
      _initialized = true;
      return true;
    } catch (e) {
      debugPrint('Firebase push init error: $e');
      return false;
    }
  }

  RemoteMessage? _parseLocalNotificationPayload(String? payload) {
    if (payload == null || payload.isEmpty) return null;
    if (payload.startsWith('{')) {
      try {
        final dynamic decoded = jsonDecode(payload);
        if (decoded is Map<String, dynamic>) {
          return RemoteMessage(data: decoded);
        }
      } catch (e) {
        debugPrint('Local notification payload parse error: $e');
      }
    } else if (payload == 'checkin' || payload == 'checkout') {
      return RemoteMessage(
        data: {'event_type': 'attendance', 'action': payload},
      );
    }
    return null;
  }

  Future<String?> _currentTokenIfAvailable() async {
    if (!await _ensureInitialized()) return null;
    return _messaging!.getToken(
      vapidKey: kIsWeb ? Env.firebaseVapidKey : null,
    );
  }

  Future<String> _installationId() async {
    final existing = await _storage.read(key: _installationIdKey);
    if (existing != null && existing.isNotEmpty) return existing;
    final generated = const Uuid().v4();
    await _storage.write(key: _installationIdKey, value: generated);
    return generated;
  }

  static String get _platformName {
    if (kIsWeb) return 'web';
    return switch (defaultTargetPlatform) {
      TargetPlatform.android => 'android',
      TargetPlatform.iOS => 'ios',
      TargetPlatform.macOS => 'macos',
      TargetPlatform.windows => 'windows',
      TargetPlatform.linux => 'linux',
      TargetPlatform.fuchsia => 'fuchsia',
    };
  }

  static String get _deviceName {
    if (kIsWeb) return 'Web Browser';
    return switch (defaultTargetPlatform) {
      TargetPlatform.android => 'Android device',
      TargetPlatform.iOS => 'iPhone',
      TargetPlatform.macOS => 'macOS device',
      TargetPlatform.windows => 'Windows device',
      TargetPlatform.linux => 'Linux device',
      TargetPlatform.fuchsia => 'Fuchsia device',
    };
  }
}
