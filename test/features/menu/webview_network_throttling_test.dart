import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_flutter/lucide_flutter.dart';
import 'package:vcloud/core/api/auth_user.dart';
import 'package:vcloud/core/api/odoo_api_client.dart';
import 'package:vcloud/core/api/odoo_session.dart';
import 'package:vcloud/features/auth/application/auth_controller.dart';
import 'package:vcloud/features/menu/presentation/odoo_webview_screen.dart';
import 'package:webview_flutter_platform_interface/webview_flutter_platform_interface.dart';

class _MockAuthController extends AuthController {
  _MockAuthController(this._user);
  final AuthUser? _user;

  @override
  Future<AuthUser?> build() async => _user;
}

class _FakePlatformWebViewController extends PlatformWebViewController {
  _FakePlatformWebViewController(super.params) : super.implementation();

  @override
  Future<void> setJavaScriptMode(JavaScriptMode javaScriptMode) async {}

  @override
  Future<void> setBackgroundColor(Color color) async {}

  @override
  Future<void> setPlatformNavigationDelegate(PlatformNavigationDelegate handler) async {}

  @override
  Future<void> loadRequest(LoadRequestParams params) async {}

  @override
  Future<void> reload() async {}

  @override
  Future<String?> currentUrl() async => 'http://192.168.1.100:8069/web';
}

class _FakePlatformNavigationDelegate extends PlatformNavigationDelegate {
  _FakePlatformNavigationDelegate(super.params) : super.implementation();

  @override
  Future<void> setOnNavigationRequest(NavigationRequestCallback onNavigationRequest) async {}

  @override
  Future<void> setOnPageStarted(PageEventCallback onPageStarted) async {}

  @override
  Future<void> setOnPageFinished(PageEventCallback onPageFinished) async {}

  @override
  Future<void> setOnProgress(ProgressCallback onProgress) async {}

  @override
  Future<void> setOnWebResourceError(WebResourceErrorCallback onWebResourceError) async {}

  @override
  Future<void> setOnUrlChange(UrlChangeCallback onUrlChange) async {}
}

class _FakePlatformWebViewWidget extends PlatformWebViewWidget {
  _FakePlatformWebViewWidget(super.params) : super.implementation();

  @override
  Widget build(BuildContext context) => const SizedBox(key: ValueKey('fake_webview'));
}

class _FakePlatformWebViewCookieManager extends PlatformWebViewCookieManager {
  _FakePlatformWebViewCookieManager(super.params) : super.implementation();

  @override
  Future<bool> clearCookies() async => true;

  @override
  Future<void> setCookie(WebViewCookie cookie) async {}
}

class _FakeWebViewPlatform extends WebViewPlatform {
  @override
  PlatformWebViewController createPlatformWebViewController(
    PlatformWebViewControllerCreationParams params,
  ) {
    return _FakePlatformWebViewController(params);
  }

  @override
  PlatformNavigationDelegate createPlatformNavigationDelegate(
    PlatformNavigationDelegateCreationParams params,
  ) {
    return _FakePlatformNavigationDelegate(params);
  }

  @override
  PlatformWebViewWidget createPlatformWebViewWidget(
    PlatformWebViewWidgetCreationParams params,
  ) {
    return _FakePlatformWebViewWidget(params);
  }

  @override
  PlatformWebViewCookieManager createPlatformCookieManager(
    PlatformWebViewCookieManagerCreationParams params,
  ) {
    return _FakePlatformWebViewCookieManager(params);
  }
}

void main() {
  group('WebView Network Throttling & Smart Prewarm Guard Tests', () {
    final testSession = OdooSession(
      accessToken: 'test_token_network',
      sessionId: 'sess_12345',
      uid: 2,
      db: 'vcloud_test',
      login: 'admin',
      expiresAt: DateTime.now().add(const Duration(days: 1)),
      baseUrl: 'http://192.168.1.100:8069',
    );

    const mockUser = AuthUser(
      id: '2',
      email: 'admin@vcloud.com',
    );

    setUpAll(() {
      WebViewPlatform.instance = _FakeWebViewPlatform();
    });

    setUp(() async {
      await odooApiClient.setSession(testSession);
      OdooWebViewScreen.networkTypeOverrideForTesting = null;
      OdooWebViewScreen.resetSso();
    });

    tearDown(() {
      OdooWebViewScreen.networkTypeOverrideForTesting = null;
      OdooWebViewScreen.resetSso();
    });

    test('1. detectCurrentNetworkType respects override for all network types', () async {
      OdooWebViewScreen.networkTypeOverrideForTesting = WebViewNetworkType.wifi;
      expect(await OdooWebViewScreen.detectCurrentNetworkType(), equals(WebViewNetworkType.wifi));

      OdooWebViewScreen.networkTypeOverrideForTesting = WebViewNetworkType.cellular;
      expect(await OdooWebViewScreen.detectCurrentNetworkType(), equals(WebViewNetworkType.cellular));

      OdooWebViewScreen.networkTypeOverrideForTesting = WebViewNetworkType.ethernet;
      expect(await OdooWebViewScreen.detectCurrentNetworkType(), equals(WebViewNetworkType.ethernet));

      OdooWebViewScreen.networkTypeOverrideForTesting = WebViewNetworkType.unknown;
      expect(await OdooWebViewScreen.detectCurrentNetworkType(), equals(WebViewNetworkType.unknown));
    });

    test('2. shouldPrewarmOnNetwork allows Wi-Fi/Ethernet and delays Cellular/Unknown', () {
      expect(OdooWebViewScreen.shouldPrewarmOnNetwork(WebViewNetworkType.wifi), isTrue);
      expect(OdooWebViewScreen.shouldPrewarmOnNetwork(WebViewNetworkType.ethernet), isTrue);
      expect(OdooWebViewScreen.shouldPrewarmOnNetwork(WebViewNetworkType.cellular), isFalse);
      expect(OdooWebViewScreen.shouldPrewarmOnNetwork(WebViewNetworkType.unknown), isFalse);
    });

    test('3. Smart Prewarm Guard delays prewarm on Cellular network when force=false', () async {
      OdooWebViewScreen.networkTypeOverrideForTesting = WebViewNetworkType.cellular;

      // Khi mạng di động (Cellular) và force=false -> Phải dừng ngay trước khi nạp webview
      await OdooWebViewScreen.prewarm(force: false);
      expect(OdooWebViewScreen.hasSsoAuthenticated, isFalse);
    });

    test('4. Smart Prewarm Guard allows prewarm on Wi-Fi network', () async {
      OdooWebViewScreen.networkTypeOverrideForTesting = WebViewNetworkType.wifi;

      // Không ném biệt lệ khi gọi prewarm trên Wi-Fi
      await expectLater(OdooWebViewScreen.prewarm(force: false), completes);
    });

    test('5. Smart Prewarm Guard allows prewarm on Cellular when force=true', () async {
      OdooWebViewScreen.networkTypeOverrideForTesting = WebViewNetworkType.cellular;

      // Khi chỉ định force=true -> Cho phép prewarm bất chấp mạng di động
      await expectLater(OdooWebViewScreen.prewarm(force: true), completes);
    });

    testWidgets('6. Weak network banner appears after 8s and can be dismissed', (tester) async {
      final router = GoRouter(
        initialLocation: '/webview',
        routes: [
          GoRoute(
            path: '/webview',
            builder: (context, state) => const OdooWebViewScreen(
              url: '/web#action=100',
              title: 'Thử nghiệm Mạng Yếu',
            ),
          ),
        ],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authControllerProvider.overrideWith(() => _MockAuthController(mockUser)),
          ],
          child: MaterialApp.router(
            routerConfig: router,
          ),
        ),
      );

      // Ban đầu đang loading nhưng chưa đạt 8s -> chưa có banner
      expect(find.text('Mạng yếu, đang tải dữ liệu hệ thống...'), findsNothing);
      expect(find.byIcon(LucideIcons.signalLow), findsNothing);

      // Tiến thời gian qua 8 giây (ngưỡng phát hiện mạng yếu)
      await tester.pump(const Duration(seconds: 8));

      // Banner cảnh báo mạng yếu xuất hiện
      expect(find.text('Mạng yếu, đang tải dữ liệu hệ thống...'), findsOneWidget);
      expect(find.textContaining('Odoo'), findsNothing);
      expect(find.byIcon(LucideIcons.signalLow), findsOneWidget);
      expect(find.text('Thử lại'), findsOneWidget);
      expect(find.text('Mở ngoài'), findsOneWidget);
      // AppBar có nút Đóng (x) khi ở gốc module, banner có nút đóng riêng (x)
      final bannerRow = find.ancestor(
        of: find.text('Mạng yếu, đang tải dữ liệu hệ thống...'),
        matching: find.byType(Row),
      );
      final bannerDismissIcon = find.descendant(
        of: bannerRow,
        matching: find.byIcon(LucideIcons.x),
      );
      expect(find.byTooltip('Đóng'), findsOneWidget);
      expect(bannerDismissIcon, findsOneWidget);

      // Bấm nút [x] để đóng banner
      await tester.tap(bannerDismissIcon);
      await tester.pump();

      // Banner đã bị đóng
      expect(find.text('Mạng yếu, đang tải dữ liệu hệ thống...'), findsNothing);
    });

    testWidgets('7. Tapping "Thử lại" on weak network banner triggers reload and resets watcher', (tester) async {
      final router = GoRouter(
        initialLocation: '/webview',
        routes: [
          GoRoute(
            path: '/webview',
            builder: (context, state) => const OdooWebViewScreen(
              url: '/web#action=150',
              title: 'Thử lại từ Banner',
            ),
          ),
        ],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authControllerProvider.overrideWith(() => _MockAuthController(mockUser)),
          ],
          child: MaterialApp.router(
            routerConfig: router,
          ),
        ),
      );

      // Chờ 8 giây cho banner xuất hiện
      await tester.pump(const Duration(seconds: 8));
      expect(find.text('Thử lại'), findsOneWidget);

      // Bấm nút "Thử lại"
      await tester.tap(find.text('Thử lại'));
      await tester.pump();

      // Sau khi bấm "Thử lại", watcher khởi động lại nên banner tạm thời ẩn
      expect(find.text('Mạng yếu, đang tải dữ liệu hệ thống...'), findsNothing);

      // Chờ tiếp 8s -> banner lại xuất hiện để người dùng luôn có quyền kiểm soát
      await tester.pump(const Duration(seconds: 8));
      expect(find.text('Mạng yếu, đang tải dữ liệu hệ thống...'), findsOneWidget);
    });

    testWidgets('8. Hard timeout after 20s displays friendly error and retry button', (tester) async {
      final router = GoRouter(
        initialLocation: '/webview',
        routes: [
          GoRoute(
            path: '/webview',
            builder: (context, state) => const OdooWebViewScreen(
              url: '/web#action=200',
              title: 'Thử nghiệm Timeout 20s',
            ),
          ),
        ],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authControllerProvider.overrideWith(() => _MockAuthController(mockUser)),
          ],
          child: MaterialApp.router(
            routerConfig: router,
          ),
        ),
      );

      // Tiến thời gian qua 20 giây (ngưỡng hard timeout)
      await tester.pump(OdooWebViewScreen.maxLoadTimeoutDuration);

      // Kiểm tra màn hình lỗi thân thiện xuất hiện
      expect(find.text('Không thể kết nối đến máy chủ'), findsOneWidget);
      expect(
        find.textContaining('Kết nối mạng quá chậm hoặc bị gián đoạn (Quá thời gian chờ 20 giây)'),
        findsOneWidget,
      );
      expect(find.byIcon(LucideIcons.wifiOff), findsOneWidget);
      expect(find.widgetWithText(ElevatedButton, 'Thử lại'), findsOneWidget);
    });

    test('9. sanitizeUrlForLog redacts both token and session_id', () {
      const raw =
          'http://192.168.1.100:8069/api/v1/mobile/web/auth?token=secret_jwt&session_id=secret_sid&db=vcloud_test';
      final sanitized = sanitizeUrlForLog(raw);
      expect(sanitized.contains('secret_jwt'), isFalse);
      expect(sanitized.contains('secret_sid'), isFalse);
      expect(sanitized.contains('REDACTED'), isTrue);
      expect(sanitized.contains('token='), isTrue);
      expect(sanitized.contains('session_id='), isTrue);
    });

    test('10. buildAuthHeadersForUrl enforces strict origin (scheme, host, port)', () {
      final sameOriginHeaders = OdooWebViewScreen.buildAuthHeadersForUrl(
        testSession,
        targetUri: Uri.parse('http://192.168.1.100:8069/web?db=vcloud_test'),
        includeCookie: true,
      );
      expect(sameOriginHeaders['Authorization'], equals('Bearer test_token_network'));
      expect(sameOriginHeaders['Cookie'], equals('session_id=sess_12345'));

      // Khác host
      final diffHost = OdooWebViewScreen.buildAuthHeadersForUrl(
        testSession,
        targetUri: Uri.parse('https://evil.example.com/steal'),
        includeCookie: true,
      );
      expect(diffHost, isEmpty);

      // Cùng host nhưng khác scheme (https vs http)
      final diffScheme = OdooWebViewScreen.buildAuthHeadersForUrl(
        testSession,
        targetUri: Uri.parse('https://192.168.1.100:8069/web'),
        includeCookie: true,
      );
      expect(diffScheme, isEmpty);

      // Cùng host & scheme nhưng khác port (:8070 vs :8069)
      final diffPort = OdooWebViewScreen.buildAuthHeadersForUrl(
        testSession,
        targetUri: Uri.parse('http://192.168.1.100:8070/web'),
        includeCookie: true,
      );
      expect(diffPort, isEmpty);
    });

    testWidgets('11. Disposing OdooWebViewScreen mid-load releases timers and lease cleanly', (tester) async {
      final router = GoRouter(
        initialLocation: '/webview',
        routes: [
          GoRoute(
            path: '/webview',
            builder: (context, state) => const OdooWebViewScreen(
              url: '/web#action=300',
              title: 'Dispose Test',
            ),
          ),
        ],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authControllerProvider.overrideWith(() => _MockAuthController(mockUser)),
          ],
          child: MaterialApp.router(
            routerConfig: router,
          ),
        ),
      );

      // Unmount ngay trong lúc đang load
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 25));
      // Không ném lỗi setState sau dispose hoặc pending timer
    });
  });
}
