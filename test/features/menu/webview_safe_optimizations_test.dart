import 'package:flutter_test/flutter_test.dart';
import 'package:vcloud/features/menu/presentation/odoo_webview_screen.dart';

void main() {
  group('WebView Safe Optimizations (Batch 1)', () {
    test('01_isOdooAuthBridgeUrl recognizes both canonical and /vmobile alias', () {
      expect(
        isOdooAuthBridgeUrl('https://vuahethong.net/api/v1/mobile/web/auth?handoff=abc'),
        isTrue,
      );
      expect(
        isOdooAuthBridgeUrl('http://192.168.1.100:1910/vmobile/web/auth?handoff=abc'),
        isTrue,
      );
      expect(
        isOdooAuthBridgeUrl('https://vuahethong.net/VMOBILE/WEB/AUTH?token=xyz'),
        isTrue,
      );
      expect(isOdooAuthBridgeUrl('https://vuahethong.net/odoo/discuss'), isFalse);
      expect(isOdooAuthBridgeUrl(''), isFalse);
    });

    test('02_isOdooLoginRedirectUrl excludes /vmobile/web/auth alias', () {
      expect(
        isOdooLoginRedirectUrl('http://192.168.1.100:1910/vmobile/web/auth?handoff=abc'),
        isFalse,
      );
      expect(
        isOdooLoginRedirectUrl('http://192.168.1.100:1910/api/v1/mobile/web/auth?handoff=abc'),
        isFalse,
      );
      expect(
        isOdooLoginRedirectUrl('http://192.168.1.100:1910/web/login?db=vuahethong_1212'),
        isTrue,
      );
      expect(
        isOdooLoginRedirectUrl('http://192.168.1.100:1910/web/database/selector'),
        isTrue,
      );
    });

    test('03_isOdooTechnicalRedirectForPop detects /vmobile/web/auth alias', () {
      expect(
        isOdooTechnicalRedirectForPop('http://192.168.1.100:1910/vmobile/web/auth?handoff=abc'),
        isTrue,
      );
      expect(
        isOdooTechnicalRedirectForPop('http://192.168.1.100:1910/api/v1/mobile/web/auth?handoff=abc'),
        isTrue,
      );
      expect(
        isOdooTechnicalRedirectForPop('http://192.168.1.100:1910/odoo/project.task/42'),
        isFalse,
      );
    });

    test('04_isMainOdooClientUrl excludes /vmobile/web/auth alias', () {
      expect(
        isMainOdooClientUrl(
          'http://192.168.1.100:1910/vmobile/web/auth?handoff=abc',
          baseUrl: 'http://192.168.1.100:1910',
        ),
        isFalse,
      );
      expect(
        isMainOdooClientUrl(
          'http://192.168.1.100:1910/odoo/discuss',
          baseUrl: 'http://192.168.1.100:1910',
        ),
        isTrue,
      );
    });

    test('05_standalone controller never clears shared cookie store', () {
      final authUri = Uri.parse('http://192.168.1.100:1910/api/v1/mobile/web/auth?token=abc');
      final webUri = Uri.parse('http://192.168.1.100:1910/odoo');

      expect(
        shouldClearCookiesOnControllerInit(
          bindToPoolCallbacks: false,
          targetUri: authUri,
          isSsoAuthenticated: false,
        ),
        isFalse,
      );
      expect(
        shouldClearCookiesOnControllerInit(
          bindToPoolCallbacks: false,
          targetUri: webUri,
          isSsoAuthenticated: true,
        ),
        isFalse,
      );
    });

    test('06_pool controller clears cookies only for auth bridge or unauthenticated SSO', () {
      final authUri = Uri.parse('http://192.168.1.100:1910/api/v1/mobile/web/auth?token=abc');
      final aliasAuthUri = Uri.parse('http://192.168.1.100:1910/vmobile/web/auth?handoff=abc');
      final webUri = Uri.parse('http://192.168.1.100:1910/odoo');

      expect(
        shouldClearCookiesOnControllerInit(
          bindToPoolCallbacks: true,
          targetUri: authUri,
          isSsoAuthenticated: true,
        ),
        isTrue,
      );
      expect(
        shouldClearCookiesOnControllerInit(
          bindToPoolCallbacks: true,
          targetUri: aliasAuthUri,
          isSsoAuthenticated: true,
        ),
        isTrue,
      );
      expect(
        shouldClearCookiesOnControllerInit(
          bindToPoolCallbacks: true,
          targetUri: webUri,
          isSsoAuthenticated: false,
        ),
        isTrue,
      );
      expect(
        shouldClearCookiesOnControllerInit(
          bindToPoolCallbacks: true,
          targetUri: webUri,
          isSsoAuthenticated: true,
        ),
        isFalse,
      );
    });

    test('07_isStrictSameOdooOrigin normalizes default ports 80 and 443', () {
      expect(
        isStrictSameOdooOrigin(
          Uri.parse('https://vuahethong.net:443/odoo'),
          'https://vuahethong.net',
        ),
        isTrue,
      );
      expect(
        isStrictSameOdooOrigin(
          Uri.parse('http://example.com:80/web'),
          'http://example.com',
        ),
        isTrue,
      );
      expect(
        isStrictSameOdooOrigin(
          Uri.parse('http://192.168.1.100:1912/websocket'),
          'http://192.168.1.100:1910',
        ),
        isFalse,
      );
      expect(
        isStrictSameOdooOrigin(
          Uri.parse('https://vuahethong.net/odoo'),
          'http://vuahethong.net',
        ),
        isFalse,
      );
      expect(
        isStrictSameOdooOrigin(
          Uri.parse('ftp://vuahethong.net/odoo'),
          'https://vuahethong.net',
        ),
        isFalse,
      );
    });

    test('08_buildOdooNativeOptimizationCss removes ineffective font-display rule on wildcard', () {
      expect(buildOdooNativeOptimizationCss(isDark: false), isNot(contains('font-display')));
      expect(buildOdooNativeOptimizationCss(isDark: true), isNot(contains('font-display')));
    });

    test('09_getMinifiedOdooNativeOptimizationCss strips CSS comments and stays valid', () {
      final minLight = getMinifiedOdooNativeOptimizationCss(isDark: false);
      final minDark = getMinifiedOdooNativeOptimizationCss(isDark: true);

      expect(minLight, isNot(contains('/*')));
      expect(minLight, isNot(contains('*/')));
      expect(minDark, isNot(contains('/*')));
      expect(minDark, isNot(contains('*/')));
      expect(minLight, contains('body::before'));
      expect(minDark, contains('--body-bg: #0F1729 !important;'));
      expect(minLight.startsWith(' '), isFalse);
      expect(minLight.endsWith(' '), isFalse);
    });

    test('10_getMinifiedOdooNativeOptimizationCss shrinks payload versus raw CSS', () {
      final rawLight = buildOdooNativeOptimizationCss(isDark: false);
      final minLight = getMinifiedOdooNativeOptimizationCss(isDark: false);
      final rawDark = buildOdooNativeOptimizationCss(isDark: true);
      final minDark = getMinifiedOdooNativeOptimizationCss(isDark: true);

      expect(minLight.length, lessThan(rawLight.length * 0.75));
      expect(minDark.length, lessThan(rawDark.length * 0.85));
    });

    test('11_extractUrlOriginKey normalizes scheme, host, and default ports', () {
      expect(
        extractUrlOriginKey('https://VuaHeThong.net/odoo/discuss'),
        equals('https://vuahethong.net:443'),
      );
      expect(
        extractUrlOriginKey('http://192.168.1.100:1910/web/login'),
        equals('http://192.168.1.100:1910'),
      );
      expect(
        extractUrlOriginKey('http://example.com:80/web'),
        equals('http://example.com:80'),
      );
      expect(extractUrlOriginKey('about:blank'), isNull);
      expect(extractUrlOriginKey('javascript:void(0)'), isNull);
    });

    test('12_serverCssErrorOrigins tracks persistent server CSS failures per origin', () {
      OdooWebViewScreen.resetServerCssErrorOrigins();
      const lanOrigin = 'http://192.168.1.100:1910';
      const prodOrigin = 'https://vuahethong.net:443';

      expect(OdooWebViewScreen.isServerCssErrorOrigin(lanOrigin), isFalse);
      OdooWebViewScreen.markServerCssErrorOrigin(lanOrigin);
      expect(OdooWebViewScreen.isServerCssErrorOrigin(lanOrigin), isTrue);
      expect(OdooWebViewScreen.isServerCssErrorOrigin(prodOrigin), isFalse);

      OdooWebViewScreen.clearServerCssErrorOrigin(lanOrigin);
      expect(OdooWebViewScreen.isServerCssErrorOrigin(lanOrigin), isFalse);
    });
  });
}
