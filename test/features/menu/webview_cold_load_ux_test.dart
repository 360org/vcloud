import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:vcloud/core/api/auth_user.dart';
import 'package:vcloud/core/api/odoo_api_client.dart';
import 'package:vcloud/core/api/odoo_session.dart';
import 'package:vcloud/core/theme/app_theme.dart';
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

  int loadRequestCount = 0;
  Uri? lastLoadedUri;

  @override
  Future<void> setJavaScriptMode(JavaScriptMode javaScriptMode) async {}

  @override
  Future<void> setBackgroundColor(Color color) async {}

  @override
  Future<void> setPlatformNavigationDelegate(
    PlatformNavigationDelegate handler,
  ) async {}

  @override
  Future<void> loadRequest(LoadRequestParams params) async {
    loadRequestCount++;
    lastLoadedUri = params.uri;
  }

  @override
  Future<void> reload() async {}

  @override
  Future<String?> currentUrl() async => 'http://192.168.1.100:8069/web';
}

class _FakePlatformNavigationDelegate extends PlatformNavigationDelegate {
  _FakePlatformNavigationDelegate(super.params) : super.implementation();

  @override
  Future<void> setOnNavigationRequest(
    NavigationRequestCallback onNavigationRequest,
  ) async {}

  @override
  Future<void> setOnPageStarted(PageEventCallback onPageStarted) async {}

  @override
  Future<void> setOnPageFinished(PageEventCallback onPageFinished) async {}

  @override
  Future<void> setOnProgress(ProgressCallback onProgress) async {}

  @override
  Future<void> setOnWebResourceError(
    WebResourceErrorCallback onWebResourceError,
  ) async {}

  @override
  Future<void> setOnUrlChange(UrlChangeCallback onUrlChange) async {}
}

class _FakePlatformWebViewWidget extends PlatformWebViewWidget {
  _FakePlatformWebViewWidget(super.params) : super.implementation();

  @override
  Widget build(BuildContext context) =>
      const SizedBox(key: ValueKey('fake_webview_body'));
}

class _FakePlatformWebViewCookieManager extends PlatformWebViewCookieManager {
  _FakePlatformWebViewCookieManager(super.params) : super.implementation();

  @override
  Future<bool> clearCookies() async => true;

  @override
  Future<void> setCookie(WebViewCookie cookie) async {}
}

class _FakeWebViewPlatform extends WebViewPlatform {
  final List<_FakePlatformWebViewController> createdControllers =
      <_FakePlatformWebViewController>[];

  @override
  PlatformWebViewController createPlatformWebViewController(
    PlatformWebViewControllerCreationParams params,
  ) {
    final ctrl = _FakePlatformWebViewController(params);
    createdControllers.add(ctrl);
    return ctrl;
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

Widget _buildWebViewRouterApp({
  required AuthUser user,
  String url = '/web#action=210&menu_id=105',
  String title = 'Lịch',
}) {
  final router = GoRouter(
    initialLocation: '/webview',
    routes: [
      GoRoute(
        path: '/webview',
        builder: (context, state) => OdooWebViewScreen(
          url: url,
          title: title,
        ),
      ),
    ],
  );
  return ProviderScope(
    overrides: [
      authControllerProvider.overrideWith(() => _MockAuthController(user)),
    ],
    child: MaterialApp.router(routerConfig: router),
  );
}

void main() {
  group('OdooWebViewScreen Cold-Load UX & Prewarm Race Protection', () {
    late _FakeWebViewPlatform fakePlatform;
    final testSession = OdooSession(
      accessToken: 'cold_load_jwt_token',
      sessionId: 'cold_load_sid',
      uid: 2,
      db: 'vcloud_test',
      login: 'admin',
      expiresAt: DateTime.now().add(const Duration(days: 1)),
      baseUrl: 'http://192.168.1.100:8069',
    );
    const mockUser = AuthUser(id: '2', email: 'admin@vcloud.com');

    setUpAll(() {
      fakePlatform = _FakeWebViewPlatform();
      WebViewPlatform.instance = fakePlatform;
    });

    setUp(() async {
      fakePlatform.createdControllers.clear();
      await odooApiClient.setSession(testSession);
      OdooWebViewScreen.networkTypeOverrideForTesting = WebViewNetworkType.wifi;
      OdooWebViewScreen.resetSso();
    });

    tearDown(() {
      OdooWebViewScreen.networkTypeOverrideForTesting = null;
      OdooWebViewScreen.resetSso();
    });

    testWidgets(
      '1. Keeps loading skeleton overlay visible after controller attaches (no blank white body)',
      (tester) async {
        await tester.pumpWidget(_buildWebViewRouterApp(user: mockUser));
        await tester.pump(const Duration(milliseconds: 150));

        expect(find.byKey(const ValueKey('fake_webview_body')), findsOneWidget);
        expect(find.byKey(const Key('webview_loading_overlay')), findsOneWidget);
        expect(find.text('Đang mở Lịch...'), findsOneWidget);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(seconds: 25));
      },
    );

    testWidgets(
      '2. Reveals cold-load hint after 3.5s and cleans up all timers on unmount',
      (tester) async {
        await tester.pumpWidget(_buildWebViewRouterApp(user: mockUser));
        await tester.pump(const Duration(milliseconds: 200));

        expect(
          find.text(
            'Lần đầu mở đang nạp giao diện hệ thống, các lần sau sẽ mở tức thì.',
          ),
          findsNothing,
        );

        await tester.pump(OdooWebViewScreen.coldLoadHintDuration);
        expect(
          find.text(
            'Lần đầu mở đang nạp giao diện hệ thống, các lần sau sẽ mở tức thì.',
          ),
          findsOneWidget,
        );
        expect(find.textContaining('Odoo'), findsNothing);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(seconds: 25));
      },
    );

    testWidgets(
      '3. LinearProgressIndicator uses >= 3.0px height and distinct contrast color',
      (tester) async {
        await tester.pumpWidget(_buildWebViewRouterApp(user: mockUser));
        await tester.pump(const Duration(milliseconds: 100));

        final indicatorFinder = find.byType(LinearProgressIndicator);
        expect(indicatorFinder, findsOneWidget);
        final indicator = tester.widget<LinearProgressIndicator>(indicatorFinder);
        expect(indicator.minHeight, greaterThanOrEqualTo(3.0));
        final valueColor =
            (indicator.valueColor as AlwaysStoppedAnimation<Color>).value;
        expect(valueColor, isNot(equals(AppColors.primary)));

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(seconds: 25));
      },
    );

    testWidgets(
      '4. Prewarm followed immediately by OdooWebViewScreen cancels debounce cleanly without race',
      (tester) async {
        await OdooWebViewScreen.prewarm(isDark: false);
        await tester.pumpWidget(_buildWebViewRouterApp(user: mockUser));
        await tester.pump(OdooWebViewScreen.prewarmDebounceDuration);
        await tester.pump(const Duration(milliseconds: 100));

        expect(fakePlatform.createdControllers.length, equals(1));
        expect(find.byKey(const Key('webview_loading_overlay')), findsOneWidget);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(seconds: 25));
      },
    );

    test(
      '5. Prewarm uses /api/v1/mobile/web/auth when hasSsoAuthenticated is false and direct /web when true',
      () async {
        OdooWebViewScreen.hasSsoAuthenticated = false;
        await OdooWebViewScreen.prewarm(isDark: false, immediate: true);
        expect(fakePlatform.createdControllers.length, equals(1));
        expect(
          fakePlatform.createdControllers.first.lastLoadedUri?.path,
          equals('/api/v1/mobile/web/auth'),
        );

        OdooWebViewScreen.resetSso();
        fakePlatform.createdControllers.clear();
        OdooWebViewScreen.hasSsoAuthenticated = true;
        await OdooWebViewScreen.prewarm(isDark: false, immediate: true);
        expect(fakePlatform.createdControllers.length, equals(1));
        expect(
          fakePlatform.createdControllers.first.lastLoadedUri?.path,
          equals('/web'),
        );
      },
    );

    test(
      '6. Dark mode CSS covers Odoo 19 calendar header, filter bar, sidebar and bg-view surfaces',
      () {
        final darkCss = buildOdooNativeOptimizationCss(isDark: true);
        expect(darkCss, contains('.o_calendar_container'));
        expect(darkCss, contains('.o_calendar_header'));
        expect(darkCss, contains('.o_other_calendar_panel'));
        expect(darkCss, contains('.o_calendar_sidebar_container'));
        expect(darkCss, contains('.o_appointment_scheduling_box'));
        expect(darkCss, contains('.bg-view'));
        expect(darkCss, contains('--o-view-background-color: #0F1729 !important'));
      },
    );

    test(
      '7. Visual ready fallback outlasts cold-load hint threshold to avoid mid-load white screen',
      () {
        expect(
          OdooWebViewScreen.owlVisualReadyFallbackDuration,
          greaterThan(OdooWebViewScreen.coldLoadHintDuration),
        );
      },
    );
  });
}
