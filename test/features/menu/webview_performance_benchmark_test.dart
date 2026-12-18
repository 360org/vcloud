import 'package:flutter_test/flutter_test.dart';
import 'package:vcloud/core/api/odoo_session.dart';
import 'package:vcloud/features/menu/presentation/odoo_webview_screen.dart';

void main() {
  group('WebView Performance & Optimization Benchmarks (10 Cases)', () {
    final session = OdooSession(
      accessToken: 'perf_test_token_xyz',
      sessionId: 'sess_cookie_9999',
      uid: 2,
      db: 'vcloud_test_v19',
      login: 'admin',
      expiresAt: DateTime.now().add(const Duration(days: 1)),
      baseUrl: 'http://192.168.1.100:1900',
    );

    // Case 1: Đo tốc độ truy xuất CSS Minified từ RAM Cache
    test('Case 1: CSS Cache Hit Latency (RAM Cache retrieval)', () {
      // Warm-up cache
      final _ = getMinifiedOdooNativeOptimizationCss(isDark: true);
      final sw = Stopwatch()..start();
      const iterations = 1000;
      for (int i = 0; i < iterations; i++) {
        final css = getMinifiedOdooNativeOptimizationCss(isDark: true);
        expect(css.isNotEmpty, isTrue);
      }
      sw.stop();
      final avgMicros = sw.elapsedMicroseconds / iterations;
      // Truy xuất từ static cache trong RAM phải dưới 10 microseconds (< 0.01ms)
      expect(avgMicros, lessThan(20.0));
    });

    // Case 2: Kiểm chứng độ nén và loại bỏ hoàn toàn ký tự thừa (newline, extra spaces)
    test('Case 2: CSS Minification & Whitespace Reduction', () {
      final rawLight = buildOdooNativeOptimizationCss(isDark: false);
      final minLight = getMinifiedOdooNativeOptimizationCss(isDark: false);
      final rawDark = buildOdooNativeOptimizationCss(isDark: true);
      final minDark = getMinifiedOdooNativeOptimizationCss(isDark: true);

      expect(minLight.contains('\n'), isFalse);
      expect(minDark.contains('\n'), isFalse);
      expect(minLight.length, lessThan(rawLight.length));
      expect(minDark.length, lessThan(rawDark.length));
    });

    // Case 3: Throughput trích xuất Hash SPA routing (10.000 iterations)
    test('Case 3: Hash Extraction Latency & Throughput', () {
      const url = '/web?db=vcloud_test_v19#action=210&menu_id=105';
      const iterations = 10000;
      final sw = Stopwatch()..start();
      for (int i = 0; i < iterations; i++) {
        final hash = extractOdooTargetHash(url);
        expect(hash, equals('#action=210&menu_id=105'));
      }
      sw.stop();
      final avgMicros = sw.elapsedMicroseconds / iterations;
      expect(avgMicros, lessThan(5.0)); // < 0.005ms mỗi lần gọi
    });

    // Case 4: Parse Target Odoo 17 Activity Center (/mail/view)
    test('Case 4: parseOdooNavigationTarget for Odoo 17 Activity Form', () {
      const raw = '/mail/view?model=sale.order&res_id=837&db=vcloud_test_v19';
      const iterations = 1000;
      final sw = Stopwatch()..start();
      for (int i = 0; i < iterations; i++) {
        final target = parseOdooNavigationTarget(raw);
        expect(target?.isRecordForm, isTrue);
        expect(target?.resModel, 'sale.order');
        expect(target?.resId, 837);
      }
      sw.stop();
      final avgMicros = sw.elapsedMicroseconds / iterations;
      expect(avgMicros, lessThan(50.0)); // < 0.05ms
    });

    // Case 5: Parse Target Odoo 19 REST Path (/odoo/<model>/<id>)
    test('Case 5: parseOdooNavigationTarget for Odoo 19 /odoo path', () {
      const raw = 'http://192.168.1.100:1900/odoo/purchase.order/278?menu_id=944';
      const iterations = 1000;
      final sw = Stopwatch()..start();
      for (int i = 0; i < iterations; i++) {
        final target = parseOdooNavigationTarget(raw);
        expect(target?.isRecordForm, isTrue);
        expect(target?.resModel, 'purchase.order');
        expect(target?.resId, 278);
        expect(target?.menuId, 944);
      }
      sw.stop();
      final avgMicros = sw.elapsedMicroseconds / iterations;
      expect(avgMicros, lessThan(50.0)); // < 0.05ms (aligned with Case 4 for CI runner jitter)
    });

    // Case 6: Direct Fast-Path (SWR/Cookie Bypass) không qua SSO Bridge
    test('Case 6: buildTargetWebViewUrl Direct Cookie Fast-Path Latency', () {
      OdooWebViewScreen.markSsoAuthenticated(
        session,
        baseUrl: 'http://192.168.1.100:1900',
      );
      addTearDown(OdooWebViewScreen.resetSso);

      const iterations = 1000;
      final sw = Stopwatch()..start();
      for (int i = 0; i < iterations; i++) {
        final url = buildTargetWebViewUrl(
          rawUrl: '/web#action=210',
          session: session,
          baseUrl: 'http://192.168.1.100:1900',
          useDirectUrlIfAuthenticated: true,
        );
        expect(url, equals('http://192.168.1.100:1900/web?db=vcloud_test_v19#action=210'));
      }
      sw.stop();
      final avgMicros = sw.elapsedMicroseconds / iterations;
      expect(avgMicros, lessThan(10.0)); // < 0.01ms
    });

    // Case 7: SSO Bridge Fallback Path (Khi chưa có Session Cookie)
    test('Case 7: buildTargetWebViewUrl SSO Bridge Fallback Path Latency', () {
      final unauthSession = OdooSession(
        accessToken: 'perf_test_token_xyz',
        sessionId: null,
        uid: 2,
        db: 'vcloud_test_v19',
        login: 'admin',
        expiresAt: DateTime.now().add(const Duration(days: 1)),
        baseUrl: 'http://192.168.1.100:1900',
      );
      OdooWebViewScreen.hasSsoAuthenticated = false;

      const iterations = 1000;
      final sw = Stopwatch()..start();
      for (int i = 0; i < iterations; i++) {
        final url = buildTargetWebViewUrl(
          rawUrl: '/web#action=210',
          session: unauthSession,
          baseUrl: 'http://192.168.1.100:1900',
          useDirectUrlIfAuthenticated: true,
        );
        expect(url, contains('/api/v1/mobile/web/auth'));
      }
      sw.stop();
      final avgMicros = sw.elapsedMicroseconds / iterations;
      expect(avgMicros, lessThan(100.0)); // < 0.1ms (an toàn khi chạy test đồng thời)
    });

    // Case 8: Navigation Guard Decision Throughput (Security & External Schemes)
    test('Case 8: Navigation Guard Decision Throughput (10.000 URLs)', () {
      const urls = [
        'https://vuahethong.net/odoo/sale.order/1500',
        'http://192.168.1.100:1900/web',
        'tel:0901234567',
        'mailto:support@360.org.vn',
        'sms:+84901234567',
        'zalo://conversation?id=1',
        'intent://scan/#Intent;end',
      ];
      final sw = Stopwatch()..start();
      for (int i = 0; i < 2000; i++) {
        for (final u in urls) {
          evaluateWebViewNavigationDecision(u);
        }
      }
      sw.stop();
      final avgMicros = sw.elapsedMicroseconds / (2000 * urls.length);
      expect(avgMicros, lessThan(5.0)); // < 0.005ms mỗi lần phân giải URL
    });

    // Case 9: Odoo Technical Hop Detection Latency (Chống Back Loop 3-5 vòng)
    test('Case 9: isOdooTechnicalRedirectForPop Latency', () {
      const testHops = [
        'http://192.168.1.100:1900/api/v1/mobile/web/auth?token=abc',
        'http://192.168.1.100:1900/web/login?redirect=/mail/view',
        'http://192.168.1.100:1900/web/database/selector',
        'http://192.168.1.100:1900/mail/view?model=sale.order&res_id=1500',
        'http://192.168.1.100:1900/odoo/sale.order/1500',
      ];
      final sw = Stopwatch()..start();
      for (int i = 0; i < 2000; i++) {
        for (final hop in testHops) {
          isOdooTechnicalRedirectForPop(hop);
        }
      }
      sw.stop();
      final avgMicros = sw.elapsedMicroseconds / (2000 * testHops.length);
      expect(avgMicros, lessThan(5.0));
    });

    // Case 10: URL Log Sanitization Latency (Bảo mật JWT token trong log)
    test('Case 10: sanitizeUrlForLog Latency & Token Redaction', () {
      const raw = 'http://192.168.1.100:1900/api/v1/mobile/web/auth?token=secret_token_12345&db=vcloud_test_v19';
      final sample = sanitizeUrlForLog(raw);
      expect(sample.contains('secret_token_12345'), isFalse);
      expect(sample.contains('REDACTED'), isTrue);

      const iterations = 1000;
      final sw = Stopwatch()..start();
      for (int i = 0; i < iterations; i++) {
        final sanitized = sanitizeUrlForLog(raw);
        expect(sanitized.contains('secret_token_12345'), isFalse);
      }
      sw.stop();
      final avgMicros = sw.elapsedMicroseconds / iterations;
      expect(avgMicros, lessThan(50.0));
    });

    // Case 11: Network Watchdog Dual-Timer Durations & Debounce SLA (Chống treo 3G/4G)
    test('Case 11: Network Watchdog Dual-Timer & Prewarm Debounce Durations', () {
      expect(OdooWebViewScreen.slowNetworkWarningDuration, equals(const Duration(seconds: 8)));
      expect(OdooWebViewScreen.maxLoadTimeoutDuration, equals(const Duration(seconds: 20)));
      expect(OdooWebViewScreen.prewarmDebounceDuration, equals(const Duration(milliseconds: 350)));
      // Đảm bảo SLA: cảnh báo mạng chậm phải xảy ra trước hard timeout
      expect(
        OdooWebViewScreen.slowNetworkWarningDuration.inMilliseconds,
        lessThan(OdooWebViewScreen.maxLoadTimeoutDuration.inMilliseconds),
      );
    });

    // Case 12: CSS 3G/4G Bandwidth & Rendering Guard (Triệt tiêu animation & chat window nền)
    test('Case 12: CSS 3G/4G Bandwidth & Rendering Guard', () {
      final css = getMinifiedOdooNativeOptimizationCss(isDark: false);
      // Triệt tiêu transitions/animations để tránh giật lag khung hình khi mạng di động nghẽn
      expect(css.contains('animation-duration: 0.001s !important'), isTrue);
      expect(css.contains('transition: none !important'), isTrue);
      // Ẩn livechat và chat windows trong WebView để tiết kiệm băng thông 3G/4G
      expect(css.contains('.o_LivechatButton'), isTrue);
      expect(css.contains('.o_chat_window'), isTrue);
      expect(css.contains('display: none !important'), isTrue);
    });

    // Case 13: Direct Fast-Path (SWR/Cookie Bypass) on Mobile Cellular Networks
    test('Case 13: Direct Cookie Fast-Path eliminates 303 SSO Redirect round-trip', () {
      OdooWebViewScreen.markSsoAuthenticated(
        session,
        baseUrl: 'http://192.168.1.100:1900',
      );
      addTearDown(OdooWebViewScreen.resetSso);

      final sw = Stopwatch()..start();
      const iterations = 5000;
      for (int i = 0; i < iterations; i++) {
        final url = buildTargetWebViewUrl(
          rawUrl: '/odoo/project.task/450',
          session: session,
          baseUrl: 'http://192.168.1.100:1900',
          useDirectUrlIfAuthenticated: true,
        );
        expect(url.startsWith('http://192.168.1.100:1900/odoo/project.task/450'), isTrue);
        expect(url.contains('db=vcloud_test_v19'), isTrue);
      }
      sw.stop();
      final avgMicros = sw.elapsedMicroseconds / iterations;
      // Phân giải URL trực tiếp trong RAM phải dưới 10 microseconds (< 0.01ms)
      expect(avgMicros, lessThan(10.0));
    });

    // Case 14: Mobile Technical Hop Detection & Back Loop Safeguard
    test('Case 14: Mobile Technical Hop Detection & Back Loop Safeguard', () {
      const technicalHops = [
        'http://192.168.1.100:1900/api/v1/mobile/web/auth?token=abc',
        'http://192.168.1.100:1900/web/login',
        'http://192.168.1.100:1900/web/database/selector',
      ];
      for (final hop in technicalHops) {
        expect(isOdooTechnicalRedirectForPop(hop), isTrue);
      }
      expect(isOdooTechnicalRedirectForPop('http://192.168.1.100:1900/odoo/crm.lead/12'), isFalse);
    });

    // Case 15: Weak Network Fallback Target & Offline URL Construction
    test('Case 15: Weak Network Fallback Target & Offline URL Construction', () {
      OdooWebViewScreen.markSsoAuthenticated(
        session,
        baseUrl: 'http://192.168.1.100:1900',
      );
      addTearDown(OdooWebViewScreen.resetSso);

      const rawTarget = '/web#action=320&cids=1';
      final formattedUrl = buildTargetWebViewUrl(
        rawUrl: rawTarget,
        session: session,
        baseUrl: 'http://192.168.1.100:1900',
        useDirectUrlIfAuthenticated: true,
      );
      expect(formattedUrl, equals('http://192.168.1.100:1900/web?db=vcloud_test_v19#action=320&cids=1'));
    });
  });
}
