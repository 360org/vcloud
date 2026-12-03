import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:vcloud/core/api/auth_user.dart';
import 'package:vcloud/core/api/odoo_api_client.dart';
import 'package:vcloud/core/api/odoo_session.dart';
import 'package:vcloud/core/api/odoo_session_store.dart';
import 'package:vcloud/features/auth/application/auth_controller.dart';
import 'package:vcloud/features/chat_v2/application/chat_v2_channels_controller.dart';
import 'package:vcloud/features/chat_v2/application/chat_v2_inbox_controller.dart';
import 'package:vcloud/features/chat_v2/data/chat_v2_repository.dart';
import 'package:vcloud/features/chat_v2/data/models/chat_v2_channel.dart';
import 'package:vcloud/features/chat_v2/presentation/screens/chat_v2_list_screen.dart';

class _FakeAuthController extends AuthController {
  @override
  Future<AuthUser?> build() async => const AuthUser(
        id: '2',
        email: 'tan@360.org.vn',
        userMetadata: {
          'name': 'Chau, Le Ba',
          'partner_id': 3,
          'has_v_mobile': true,
          'db': 'vcloud_test_v19',
        },
      );
}

class _MemorySessionStore implements OdooSessionStore {
  OdooSession? _session = OdooSession(
    accessToken: 'test-jwt-token',
    uid: 2,
    partnerId: 3,
    db: 'vcloud_test_v19',
    login: 'admin',
    expiresAt: DateTime.utc(2099, 1, 1),
    baseUrl: 'https://vuahethong.net',
  );

  @override
  Future<void> clear() async => _session = null;

  @override
  Future<OdooSession?> read() async => _session;

  @override
  Future<void> write(OdooSession session) async => _session = session;
}

class _FakeInboxController extends ChatV2InboxController {
  @override
  ChatV2InboxState build() => const ChatV2InboxState();
}

class _TestUnreadChannelsNotifier extends ChatV2ChannelsNotifier {
  _TestUnreadChannelsNotifier(this._initialChannels, this._mockMeta);

  final List<ChatV2Channel> _initialChannels;
  final ChatV2ChannelsMeta _mockMeta;

  @override
  ChatV2ChannelsMeta? get channelsMeta => _mockMeta;

  @override
  Future<List<ChatV2Channel>> build() async {
    ChatV2ChannelLocalCache.set(_initialChannels, fromServerFullList: true);
    return _initialChannels;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async => initializeDateFormatting('vi'));

  group('Chat V2 Unread Sync & Server Unread Tab Tests', () {
    setUp(() {
      ChatV2ChannelLocalCache.clear();
    });

    tearDown(() {
      ChatV2ChannelLocalCache.clear();
    });

    test('chatV2TotalUnreadProvider syncs with server meta unreadChannelsCount and tracks local read delta', () async {
      int serverUnreadMeta = 603;
      final recordedFilters = <String?>[];

      final mockHttp = MockClient((request) async {
        final filter = request.url.queryParameters['filter'];
        recordedFilters.add(filter);

        if (filter == 'unread') {
          return http.Response(
            jsonEncode([
              {
                'id': 501,
                'name': 'Khách Hàng Chưa Đọc #501',
                'channel_type': 'zalo_oa',
                'is_group': false,
                'is_zalo_oa': true,
                'unread_count': 2,
                'last_message': 'Hỗ trợ giúp chị nhé',
                'last_message_date': '2026-12-01 08:00:00',
                'last_message_author_id': 999,
              },
            ]),
            200,
            headers: {'content-type': 'application/json'},
          );
        }

        return http.Response(
          jsonEncode({
            'channels': [
              {
                'id': 101,
                'name': 'Kênh Đã Đọc #101',
                'channel_type': 'chat',
                'is_group': false,
                'unread_count': 0,
                'last_message': 'OK anh nhé',
                'last_message_date': '2026-12-03 06:00:00',
                'last_message_author_id': 888,
              },
            ],
            'meta': {
              'total_count': 1266,
              'unread_channels_count': serverUnreadMeta,
              'category_counts': {'chat': 30, 'zalo_oa': 1200},
              'max_message_id': 900001,
            },
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      });

      final client = OdooApiClient(
        baseUrl: 'https://vuahethong.net',
        httpClient: mockHttp,
        sessionStore: _MemorySessionStore(),
      );
      await client.restoreSession();
      final repo = ChatV2Repository(client);

      final container = ProviderContainer(
        overrides: [
          authControllerProvider.overrideWith(_FakeAuthController.new),
          chatV2RepositoryProvider.overrideWithValue(repo),
        ],
      );
      addTearDown(container.dispose);

      await container.read(authControllerProvider.future);
      await container.read(chatV2ChannelsProvider.future);

      // RAM chỉ có 1 kênh đã đọc, nhưng Home/Chat tổng chưa đọc vẫn phải là 603 theo meta server
      expect(container.read(chatV2TotalUnreadProvider), 603);

      // Tải danh sách chưa đọc từ server
      final notifier = container.read(chatV2ChannelsProvider.notifier);
      await notifier.fetchUnreadChannels();
      expect(recordedFilters, contains('unread'));
      expect(ChatV2ChannelLocalCache.cached.any((c) => c.id == '501'), isTrue);

      // Đọc kênh chưa đọc #501 -> giảm chính xác 603 -> 602
      ChatV2ChannelLocalCache.markChannelAsRead('501');
      expect(container.read(chatV2TotalUnreadProvider), 602);

      // Đọc lại kênh đã đọc #101 -> không trừ tiếp, vẫn là 602
      ChatV2ChannelLocalCache.markChannelAsRead('101');
      expect(container.read(chatV2TotalUnreadProvider), 602);

      // Refresh từ server -> reset delta, khớp lại đúng meta mới từ server
      serverUnreadMeta = 602;
      await notifier.refresh();
      expect(ChatV2ChannelLocalCache.unreadDeltaSinceMeta, 0);
      expect(container.read(chatV2TotalUnreadProvider), 602);
    });

    testWidgets('Tapping Chưa đọc chip calls fetchUnreadChannels and renders unread channel instead of empty state', (tester) async {
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final requestedFilters = <String?>[];
      final mockHttp = MockClient((request) async {
        final filter = request.url.queryParameters['filter'];
        requestedFilters.add(filter);

        if (filter == 'unread') {
          return http.Response(
            jsonEncode([
              {
                'id': 502,
                'name': 'Chị Minh Thư (Zalo OA)',
                'channel_type': 'zalo_oa',
                'is_group': false,
                'is_zalo_oa': true,
                'unread_count': 3,
                'last_message': 'Em kiểm tra đơn này giúp chị với ạ',
                'last_message_date': '2026-12-01 09:15:00',
                'last_message_author_id': 777,
              },
            ]),
            200,
            headers: {'content-type': 'application/json'},
          );
        }

        return http.Response(
          jsonEncode({
            'channels': [
              {
                'id': 102,
                'name': 'Kênh Đã Đọc #102',
                'channel_type': 'chat',
                'is_group': false,
                'unread_count': 0,
                'last_message': 'Đã xong rồi anh',
                'last_message_date': '2026-12-03 07:00:00',
                'last_message_author_id': 666,
              },
            ],
            'meta': {
              'total_count': 1266,
              'unread_channels_count': 603,
              'category_counts': {'chat': 30, 'zalo_oa': 1200},
            },
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      });

      final client = OdooApiClient(
        baseUrl: 'https://vuahethong.net',
        httpClient: mockHttp,
        sessionStore: _MemorySessionStore(),
      );
      await client.restoreSession();
      final repo = ChatV2Repository(client);

      final readChannel = ChatV2Channel(
        id: '102',
        name: 'Kênh Đã Đọc #102',
        channelType: 'chat',
        isGroup: false,
        unreadCount: 0,
        lastMessage: 'Đã xong rồi anh',
        lastMessageDate: DateTime.utc(2026, 12, 3, 7, 0),
        lastMessageAuthorId: '666',
      );
      const serverMeta = ChatV2ChannelsMeta(
        totalCount: 1266,
        unreadChannelsCount: 603,
        categoryCounts: {'chat': 30, 'zalo_oa': 1200},
      );

      final router = GoRouter(
        initialLocation: '/chat',
        routes: [
          GoRoute(
            path: '/chat',
            builder: (_, _) => const ChatV2ListScreen(),
          ),
        ],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authControllerProvider.overrideWith(_FakeAuthController.new),
            chatV2RepositoryProvider.overrideWithValue(repo),
            chatV2ChannelsProvider.overrideWith(
              () => _TestUnreadChannelsNotifier([readChannel], serverMeta),
            ),
            chatV2SyncStatusProvider.overrideWith((ref) => ChatV2SyncStatus.synced),
            chatV2InboxControllerProvider.overrideWith(_FakeInboxController.new),
          ],
          child: MaterialApp.router(
            theme: ThemeData(splashFactory: NoSplash.splashFactory),
            routerConfig: router,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Ban đầu hiển thị chip Chưa đọc + số 603 đồng bộ từ serverMeta và 99+ ở tab chính & bottom bar
      expect(find.text('Chưa đọc'), findsOneWidget);
      expect(find.text('603'), findsOneWidget);
      expect(find.text('99+'), findsNWidgets(2));

      // Bấm chip Chưa đọc -> tự động gọi API filter=unread và hiển thị kênh #502
      await tester.tap(find.text('Chưa đọc'));
      await tester.pumpAndSettle();

      expect(requestedFilters, contains('unread'));
      expect(find.text('Chị Minh Thư (Zalo OA)'), findsOneWidget);
      expect(find.text('Không có tin nhắn chưa đọc'), findsNothing);
    });

    testWidgets('Opening ChatV2ListScreen(initialFilter: unread) auto-fetches filter=unread from Home shortcut', (tester) async {
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final requestedFilters = <String?>[];
      final mockHttp = MockClient((request) async {
        final filter = request.url.queryParameters['filter'];
        requestedFilters.add(filter);
        return http.Response(
          jsonEncode([
            {
              'id': 503,
              'name': 'Khách Từ Home #503',
              'channel_type': 'zalo_oa',
              'is_group': false,
              'is_zalo_oa': true,
              'unread_count': 1,
              'last_message': 'Chưa đọc mở từ Home',
              'last_message_date': '2026-12-01 10:00:00',
              'last_message_author_id': 778,
            },
          ]),
          200,
          headers: {'content-type': 'application/json'},
        );
      });

      final client = OdooApiClient(
        baseUrl: 'https://vuahethong.net',
        httpClient: mockHttp,
        sessionStore: _MemorySessionStore(),
      );
      await client.restoreSession();
      final repo = ChatV2Repository(client);

      final readChannel = ChatV2Channel(
        id: '103',
        name: 'Kênh Đã Đọc #103',
        channelType: 'chat',
        isGroup: false,
        unreadCount: 0,
        lastMessage: 'Đã đọc',
        lastMessageDate: DateTime.utc(2026, 12, 3, 7, 0),
        lastMessageAuthorId: '666',
      );
      const serverMeta = ChatV2ChannelsMeta(
        totalCount: 1266,
        unreadChannelsCount: 603,
        categoryCounts: {'chat': 30, 'zalo_oa': 1200},
      );

      final router = GoRouter(
        initialLocation: '/chat',
        routes: [
          GoRoute(
            path: '/chat',
            builder: (_, _) => const ChatV2ListScreen(initialFilter: 'unread'),
          ),
        ],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authControllerProvider.overrideWith(_FakeAuthController.new),
            chatV2RepositoryProvider.overrideWithValue(repo),
            chatV2ChannelsProvider.overrideWith(
              () => _TestUnreadChannelsNotifier([readChannel], serverMeta),
            ),
            chatV2SyncStatusProvider.overrideWith((ref) => ChatV2SyncStatus.synced),
            chatV2InboxControllerProvider.overrideWith(_FakeInboxController.new),
          ],
          child: MaterialApp.router(
            theme: ThemeData(splashFactory: NoSplash.splashFactory),
            routerConfig: router,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(requestedFilters, contains('unread'));
      expect(find.text('Khách Từ Home #503'), findsOneWidget);
      expect(find.text('Không có tin nhắn chưa đọc'), findsNothing);
    });
  });
}
