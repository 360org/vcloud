import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_flutter/lucide_flutter.dart';
import 'package:vcloud/core/api/odoo_api_client.dart';
import 'package:vcloud/features/chat_v2/application/chat_v2_call_controller.dart';
import 'package:vcloud/features/chat_v2/application/chat_v2_channels_controller.dart';
import 'package:vcloud/features/chat_v2/application/chat_v2_messages_controller.dart';
import 'package:vcloud/features/chat_v2/data/chat_v2_call_repository.dart';
import 'package:vcloud/features/chat_v2/data/chat_v2_repository.dart';
import 'package:vcloud/features/chat_v2/data/models/chat_v2_channel.dart';
import 'package:vcloud/features/chat_v2/data/models/chat_v2_message.dart';
import 'package:vcloud/features/chat_v2/domain/models/chat_v2_call_session.dart';
import 'package:vcloud/features/chat_v2/presentation/screens/chat_v2_call_screen.dart';
import 'package:vcloud/features/chat_v2/presentation/screens/chat_v2_detail_screen.dart';
import 'package:vcloud/features/chat_v2/presentation/widgets/chat_v2_in_app_banner.dart';
import 'package:vcloud/features/chat_v2/presentation/widgets/chat_v2_input_bar.dart';

class _FakeChatV2Repository extends Fake implements ChatV2Repository {
  @override
  Future<ChatV2Channel?> getChannel(String channelId) async {
    return ChatV2Channel(
      id: channelId,
      name: 'Nhóm Kiểm Thử Pha 2',
      channelType: 'group',
      isGroup: true,
      memberCount: 2,
    );
  }

  @override
  Future<List<ChatV2Message>> getMessages(
    String channelId, {
    String? currentPartnerId,
    String? currentUserId,
    int limit = 35,
    String? beforeId,
    String? search,
  }) async {
    return const [];
  }

  @override
  Future<List<ChatV2Message>> getPinnedMessages(
    String channelId, {
    String? currentPartnerId,
    String? currentUserId,
  }) async =>
      const [];

  @override
  Future<void> markAsRead(String channelId) async {}

  @override
  Future<List<ChatV2Member>> fetchChannelMembers(String channelId) async {
    return const [
      ChatV2Member(id: '1', name: 'Nguyễn Văn A', isMe: true),
    ];
  }
}

class _FakeChannelsNotifier extends ChatV2ChannelsNotifier {
  @override
  Future<List<ChatV2Channel>> build() async => const [
        ChatV2Channel(
          id: '101',
          name: 'Nhóm Kiểm Thử Pha 2',
          channelType: 'group',
          isGroup: true,
          memberCount: 2,
        ),
      ];
}

class _FakeMessagesNotifier extends ChatV2MessagesNotifier {
  @override
  FutureOr<List<ChatV2Message>> build(String arg) async => const [];
}

class _FakeCallApiClient extends OdooApiClient {
  _FakeCallApiClient() : super(baseUrl: 'http://localhost:8069');
}

class _FakeCallController extends ChatV2CallController {
  _FakeCallController({required super.repo, ChatV2CallSession? initialSession}) {
    state = initialSession;
  }

  void updateSession(ChatV2CallSession? next) {
    state = next;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('xyz.luan/audioplayers.global'),
      (MethodCall methodCall) async => 1,
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('xyz.luan/audioplayers'),
      (MethodCall methodCall) async => 1,
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('flutter_callkit_incoming'),
      (MethodCall methodCall) async => null,
    );
  });

  group('Chat V2 UI Polish Phase 2 Tests', () {
    testWidgets(
      '1. ChatV2DetailScreen hiển thị Offline / Đang đồng bộ banner và ẩn khi synced',
      (tester) async {
        final container = ProviderContainer(
          overrides: [
            chatV2RepositoryProvider.overrideWithValue(_FakeChatV2Repository()),
            chatV2ChannelsProvider.overrideWith(() => _FakeChannelsNotifier()),
            chatV2MessagesProvider.overrideWith(() => _FakeMessagesNotifier()),
            chatV2SyncStatusProvider.overrideWith((ref) => ChatV2SyncStatus.offline),
          ],
        );
        addTearDown(container.dispose);

        final router = GoRouter(
          initialLocation: '/chat/101',
          routes: [
            GoRoute(
              path: '/chat/:id',
              builder: (context, state) => ChatV2DetailScreen(
                channelId: state.pathParameters['id']!,
                title: 'Nhóm Kiểm Thử Pha 2',
              ),
            ),
          ],
        );
        addTearDown(router.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp.router(
              theme: ThemeData(useMaterial3: false),
              routerConfig: router,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Đang ngoại tuyến — Chạm để thử lại'), findsOneWidget);

        container.read(chatV2SyncStatusProvider.notifier).state =
            ChatV2SyncStatus.connecting;
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));

        expect(find.text('Đang đồng bộ...'), findsOneWidget);

        container.read(chatV2SyncStatusProvider.notifier).state =
            ChatV2SyncStatus.synced;
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));

        expect(find.text('Đang ngoại tuyến — Chạm để thử lại'), findsNothing);
        expect(find.text('Đang đồng bộ...'), findsNothing);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      },
    );

    testWidgets(
      '2. ChatV2CallScreen hủy _autoCloseTimer an toàn khi dispose trước khi hết delay',
      (tester) async {
        Animate.restartOnHotReload = false;
        final repo = ChatV2CallRepository(client: _FakeCallApiClient());
        const activeSession = ChatV2CallSession(
          id: 901,
          channelId: 101,
          callerId: 1,
          callerName: 'Anh Tân',
          receiverId: 2,
          receiverName: 'Bùi Tuấn Kiệt',
          state: ChatV2CallState.connected,
          isCaller: true,
        );
        final ctrl = _FakeCallController(
          repo: repo,
          initialSession: activeSession,
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              chatV2CallRepositoryProvider.overrideWithValue(repo),
              chatV2CallControllerProvider.overrideWith((ref) => ctrl),
            ],
            child: MaterialApp(
              theme: ThemeData(splashFactory: InkRipple.splashFactory),
              home: const ChatV2CallScreen(),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 50));

        // Kích hoạt _autoCloseTimer (1200ms)
        ctrl.updateSession(
          activeSession.copyWith(
            state: ChatV2CallState.ended,
            endReason: 'hangup',
          ),
        );
        await tester.pump(const Duration(milliseconds: 100));

        // Unmount ngay trước khi timer 1200ms kết thúc -> không được báo pending timer
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(seconds: 2));
      },
    );

    testWidgets(
      '3. ChatV2InputBar dispose sạch FocusNode và titleController của dialog tạo ticket',
      (tester) async {
        Future<void> noopSend(
          String text, {
          List<int>? partnerIds,
          List<Map<String, dynamic>>? mentionedPartners,
        }) async {}
        Future<void> noopSendImage({
          required Uint8List bytes,
          required String filename,
          String? filePath,
          int? fileSize,
          String? mimetype,
          String? caption,
        }) async {}
        Future<void> noopSendFile({
          required Uint8List bytes,
          required String filename,
          String? filePath,
          int? fileSize,
          String? mimetype,
          String? caption,
        }) async {}

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: ChatV2InputBar(
                isGroup: true,
                channelId: '101',
                onSend: noopSend,
                onSendImage: noopSendImage,
                onSendFile: noopSendFile,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.enterText(find.byType(TextField), 'Kiểm tra FocusNode');
        await tester.pump();

        // Mở menu đính kèm -> cuộn tới Tạo Ticket -> mở dialog -> đóng dialog
        await tester.tap(find.byIcon(LucideIcons.paperclip));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('Tạo Ticket'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Tạo Ticket'));
        await tester.pumpAndSettle();

        expect(find.text('Tạo Ticket hỗ trợ'), findsOneWidget);
        await tester.tap(find.text('Hủy'));
        await tester.pumpAndSettle();

        // Unmount hoàn toàn ChatV2InputBar -> không leak FocusNode / controller
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      },
    );

    testWidgets(
      '4. InAppNotificationBanner có nút đóng >= 44x44 và hỗ trợ vuốt lên để đóng',
      (tester) async {
        final container = ProviderContainer();
        addTearDown(container.dispose);

        container.read(inAppNotificationProvider.notifier).show(
              channelId: '101',
              title: 'Nguyễn Văn A',
              body: 'Vuốt lên để ẩn thông báo này',
            );

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const MaterialApp(
              home: Scaffold(
                body: Stack(
                  children: [InAppNotificationBanner()],
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        final closeFinder = find.byIcon(LucideIcons.x);
        expect(closeFinder, findsOneWidget);
        final closeHitSize = tester.getSize(
          find.ancestor(of: closeFinder, matching: find.byType(SizedBox)).first,
        );
        expect(closeHitSize.width, greaterThanOrEqualTo(44.0));
        expect(closeHitSize.height, greaterThanOrEqualTo(44.0));

        // Vuốt lên để đóng banner
        await tester.fling(
          find.text('Vuốt lên để ẩn thông báo này'),
          const Offset(0, -120),
          500,
        );
        await tester.pumpAndSettle();

        expect(container.read(inAppNotificationProvider), isNull);
        expect(find.text('Vuốt lên để ẩn thông báo này'), findsNothing);
      },
    );
  });
}
