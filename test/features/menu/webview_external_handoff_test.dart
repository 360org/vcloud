import 'package:flutter_test/flutter_test.dart';
import 'package:vcloud/core/api/odoo_session.dart';
import 'package:vcloud/features/menu/presentation/odoo_webview_screen.dart';

void main() {
  OdooSession makeSession({
    String baseUrl = 'https://vuahethong.net',
    String db = 'vuahethong',
    String token = 'super-secret-jwt-access-token-123',
    bool expired = false,
  }) {
    return OdooSession(
      accessToken: token,
      uid: 3514,
      partnerId: 100,
      db: db,
      login: 'tanmnn@360.org.vn',
      baseUrl: baseUrl,
      expiresAt: expired
          ? DateTime.now().subtract(const Duration(minutes: 5))
          : DateTime.now().add(const Duration(hours: 2)),
    );
  }

  group('extractSameOriginRelativePath', () {
    test('1. Giữ nguyên path, query và #fragment khi cùng origin HTTPS', () {
      final path = extractSameOriginRelativePath(
        candidateUrl: 'https://vuahethong.net/odoo/discuss?view=list#action=200&cids=1',
        baseUrl: 'https://vuahethong.net',
      );
      expect(path, '/odoo/discuss?view=list#action=200&cids=1');
    });

    test('2. Khớp đúng port trên LAN HTTP (:1910) và chặn port khác (:1900)', () {
      expect(
        extractSameOriginRelativePath(
          candidateUrl: 'http://192.168.1.100:1910/web?db=vuahethong_1212#action=42',
          baseUrl: 'http://192.168.1.100:1910',
        ),
        '/web?db=vuahethong_1212#action=42',
      );
      expect(
        extractSameOriginRelativePath(
          candidateUrl: 'http://192.168.1.100:1900/web',
          baseUrl: 'http://192.168.1.100:1910',
        ),
        isNull,
      );
    });

    test('3. Chặn domain bên ngoài và protocol-relative URL (chống rò rỉ SSO)', () {
      for (final ext in [
        'https://google.com/search?q=odoo',
        'https://evil-vuahethong.net/odoo',
        '//evil.com/steal',
        'http://vuahethong.net/web',
      ]) {
        expect(
          extractSameOriginRelativePath(
            candidateUrl: ext,
            baseUrl: 'https://vuahethong.net',
          ),
          isNull,
          reason: 'Phải chặn $ext',
        );
      }
    });

    test('4. Lọc sạch tham số nhạy cảm khỏi redirect path', () {
      final path = extractSameOriginRelativePath(
        candidateUrl:
            'https://vuahethong.net/odoo/apps?token=a&access_token=b&handoff=c&session_id=d&tab=1#hash=ok',
        baseUrl: 'https://vuahethong.net',
      );
      expect(path, '/odoo/apps?tab=1#hash=ok');
    });

    test('5. Chuẩn hóa đường dẫn auth/login kỹ thuật về /web', () {
      for (final blocked in [
        'https://vuahethong.net/web/login?db=vuahethong',
        'https://vuahethong.net/web/database/selector',
        'https://vuahethong.net/api/v1/mobile/web/auth?token=abc',
        'https://vuahethong.net/vmobile/web/auth?handoff=xyz',
      ]) {
        expect(
          extractSameOriginRelativePath(
            candidateUrl: blocked,
            baseUrl: 'https://vuahethong.net',
          ),
          '/web',
        );
      }
    });

    test('6. Hỗ trợ relative path đầu vào', () {
      expect(
        extractSameOriginRelativePath(
          candidateUrl: '/odoo/project#menu_id=10',
          baseUrl: 'https://vuahethong.net',
        ),
        '/odoo/project#menu_id=10',
      );
    });
  });

  group('resolveExternalBrowserUrl', () {
    test('7. Trả về URL one-time handoff và tuyệt đối không lộ JWT accessToken', () async {
      final session = makeSession();
      String? sentRedirect;
      String? sentScheme;

      final result = await resolveExternalBrowserUrl(
        candidateUrl: 'https://vuahethong.net/odoo/helpdesk#action=99',
        session: session,
        baseUrl: 'https://vuahethong.net',
        colorScheme: 'dark',
        requestHandoff: (redirectPath, scheme) async {
          sentRedirect = redirectPath;
          sentScheme = scheme;
          return {
            'code': 'one_time_code_xyz',
            'db': 'vuahethong',
            'expires_in': 60,
            'auth_url': '/api/v1/mobile/web/auth?handoff=one_time_code_xyz&db=vuahethong',
          };
        },
      );

      expect(sentRedirect, '/odoo/helpdesk#action=99');
      expect(sentScheme, 'dark');
      expect(result.usedHandoff, isTrue);
      expect(result.usedFallback, isFalse);
      expect(
        result.url,
        'https://vuahethong.net/api/v1/mobile/web/auth?handoff=one_time_code_xyz&db=vuahethong',
      );
      expect(result.url, isNot(contains(session.accessToken)));
    });

    test('8. Chặn auth_url bị giả mạo sang domain khác', () async {
      final session = makeSession();
      final result = await resolveExternalBrowserUrl(
        candidateUrl: 'https://vuahethong.net/odoo',
        session: session,
        baseUrl: 'https://vuahethong.net',
        requestHandoff: (_, _) async => {
          'auth_url': 'https://evil.example/steal?handoff=abc',
        },
      );

      expect(result.usedHandoff, isFalse);
      expect(result.usedFallback, isTrue);
      expect(result.url, 'https://vuahethong.net/odoo?db=vuahethong');
      expect(result.url, isNot(contains(session.accessToken)));
    });

    test('9. Bỏ qua handoff API khi URL thuộc domain ngoài', () async {
      bool called = false;
      final result = await resolveExternalBrowserUrl(
        candidateUrl: 'https://youtube.com/watch?v=123',
        session: makeSession(),
        baseUrl: 'https://vuahethong.net',
        requestHandoff: (_, _) async {
          called = true;
          return null;
        },
      );

      expect(called, isFalse);
      expect(result.usedHandoff, isFalse);
      expect(result.usedFallback, isFalse);
      expect(result.url, 'https://youtube.com/watch?v=123');
    });

    test('10. Bỏ qua handoff API khi session null hoặc hết hạn', () async {
      bool called = false;
      final r1 = await resolveExternalBrowserUrl(
        candidateUrl: 'https://vuahethong.net/odoo',
        session: null,
        baseUrl: 'https://vuahethong.net',
        requestHandoff: (_, _) async {
          called = true;
          return null;
        },
      );
      final r2 = await resolveExternalBrowserUrl(
        candidateUrl: 'https://vuahethong.net/odoo',
        session: makeSession(expired: true),
        baseUrl: 'https://vuahethong.net',
        requestHandoff: (_, _) async {
          called = true;
          return null;
        },
      );

      expect(called, isFalse);
      expect(r1.usedHandoff, isFalse);
      expect(r2.usedHandoff, isFalse);
      expect(r1.url, 'https://vuahethong.net/odoo?db=vuahethong');
      expect(r2.url, 'https://vuahethong.net/odoo?db=vuahethong');
    });

    test('13. sanitizeUrlForLog ẩn handoff code và access_token khỏi log', () {
      final sanitized = sanitizeUrlForLog(
        'https://vuahethong.net/api/v1/mobile/web/auth?handoff=secret123&db=vuahethong&access_token=jwt999',
      );
      expect(sanitized, isNot(contains('secret123')));
      expect(sanitized, isNot(contains('jwt999')));
      expect(sanitized, contains('REDACTED'));
      expect(sanitized, contains('db=vuahethong'));
    });

    test('11. Fallback an toàn khi server cũ trả 404/lỗi: giữ ?db= và không lộ JWT', () async {
      final session = makeSession(
        baseUrl: 'http://192.168.1.100:1910',
        db: 'vuahethong_1212',
      );
      final result = await resolveExternalBrowserUrl(
        candidateUrl: 'http://192.168.1.100:1910/odoo/discuss#action=55',
        session: session,
        baseUrl: 'http://192.168.1.100:1910',
        requestHandoff: (_, _) async => throw Exception('404 Not Found'),
      );

      expect(result.usedHandoff, isFalse);
      expect(result.usedFallback, isTrue);
      expect(result.url, 'http://192.168.1.100:1910/odoo/discuss?db=vuahethong_1212#action=55');
      expect(result.url, isNot(contains(session.accessToken)));
    });

    test('12. Fallback build auth_url từ field code nếu server không trả auth_url', () async {
      final session = makeSession(
        baseUrl: 'http://192.168.1.100:1910',
        db: 'vuahethong_1212',
      );
      final result = await resolveExternalBrowserUrl(
        candidateUrl: 'http://192.168.1.100:1910/web',
        session: session,
        baseUrl: 'http://192.168.1.100:1910',
        requestHandoff: (_, _) async => {
          'code': 'abc_code_123',
          'db': 'vuahethong_1212',
        },
      );

      expect(result.usedHandoff, isTrue);
      expect(
        result.url,
        'http://192.168.1.100:1910/api/v1/mobile/web/auth?handoff=abc_code_123&db=vuahethong_1212',
      );
    });
  });
}
